import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function register(name: string, email: string): Promise<string> {
  const res = await registerUser(app, {
    name,
    email,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = res.body.accessToken as string;
  // Starting a trip needs a safe PIN.
  await request(app).put('/me').set({ Authorization: `Bearer ${token}` }).send({ safePin: '1357' });
  return token;
}

async function startTrip(token: string) {
  const circle = await request(app).post('/circles').set(auth(token)).send({ name: 'Family' });
  const circleId = circle.body.circle.id as string;
  for (const [name, email, role] of [
    ['Mom', 'mom@example.com', 'watcher'],
    ['Bhai', 'bhai@example.com', 'responder'],
  ]) {
    await request(app).post(`/circles/${circleId}/contacts`).set(auth(token)).send({
      name,
      relationship: 'Family',
      email,
      phone: '+919811112222',
      role,
    });
  }
  const res = await request(app)
    .post('/trips')
    .set(auth(token))
    .send({
      circleIds: [circleId],
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
  expect(res.status).toBe(201);
  return {
    tripId: res.body.trip._id as string,
    created: res.body.shareLinks as Array<{ contactId: string; url: string; role: string }>,
  };
}

const list = (token: string, tripId: string) =>
  request(app).get(`/trips/${tripId}/share-links`).set(auth(token));

describe('GET /trips/:id/share-links', () => {
  it('tells the owner who holds a link, without the addresses', async () => {
    const token = await register('Riya', 'riya@example.com');
    const { tripId, created } = await startTrip(token);
    const res = await list(token, tripId);
    expect(res.status).toBe(200);
    expect(res.body.shareLinks).toHaveLength(2);
    for (const link of created) {
      expect(res.body.shareLinks).toContainEqual(
        expect.objectContaining({ contactId: link.contactId, role: link.role }),
      );
    }
    // A link would show whoever holds the phone a silent SOS.
    expect(res.body.shareLinks.map((l: { url: string }) => l.url)).toEqual(['', '']);
    expect(res.body.shareLinks[0].contactName).toBeTruthy();
  });

  it('returns 404 to another user', async () => {
    const token = await register('Riya', 'riya@example.com');
    const { tripId } = await startTrip(token);
    const other = await register('Other', 'other@example.com');
    const res = await list(other, tripId);
    expect(res.status).toBe(404);
    expect(res.body.shareLinks).toBeUndefined();
  });

  it('leaves out revoked links', async () => {
    const token = await register('Riya', 'riya@example.com');
    const { tripId, created } = await startTrip(token);
    const revoked = created.find((l) => l.contactName === 'Bhai')!;
    await request(app).delete(`/trips/${tripId}/share-links/${revoked.contactId}`).set(auth(token)).send({ pin: '1357' });
    const res = await list(token, tripId);
    expect(res.body.shareLinks).toHaveLength(1);
    expect(res.body.shareLinks[0].contactId).not.toBe(revoked.contactId);
  });

  it('returns no links once the trip has ended', async () => {
    const token = await register('Riya', 'riya@example.com');
    const { tripId } = await startTrip(token);
    await request(app).post(`/trips/${tripId}/cancel`).set(auth(token)).send({ pin: '1357' });
    const res = await list(token, tripId);
    expect(res.status).toBe(200);
    expect(res.body.shareLinks).toEqual([]);
  });
});
