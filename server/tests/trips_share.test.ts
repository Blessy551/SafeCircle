import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { newUuid } from '../src/lib/ids.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());

async function setupUserAndCircle() {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: `riya-${newUuid()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  // Starting a trip needs a safe PIN.
  await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357' });

  const circleRes = await request(app)
    .post('/circles')
    .set('Authorization', `Bearer ${token}`)
    .send({ name: 'Family' });
  const circleId = circleRes.body.circle.id as string;

  await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set('Authorization', `Bearer ${token}`)
    .send({
      name: 'Watcher Mom',
      relationship: 'Mother',
      email: 'mom@example.com',
      phone: '+919800000001',
      role: 'watcher',
    });

  const respRes = await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set('Authorization', `Bearer ${token}`)
    .send({
      name: 'Responder Bhai',
      relationship: 'Brother',
      email: 'bhai@example.com',
      phone: '+919800000002',
      role: 'responder',
    });

  return { token, circleId, responderId: respRes.body.contact._id as string };
}

describe('Trips, Locations, Share Links, and State Machine', () => {
  it('stores an optional trip note and rejects one over 280 characters', async () => {
    const { token, circleId } = await setupUserAndCircle();
    const base = {
      circleIds: [circleId],
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    };

    const tooLong = await request(app)
      .post('/trips')
      .set('Authorization', `Bearer ${token}`)
      .send({ ...base, note: 'x'.repeat(281) });
    expect(tooLong.status).toBe(400);

    const ok = await request(app)
      .post('/trips')
      .set('Authorization', `Bearer ${token}`)
      .send({ ...base, note: '  Taking the 7:10 bus  ' });
    expect(ok.status).toBe(201);
    expect(ok.body.trip.note).toBe('Taking the 7:10 bus');
  });

  it('enforces trip state machine transitions and sets deleteAt on locations at trip end', async () => {
    const { token, circleId } = await setupUserAndCircle();

    const startRes = await request(app)
      .post('/trips')
      .set('Authorization', `Bearer ${token}`)
      .send({
        circleIds: [circleId],
        destination: { lat: 12.9716, lng: 77.5946, label: 'Hostel' },
        expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
      });

    expect(startRes.status).toBe(201);
    const tripId = startRes.body.trip._id as string;
    expect(startRes.body.trip.status).toBe('active');
    expect(startRes.body.shareLinks).toHaveLength(2);

    // Location batch dedupe
    const p1 = newUuid();
    const p2 = newUuid();
    const loc1 = await request(app)
      .post(`/trips/${tripId}/locations`)
      .set('Authorization', `Bearer ${token}`)
      .send({
        points: [
          { pointId: p1, lat: 12.96, lng: 77.58, accuracy: 12, ts: new Date().toISOString() },
          { pointId: p2, lat: 12.965, lng: 77.585, accuracy: 10, ts: new Date().toISOString() },
        ],
      });
    expect(loc1.status).toBe(201);
    expect(loc1.body.inserted).toBe(2);

    const locDup = await request(app)
      .post(`/trips/${tripId}/locations`)
      .set('Authorization', `Bearer ${token}`)
      .send({
        points: [
          { pointId: p1, lat: 12.96, lng: 77.58, accuracy: 12, ts: new Date().toISOString() },
        ],
      });
    expect(locDup.status).toBe(201);
    expect(locDup.body.inserted).toBe(0);

    // Arrive
    const arriveRes = await request(app)
      .post(`/trips/${tripId}/arrive`)
      .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });
    expect(arriveRes.status).toBe(200);
    expect(arriveRes.body.trip.status).toBe('arrived');

    // Illegal transition: arrived -> cancelled
    const cancelAfterArrive = await request(app)
      .post(`/trips/${tripId}/cancel`)
      .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });
    expect(cancelAfterArrive.status).toBe(409);
    expect(cancelAfterArrive.body.error.code).toBe('INVALID_TRIP_TRANSITION');

    // Locations have deleteAt set ~24h after endedAt
    const locs = await LocationModel.find({ tripId });
    expect(locs).toHaveLength(2);
    expect(locs[0].deleteAt).toBeTruthy();
  });

  it('handles share link PIN lockout, responder ack, revoke, and expiry on trip end', async () => {
    const { token, circleId, responderId } = await setupUserAndCircle();

    const startRes = await request(app)
      .post('/trips')
      .set('Authorization', `Bearer ${token}`)
      .send({
        circleIds: [circleId],
        destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
        expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
        pin: '4321',
      });

    const tripId = startRes.body.trip._id as string;
    const links = startRes.body.shareLinks as Array<{
      contactId: string;
      role: string;
      token: string;
    }>;
    const watcher = links.find((l) => l.role === 'watcher')!;
    const responder = links.find((l) => l.contactId === responderId)!;

    // Missing PIN -> 401
    const noPin = await request(app).get(`/share/${watcher.token}`);
    expect(noPin.status).toBe(401);
    expect(noPin.body.error.code).toBe('PIN_REQUIRED');

    // 5 wrong PINs -> 429 lockout
    for (let i = 0; i < 4; i++) {
      const wrong = await request(app)
        .get(`/share/${watcher.token}`)
        .set('x-share-pin', '0000');
      expect(wrong.status).toBe(401);
    }
    const fifth = await request(app)
      .get(`/share/${watcher.token}`)
      .set('x-share-pin', '0000');
    expect(fifth.status).toBe(429);
    expect(fifth.body.error.code).toBe('PIN_LOCKED');

    // Correct PIN on responder link
    const okView = await request(app)
      .get(`/share/${responder.token}`)
      .set('x-share-pin', '4321');
    expect(okView.status).toBe(200);
    // Circles have no responder role any more: everyone sees the same view and buttons.
    expect(okView.body.role).toBe('watcher');

    // Responder ack succeeds
    const ackRes = await request(app)
      .post(`/share/${responder.token}/ack`)
      .set('x-share-pin', '4321');
    expect(ackRes.status).toBe(201);
    expect(ackRes.body.ack.contactName).toBe('Responder Bhai');

    // Revoke responder link
    const revokeRes = await request(app)
      .delete(`/trips/${tripId}/share-links/${responder.contactId}`)
      .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });
    expect(revokeRes.status).toBe(204);

    const afterRevoke = await request(app)
      .get(`/share/${responder.token}`)
      .set('x-share-pin', '4321');
    expect(afterRevoke.status).toBe(410);
    expect(afterRevoke.body.error.code).toBe('LINK_REVOKED');

    // End trip -> remaining active link expires
    await request(app)
      .post(`/trips/${tripId}/cancel`)
      .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });

    const afterEnd = await request(app)
      .get(`/share/${watcher.token}`)
      .set('x-share-pin', '4321');
    expect(afterEnd.status).toBe(410);
    expect(afterEnd.body.error.code).toBe('LINK_EXPIRED');
  });
});
