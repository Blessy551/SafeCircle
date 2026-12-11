import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function userWithCircle(): Promise<{ token: string; circleId: string }> {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: `riya-${newUuid()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  const circle = await request(app).post('/circles').set(auth(token)).send({ name: 'Family' });
  const circleId = circle.body.circle.id as string;
  await request(app).post(`/circles/${circleId}/contacts`).set(auth(token)).send({
    name: 'Mom',
    relationship: 'Mother',
    email: 'mom@example.com',
    phone: '+919811112222',
    role: 'watcher',
  });
  return { token, circleId };
}

function tripBody(circleId: string) {
  return {
    circleIds: [circleId],
    destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  };
}

describe('safe PIN required to start a trip', () => {
  it('returns 409 PIN_REQUIRED when the user has no safe PIN', async () => {
    const { token, circleId } = await userWithCircle();
    const res = await request(app).post('/trips').set(auth(token)).send(tripBody(circleId));
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('PIN_REQUIRED');
  });

  it('starts the trip once a safe PIN is set', async () => {
    const { token, circleId } = await userWithCircle();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
    const res = await request(app).post('/trips').set(auth(token)).send(tripBody(circleId));
    expect(res.status).toBe(201);
  });

  it('still sends an emergency SOS without a safe PIN', async () => {
    const { token } = await userWithCircle();
    const res = await request(app)
      .post('/me/sos')
      .set(auth(token))
      .send({ sosId: newUuid(), triggeredBy: 'button', location: { lat: 12.96, lng: 77.59 } });
    expect(res.status).toBe(201);
  });
});

describe('trip requests from an old app', () => {
  it('refuses a single-circle request with 409 UPDATE_REQUIRED and starts nothing', async () => {
    const { token, circleId } = await userWithCircle();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
    const { circleIds: _new, ...rest } = tripBody(circleId);
    for (const legacy of [{ circleId }, { circleId: null }, { circleId, buddyContactId: 'aaaaaaaaaaaaaaaaaaaaaaaa' }]) {
      const res = await request(app).post('/trips').set(auth(token)).send({ ...rest, ...legacy });
      expect(res.status).toBe(409);
      expect(res.body.error).toMatchObject({ code: 'UPDATE_REQUIRED', message: 'Refresh the page to start a trip.' });
    }
    const trips = await request(app).get('/trips').set(auth(token));
    expect(trips.body.trips).toHaveLength(0);

    // The current app's request still starts the trip.
    expect((await request(app).post('/trips').set(auth(token)).send(tripBody(circleId))).status).toBe(201);
  });
});
