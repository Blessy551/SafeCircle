import request from 'supertest';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { eventBus } from '../src/agents/eventBus.js';
import { registerAgents, resetAgentRegistration } from '../src/agents/index.js';
import { evaluateLocations, resetRiskAgentState } from '../src/agents/riskAgent.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { UNUSUAL_HOUR_CHECKIN_MS } from '../src/modules/routes/routes.service.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());

async function setupUserWithCircle() {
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
    .send({ name: 'Friends' });
  const circleId = circleRes.body.circle.id as string;

  await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set('Authorization', `Bearer ${token}`)
    .send({
      name: 'Sam',
      relationship: 'Friend',
      email: 'sam@example.com',
      phone: '+919800000099',
      role: 'watcher',
    });

  return { token, refreshToken: reg.body.refreshToken as string, circleId };
}

describe('Route Profiles and Nearby Places', () => {
  beforeEach(() => {
    eventBus.removeAllListeners();
    resetAgentRegistration();
    resetRiskAgentState();
    registerAgents();
  });

  afterEach(() => {
    vi.restoreAllMocks();
    vi.useRealTimers();
  });

  it('learns route after 3 arrived trips, detects deviation from learned cells, and shortens check-in on unusual hour', async () => {
    const { token: initialToken, refreshToken, circleId } = await setupUserWithCircle();
    let token = initialToken;

    // Origin & destination
    const origin = { lat: 12.95, lng: 77.58 };
    const destination = { lat: 12.97, lng: 77.60, label: 'Hostel' };
    // Midpoint along usual route (within cold-start corridor)
    const usualMid = { lat: 12.96, lng: 77.59 };

    vi.useFakeTimers({ toFake: ['Date'] });
    const dayTime = new Date('2026-12-04T10:00:00.000Z');
    vi.setSystemTime(dayTime);

    for (let i = 0; i < 3; i++) {
      const startRes = await request(app)
        .post('/trips')
        .set('Authorization', `Bearer ${token}`)
        .send({
          circleIds: [circleId],
          origin,
          destination,
          expectedArrival: new Date(dayTime.getTime() + 30 * 60 * 1000).toISOString(),
        });
      const tripId = startRes.body.trip._id as string;

      await request(app)
        .post(`/trips/${tripId}/locations`)
        .set('Authorization', `Bearer ${token}`)
        .send({
          points: [
            { pointId: newUuid(), lat: origin.lat, lng: origin.lng, accuracy: 10, ts: dayTime.toISOString() },
            { pointId: newUuid(), lat: usualMid.lat, lng: usualMid.lng, accuracy: 10, ts: dayTime.toISOString() },
          ],
        });

      await request(app)
        .post(`/trips/${tripId}/arrive`)
        .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });

      await new Promise((r) => setTimeout(r, 100));
    }

    // Check GET /me/routes
    const routesRes = await request(app)
      .get('/me/routes')
      .set('Authorization', `Bearer ${token}`);
    expect(routesRes.status).toBe(200);
    expect(routesRes.body.routes).toHaveLength(1);
    expect(routesRes.body.routes[0].tripCount).toBe(3);

    // Start a 4th trip at an unusual hour (02:00 UTC) - refresh token after 16h jump
    const nightTime = new Date('2026-12-05T02:00:00.000Z');
    vi.setSystemTime(nightTime);
    const refRes = await request(app).post('/auth/refresh').send({ refreshToken });
    token = refRes.body.accessToken;

    const trip4Res = await request(app)
      .post('/trips')
      .set('Authorization', `Bearer ${token}`)
      .send({
        circleIds: [circleId],
        origin,
        destination,
        expectedArrival: new Date(nightTime.getTime() + 30 * 60 * 1000).toISOString(),
      });
    const trip4Id = trip4Res.body.trip._id as string;

    // Unusual hour shortens check-in interval without raising an alert
    expect(trip4Res.body.trip.checkinWindowMs).toBe(UNUSUAL_HOUR_CHECKIN_MS);
    expect(trip4Res.body.trip.status).toBe('active');

    // A point ~2km off the learned cells (even twice) triggers deviation
    await evaluateLocations({
      tripId: trip4Id,
      points: [
        { pointId: 'd1', lat: 12.96, lng: 77.56, accuracy: 10, ts: nightTime },
        { pointId: 'd2', lat: 12.961, lng: 77.56, accuracy: 10, ts: new Date(nightTime.getTime() + 5000) },
      ],
    });
    vi.useRealTimers();
    await new Promise((r) => setTimeout(r, 40));

    const trip4 = await TripModel.findById(trip4Id);
    expect(trip4?.status).toBe('checkin_due');

    // The fake clock is over, so the token issued at the fake night time may be stale now.
    const refRes2 = await request(app)
      .post('/auth/refresh')
      .send({ refreshToken: refRes.body.refreshToken ?? refreshToken });
    token = refRes2.body.accessToken;

    // DELETE /me/routes clears learned profiles
    const delRes = await request(app)
      .delete('/me/routes')
      .set('Authorization', `Bearer ${token}`);
    expect(delRes.status).toBe(200);
    expect(delRes.body.deleted).toBe(1);
  });

  it('fetches nearby places from Overpass, caches by geohash, and sets hoursListed false when opening_hours is missing', async () => {
    const { token } = await setupUserWithCircle();

    const fetchMock = vi.fn().mockResolvedValue({
      ok: true,
      json: async () => ({
        elements: [
          {
            id: 101,
            type: 'node',
            lat: 12.972,
            lon: 77.595,
            tags: { name: 'Central Police Station', amenity: 'police' },
          },
          {
            id: 102,
            type: 'node',
            lat: 12.973,
            lon: 77.596,
            tags: { name: 'East Outpost', amenity: 'police', opening_hours: '24/7' },
          },
        ],
      }),
    });
    vi.stubGlobal('fetch', fetchMock);

    const res1 = await request(app)
      .get('/places/nearby?lat=12.9716&lng=77.5946&type=police&radius=2000')
      .set('Authorization', `Bearer ${token}`);
    expect(res1.status).toBe(200);
    expect(res1.body.cached).toBe(false);
    expect(res1.body.places).toHaveLength(2);
    expect(res1.body.places[0].hoursListed).toBe(false);
    expect(res1.body.places[1].hoursListed).toBe(true);
    // The fast search service and the main Overpass server are asked first.
    const callsAfterFirst = fetchMock.mock.calls.length;
    expect(callsAfterFirst).toBeGreaterThanOrEqual(1);

    // Second call hits cache
    const res2 = await request(app)
      .get('/places/nearby?lat=12.9716&lng=77.5946&type=police&radius=2000')
      .set('Authorization', `Bearer ${token}`);
    expect(res2.status).toBe(200);
    expect(res2.body.cached).toBe(true);
    expect(fetchMock).toHaveBeenCalledTimes(callsAfterFirst);
  });

  it('answers from the fast search service when every Overpass server fails', async () => {
    const { token } = await setupUserWithCircle();

    vi.stubGlobal(
      'fetch',
      vi.fn(async (url: string) => {
        if (!String(url).includes('nominatim')) return { ok: false, status: 504, json: async () => ({}) };
        return {
          ok: true,
          json: async () => [
            { osm_type: 'node', osm_id: 7, lat: '12.972', lon: '77.595', name: 'Halasuru Police', category: 'amenity', type: 'police' },
            { osm_type: 'node', osm_id: 8, lat: '12.973', lon: '77.596', name: 'Bakery', category: 'shop', type: 'bakery' },
          ],
        };
      }),
    );

    const res = await request(app)
      .get('/places/nearby?lat=12.9716&lng=77.5946&type=police&radius=2000')
      .set('Authorization', `Bearer ${token}`);
    expect(res.status).toBe(200);
    expect(res.body.places.map((p: { name: string }) => p.name)).toEqual(['Halasuru Police']);
  });
});
