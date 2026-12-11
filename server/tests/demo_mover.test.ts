import request from 'supertest';
import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import {
  advanceDemoTrip,
  DEMO_MOVER_CONFIG,
  isDemoMoving,
  startDemoMover,
  stopAllDemoMovers,
} from '../src/modules/demo/demo.mover.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

// Demo mode is off by default, so this file turns it on before the app is imported.
vi.hoisted(() => {
  process.env.DEMO_ENABLED = 'true';
});

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
const original = { ...DEMO_MOVER_CONFIG };

beforeAll(() => {
  registerAgents();
  // Tests drive ticks by hand.
  DEMO_MOVER_CONFIG.tickMs = 60 * 60 * 1000;
  DEMO_MOVER_CONFIG.steps = 10;
});
afterEach(() => stopAllDemoMovers());
afterAll(() => Object.assign(DEMO_MOVER_CONFIG, original));

async function runScenario(id: string) {
  const login = await request(app).post('/demo/login').send({ persona: 'student' });
  const token = login.body.accessToken as string;
  const res = await request(app).post(`/demo/scenarios/${id}`).set(auth(token));
  expect(res.status).toBe(200);
  return { token, trip: res.body.trip as { _id: string; status: string; isDemo: boolean } };
}

async function lastPoint(tripId: string) {
  return LocationModel.findOne({ tripId }).sort({ ts: -1 });
}

describe('demo trip mover', () => {
  it('marks demo trips with isDemo in the scenario result and in GET /trips', async () => {
    const { token, trip } = await runScenario('normal_trip');
    expect(trip.isDemo).toBe(true);
    const list = await request(app).get('/trips').set(auth(token));
    expect(list.body.trips[0]).toMatchObject({ _id: trip._id, status: 'active', isDemo: true });
  });

  it('advances points along the line and stops at the destination', async () => {
    const { trip } = await runScenario('normal_trip');
    expect(isDemoMoving(trip._id)).toBe(true);
    const before = await LocationModel.countDocuments({ tripId: trip._id });

    for (let i = 0; i < DEMO_MOVER_CONFIG.steps + 3; i++) await advanceDemoTrip(trip._id);

    const dest = (await TripModel.findById(trip._id))!.destination;
    const last = await lastPoint(trip._id);
    expect(last!.lat).toBeCloseTo(dest.lat, 6);
    expect(last!.lng).toBeCloseTo(dest.lng, 6);
    expect(isDemoMoving(trip._id)).toBe(false);
    const added = (await LocationModel.countDocuments({ tripId: trip._id })) - before;
    expect(added).toBeGreaterThan(0);
    expect(added).toBeLessThanOrEqual(DEMO_MOVER_CONFIG.steps);
  });

  it('moves an off-route trip further away from the line', async () => {
    const { trip } = await runScenario('off_route');
    expect(trip.status).toBe('checkin_due');
    const start = await lastPoint(trip._id);
    await advanceDemoTrip(trip._id);
    await advanceDemoTrip(trip._id);
    const after = await lastPoint(trip._id);
    expect(after!.lng).toBeGreaterThan(start!.lng);
    expect(after!.lat).toBeCloseTo(start!.lat, 6);
  });

  it('stops when the trip ends, and arrived_safe never leaves a mover running', async () => {
    const { token, trip } = await runScenario('normal_trip');
    await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
    await request(app).post(`/trips/${trip._id}/arrive`).set(auth(token)).send({ pin: '1357' });
    await new Promise((r) => setTimeout(r, 50));
    expect(isDemoMoving(trip._id)).toBe(false);

    const arrived = await runScenario('arrived_safe');
    expect(arrived.trip.status).toBe('arrived');
    expect(isDemoMoving(arrived.trip._id)).toBe(false);
  });

  it('stops quietly when the trip is deleted', async () => {
    const { trip } = await runScenario('normal_trip');
    await TripModel.deleteOne({ _id: trip._id });
    await advanceDemoTrip(trip._id);
    expect(isDemoMoving(trip._id)).toBe(false);
  });

  it('is idempotent per trip', async () => {
    const { trip } = await runScenario('normal_trip');
    expect(await startDemoMover(trip._id)).toBe(true);
    expect(await startDemoMover(trip._id)).toBe(true);
    const before = await LocationModel.countDocuments({ tripId: trip._id });
    await Promise.all([advanceDemoTrip(trip._id), advanceDemoTrip(trip._id)]);
    expect(await LocationModel.countDocuments({ tripId: trip._id })).toBe(before + 1);
  });

  it('never touches a real trip', async () => {
    const reg = await registerUser(app, {
      name: 'Real',
      email: 'real@example.com',
      phone: '+919876543210',
      password: 'password123',
    });
    const token = reg.body.accessToken as string;
    await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
    const circle = await request(app).post('/circles').set(auth(token)).send({ name: 'Family' });
    await request(app).post(`/circles/${circle.body.circle.id}/contacts`).set(auth(token)).send({
      name: 'Mom',
      relationship: 'Mother',
      email: 'mom@example.com',
      phone: '+919811112222',
      role: 'watcher',
    });
    const started = await request(app)
      .post('/trips')
      .set(auth(token))
      .send({
        circleIds: [circle.body.circle.id],
        origin: { lat: 12.9352, lng: 77.6245 },
        destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
        expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
      });
    expect(started.status).toBe(201);
    const tripId = started.body.trip._id as string;

    expect(await startDemoMover(tripId)).toBe(false);
    await advanceDemoTrip(tripId);
    expect(isDemoMoving(tripId)).toBe(false);
    expect(await LocationModel.countDocuments({ tripId })).toBe(0);

    const list = await request(app).get('/trips').set(auth(token));
    expect(list.body.trips[0].isDemo).toBe(false);
  });
});
