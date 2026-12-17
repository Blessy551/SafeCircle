import request from 'supertest';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
let auth: { Authorization: string };

beforeEach(async () => {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: 'riya@example.com',
    phone: '+919876543210',
    password: 'password123',
  });
  auth = { Authorization: `Bearer ${reg.body.accessToken}` };
});

afterEach(() => vi.restoreAllMocks());

describe('travel mode', () => {
  it('stores the mode on the trip and shows it in the circle view', async () => {
    await request(app).put('/me').set(auth).send({ safePin: '1357' });
    const circleId = (await request(app).post('/circles').set(auth).send({ name: 'Family' })).body.circle.id;
    await request(app)
      .post(`/circles/${circleId}/contacts`)
      .set(auth)
      .send({ name: 'Mom', relationship: 'Mother', email: 'mom@example.com', phone: '+919811112222', role: 'watcher' });
    const start = (travelMode?: string) =>
      request(app)
        .post('/trips')
        .set(auth)
        .send({
          circleIds: [circleId],
          destination: { lat: 12.97, lng: 77.59, label: 'Library' },
          expectedArrival: new Date(Date.now() + 30 * 60_000).toISOString(),
          travelMode,
        });
    const shown = async (res: request.Response) =>
      (await request(app).get(`/share/${res.body.shareLinks[0].token}`)).body.trip.travelMode;

    const bus = await start('bus');
    expect(bus.status).toBe(201);
    expect((await TripModel.findById(bus.body.trip._id))!.travelMode).toBe('bus');
    expect(await shown(bus)).toBe('bus');
    await request(app).post('/trips/' + bus.body.trip._id + '/arrive').set(auth).send({ pin: '1357' }).expect(200);

    // Older app versions do not send one.
    const none = await start();
    expect(none.status).toBe(201);
    expect(await shown(none)).toBeNull();

    expect((await start('rocket')).status).toBe(400);
  });

  it('asks the router for the real foot or car profile', async () => {
    const asked: string[] = [];
    vi.spyOn(globalThis, 'fetch').mockImplementation(async (url) => {
      asked.push(String(url));
      const geometry = { coordinates: [[77.59, 12.97]] };
      return new Response(JSON.stringify({ routes: [{ distance: 19684.4, duration: 1566, geometry }] }));
    });
    const route = (profile?: string) =>
      request(app)
        .get('/places/route')
        .query({ fromLat: 12.97, fromLng: 77.59, toLat: 12.84, toLng: 77.66, ...(profile ? { profile } : {}) })
        .set(auth);

    const car = await route('car');
    expect(car.body).toEqual({ distanceMeters: 19684, durationMinutes: 26, path: [{ lat: 12.97, lng: 77.59 }] });
    await route('foot');
    await route();
    expect(asked.map((u) => /routed-\w+/.exec(u)?.[0])).toEqual(['routed-car', 'routed-foot', 'routed-foot']);
    expect((await route('bus')).status).toBe(400);
  });
});
