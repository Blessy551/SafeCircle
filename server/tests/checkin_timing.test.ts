import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { registerAgents } from '../src/agents/index.js';
import { evaluateLocations, resetRiskAgentState } from '../src/agents/riskAgent.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();
const app = createApp();
beforeAll(() => registerAgents());
beforeEach(() => resetRiskAgentState());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
const MIN = 60 * 1000;
const HOME = { lat: 12.9, lng: 77.6 };
/** About 5 km north and 5 km east of home: 7 km in a straight line. */
const COLLEGE = { lat: 12.945, lng: 77.646 };
const ROADSIDE = { lat: 12.92, lng: 77.62 };

async function startTrip() {
  const riya = (await registerUser(app, { name: 'Riya', email: 'riya-t@example.com', phone: '+919876543210', password: 'password123' })).body.accessToken as string;
  const mom = (await registerUser(app, { name: 'Mom', email: 'mom-t@example.com', phone: '+919876543211', password: 'password123' })).body.accessToken as string;
  await request(app).put('/me').set(auth(riya)).send({ safePin: '1357' });
  const circle = (await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' })).body.circle;
  await request(app).post('/circles/join').set(auth(mom)).send({ code: circle.code }).expect(200);
  const eta = new Date(Date.now() + 60 * MIN);
  const res = await request(app).post('/trips').set(auth(riya)).send({
    circleIds: [circle.id], origin: HOME, destination: { ...COLLEGE, label: 'College' }, expectedArrival: eta.toISOString(),
  }).expect(201);
  return { riya, mom, tripId: res.body.trip._id as string, eta };
}

const point = (lat: number, lng: number, ts: number) => ({ pointId: newUuid(), lat, lng, accuracy: 10, ts: new Date(ts) });
const settle = () => new Promise((r) => setTimeout(r, 150));
const status = async (tripId: string) => (await TripModel.findById(tripId))!.status;

/** One fix a minute in one place, the last of them [silent] minutes ago, then the stall check runs. */
async function stay(tripId: string, at: { lat: number; lng: number }, minutes: number, silent: number) {
  const last = Date.now() - silent * MIN;
  await LocationModel.deleteMany({ tripId });
  await LocationModel.insertMany(Array.from({ length: minutes + 1 }, (_, m) => ({ tripId, ...point(at.lat, at.lng, last - m * MIN) })));
  await TripModel.updateOne({ _id: tripId }, { $set: { lastActivityAt: new Date(last), lastContactAt: new Date() } });
  await TimerModel.updateOne({ tripId, type: 'stall_check', status: 'pending' }, { $set: { dueAt: new Date(0) } });
  await processDueTimers();
  await settle();
}
const heartbeat = async (token: string, tripId: string) =>
  (await request(app).post(`/trips/${tripId}/heartbeat`).set(auth(token)).expect(200)).body;

const notYet = (token: string, tripId: string) =>
  request(app).post(`/trips/${tripId}/checkin`).set(auth(token)).send({ checkinId: newUuid(), answer: 'not_yet' });

describe('check-ins during a trip', () => {
  it('does not ask on an ordinary road that turns a corner', async () => {
    const { tripId } = await startTrip();
    // Straight north, then straight east: 3.5 km from the straight line at the corner.
    const t = Date.now();
    await evaluateLocations({ tripId, points: [0.01, 0.02, 0.03, 0.045].map((d, i) => point(HOME.lat + d, HOME.lng, t + i * MIN)) });
    await settle();
    expect(await status(tripId)).toBe('active');
  });

  it('asks when the traveller is far off the way', async () => {
    const { tripId } = await startTrip();
    const t = Date.now();
    await evaluateLocations({ tripId, points: [0.045, 0.05].map((d, i) => point(HOME.lat - d, HOME.lng - d, t + i * MIN)) });
    await settle();
    expect(await status(tripId)).toBe('checkin_due');
  });

  it('does not ask at a red light or bus stop, and asks after 20 minutes, also when the phone sends nothing', async () => {
    const { riya, tripId } = await startTrip();
    await stay(tripId, ROADSIDE, 5, 14);
    expect(await status(tripId)).toBe('active');
    await stay(tripId, ROADSIDE, 5, 16);
    expect(await status(tripId)).toBe('checkin_due');
    expect(await heartbeat(riya, tripId)).toMatchObject({ status: 'checkin_due', checkinStalled: true });
  });

  it('does not call waiting at the destination a stall', async () => {
    const { tripId } = await startTrip();
    await stay(tripId, { lat: COLLEGE.lat + 0.0005, lng: COLLEGE.lng }, 30, 0);
    expect(await status(tripId)).toBe('active');
    expect(await TimerModel.countDocuments({ tripId, type: 'stall_check', status: 'pending' })).toBe(1);
  });

  it('still asks "Did you reach safely?" at the arrival time and off the way', async () => {
    const { riya, tripId } = await startTrip();
    for (const reason of ['eta_passed', 'deviation']) {
      await triggerCheckin(tripId, reason);
      expect(await heartbeat(riya, tripId)).toMatchObject({ status: 'checkin_due', checkinStalled: false });
      await notYet(riya, tripId).expect(200);
    }
  });

  it('keeps the arrival time and the two extensions when a check-in before arrival is answered', async () => {
    const { riya, tripId, eta } = await startTrip();
    await stay(tripId, ROADSIDE, 20, 1);
    expect(await status(tripId)).toBe('checkin_due');
    await notYet(riya, tripId).expect(200);
    const trip = (await TripModel.findById(tripId))!;
    expect(trip).toMatchObject({ status: 'active', extensions: 0 });
    expect(trip.expectedArrival!.getTime()).toBe(eta.getTime());
    // The arrival check-in is still coming.
    expect(await TimerModel.countDocuments({ tripId, type: 'eta_due', status: 'pending', dueAt: eta })).toBe(1);

    // Still standing there a while later: they already answered.
    await stay(tripId, ROADSIDE, 25, 1);
    expect(await status(tripId)).toBe('active');
  });
});
