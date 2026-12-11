import request from 'supertest';
import { beforeEach, describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const minutesAgo = (m: number) => new Date(Date.now() - m * 60_000).toISOString();
const pressedFrom = { lat: 12.9, lng: 77.5 };
const later = { lat: 12.95, lng: 77.55 };
let riya: { Authorization: string };
let mom: { Authorization: string };
let riyaId: string;
let tripId: string;

beforeEach(async () => {
  const register = async (name: string) =>
    (await registerUser(app, { name, email: `${name}@example.com`, phone: '+919876543210', password: 'password123' })).body;
  const [a, b] = [await register('Riya'), await register('Mom')];
  riya = { Authorization: `Bearer ${a.accessToken}` };
  mom = { Authorization: `Bearer ${b.accessToken}` };
  riyaId = a.user.id;
  await request(app).put('/me').set(riya).send({ safePin: '1357' });
  const circle = (await request(app).post('/circles').set(riya).send({ name: 'Home' })).body.circle;
  await request(app).post('/circles/join').set(mom).send({ code: circle.code });
  const trip = await request(app)
    .post('/trips')
    .set(riya)
    .send({ circleIds: [circle.id], destination: { ...later, label: 'Library' }, expectedArrival: minutesAgo(-30) });
  expect(trip.status).toBe(201);
  tripId = trip.body.trip._id;
});

const sos = (body: object) =>
  request(app).post(`/trips/${tripId}/sos`).set(riya).send({ sosId: 's1', location: pressedFrom, ...body });
const trackedAt = (ts: string) =>
  request(app)
    .post(`/trips/${tripId}/locations`)
    .set(riya)
    .send({ points: [{ pointId: 'p1', ...later, accuracy: 10, ts }] });
const lastSeen = async () =>
  (await request(app).get(`/family/people/${riyaId}/trip`).set(mom)).body.trip.lastLocation;

describe('an SOS that waited offline', () => {
  it('does not hide a newer position behind the one it was pressed from', async () => {
    const pressedAt = minutesAgo(20);
    expect((await sos({ pressedAt })).status).toBe(201);
    expect(await lastSeen()).toEqual({ ...pressedFrom, ts: pressedAt });
    await trackedAt(minutesAgo(5));
    expect(await lastSeen()).toMatchObject(later);
  });

  it('still shows the SOS position when it is the newest', async () => {
    await trackedAt(minutesAgo(5));
    await sos({ pressedAt: minutesAgo(1) });
    expect(await lastSeen()).toMatchObject(pressedFrom);
  });

  it.each([['missing', undefined], ['in the future', minutesAgo(-60)], ['not a time', 'yesterday'], ['not text', 5]])(
    'goes out with the current time when the press time is %s',
    async (_name, pressedAt) => {
      const before = Date.now();
      expect((await sos({ pressedAt })).status).toBe(201);
      const ts = (await SosEventModel.findOne({ sosId: 's1' }))!.ts.getTime();
      expect(ts).toBeGreaterThanOrEqual(before);
      expect(ts).toBeLessThanOrEqual(Date.now());
    },
  );
});
