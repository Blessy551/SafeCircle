import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const SAFE = '1357';
const DURESS = '2468';
const WRONG = '0000';
const HERE = { lat: 12.96, lng: 77.59 };
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());

let riya: { token: string; id: string };
let mom: { token: string; id: string };
let circleId: string;

async function register(name: string, email: string) {
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  return { token: res.body.accessToken as string, id: res.body.user.id as string };
}

const post = (path: string, body?: object) => request(app).post(path).set(auth(riya.token)).send(body);
const alerts = (tripId: string, reason: string) => AlertModel.find({ tripId, reason });
const momInbox = async () =>
  (await request(app).get('/notifications').set(auth(mom.token))).body.notifications as Array<{ kind: string; text: string }>;

async function startTrip(etaMs = 30 * 60 * 1000): Promise<string> {
  const res = await post('/trips', {
    circleIds: [circleId],
    origin: { lat: 12.95, lng: 77.58 },
    destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
    expectedArrival: new Date(Date.now() + etaMs).toISOString(),
  });
  expect(res.status).toBe(201);
  return res.body.trip._id as string;
}

async function pressSos(tripId: string) {
  await post(`/trips/${tripId}/sos`, { sosId: newUuid(), triggeredBy: 'button', location: HERE }).expect(201);
  await vi.waitFor(async () => expect((await alerts(tripId, 'sos')).length).toBeGreaterThan(0), 3000);
}

const stop = (tripId: string, pin: string | undefined, stopId = newUuid()) =>
  post(`/trips/${tripId}/sos/stop`, { stopId, pin, location: HERE });

beforeEach(async () => {
  riya = await register('Riya', 'riya@example.com');
  mom = await register('Mom', 'mom@example.com');
  await request(app).put('/me').set(auth(riya.token)).send({ safePin: SAFE, duressPin: DURESS });
  circleId = (await post('/circles', { name: 'Family' })).body.circle.id;
  await post(`/circles/${circleId}/contacts`, {
    name: 'Mom',
    relationship: 'Mother',
    email: 'mom@example.com',
    phone: '+919811112222',
    role: 'responder',
  });
});

describe('stopping an SOS during a trip', () => {
  it('does not raise the SOS again when the stopped SOS is delivered a second time', async () => {
    const tripId = await startTrip();
    // The app lost the first answer, so its offline queue sends the same SOS again later.
    const press = { sosId: newUuid(), triggeredBy: 'button', location: HERE };
    await post(`/trips/${tripId}/sos`, press).expect(201);
    await stop(tripId, SAFE).expect(200);

    await post(`/trips/${tripId}/sos`, press).expect(200);
    expect((await TripModel.findById(tripId))!.status).toBe('active');
    await post('/me/sos', press).expect(200);
    expect((await TripModel.findById(tripId))!.status).toBe('active');

    // A new press still works.
    await post(`/trips/${tripId}/sos`, { ...press, sosId: newUuid() }).expect(201);
    expect((await TripModel.findById(tripId))!.status).toBe('sos');
  });

  it('keeps the trip going with the safe PIN, and tells the circle once', async () => {
    const tripId = await startTrip();
    await pressSos(tripId);

    const stopId = newUuid();
    const res = await stop(tripId, SAFE, stopId);
    expect(res.status).toBe(200);
    expect(res.body.trip.status).toBe('active');
    expect(res.body.trip.endedAt).toBeNull();
    expect(JSON.stringify(res.body)).not.toMatch(/sosStopId/);
    const saved = (await TripModel.findById(tripId))!;
    expect(saved.status).toBe('active');
    expect(saved.endedAt).toBeNull();

    // The ETA check-in is armed again, for the ETA itself.
    const eta = await TimerModel.find({ tripId, type: 'eta_due', status: 'pending' });
    expect(eta).toHaveLength(1);
    expect(eta[0].dueAt.getTime()).toBe(saved.expectedArrival.getTime());

    // Email and SMS to Mom that the SOS was stopped, no arrival message.
    await vi.waitFor(async () => expect(await alerts(tripId, 'sos_stopped')).toHaveLength(2), 3000);
    expect((await alerts(tripId, 'sos_stopped')).map((a) => a.channel).sort()).toEqual(['email', 'sms']);
    expect(await alerts(tripId, 'all_clear')).toHaveLength(0);
    await vi.waitFor(async () =>
      expect((await momInbox()).map((n) => n.text)).toContain('Riya stopped the SOS and is safe. The trip to Library goes on.'),
    );

    // A retry after a lost answer gets the same answer and alerts nobody again.
    const again = await stop(tripId, SAFE, stopId);
    expect(again.status).toBe(200);
    expect(again.body.trip.status).toBe('active');
    await new Promise((r) => setTimeout(r, 200));
    expect(await alerts(tripId, 'sos_stopped')).toHaveLength(2);

    // The trip can still end normally afterwards.
    expect((await post(`/trips/${tripId}/arrive`, { pin: SAFE })).body.trip.status).toBe('arrived');
  });

  it('starts a second SOS with nobody answering yet, and the same answer is news again', async () => {
    const respond = () =>
      request(app).post(`/family/people/${riya.id}/respond`).set(auth(mom.token)).send({ action: 'on_my_way' }).expect(201);
    const responses = async () =>
      (await request(app).get(`/family/people/${riya.id}/trip`).set(auth(mom.token))).body.responses as unknown[];
    const told = async () =>
      ((await request(app).get('/notifications').set(auth(riya.token))).body.notifications as Array<{ id: string; kind: string }>)
        .filter((n) => n.kind === 'on_the_way')
        .map((n) => n.id);

    const tripId = await startTrip();
    await pressSos(tripId);
    await respond();
    await vi.waitFor(async () => expect(await told()).toHaveLength(1));
    const [first] = await told();

    await stop(tripId, SAFE).expect(200);
    await pressSos(tripId);
    expect(await responses()).toEqual([]);
    await respond();
    await vi.waitFor(async () => expect(await told()).toHaveLength(1));
    expect(await told()).not.toContain(first);
  });

  it('works again for a second SOS on the same trip', async () => {
    const tripId = await startTrip();
    await pressSos(tripId);
    await stop(tripId, SAFE).expect(200);
    await pressSos(tripId);
    expect((await TripModel.findById(tripId))!.status).toBe('sos');
    await stop(tripId, SAFE).expect(200);
    expect((await TripModel.findById(tripId))!.status).toBe('active');
    await vi.waitFor(async () => expect(await alerts(tripId, 'sos_stopped')).toHaveLength(4), 3000);
  });

  it('checks in at once when the ETA has already passed', async () => {
    const tripId = await startTrip();
    await pressSos(tripId);
    await TripModel.updateOne({ _id: tripId }, { $set: { expectedArrival: new Date(Date.now() - 60_000) } });
    const before = Date.now();
    await stop(tripId, SAFE).expect(200);
    const [eta] = await TimerModel.find({ tripId, type: 'eta_due', status: 'pending' });
    expect(eta.dueAt.getTime()).toBeGreaterThanOrEqual(before - 1000);
    expect(eta.dueAt.getTime()).toBeLessThanOrEqual(Date.now());
  });

  it('keeps the SOS for a missing or wrong PIN', async () => {
    const tripId = await startTrip();
    await pressSos(tripId);
    expect((await stop(tripId, undefined)).body.error.code).toBe('PIN_REQUIRED');
    expect((await stop(tripId, WRONG)).status).toBe(403);
    expect((await TripModel.findById(tripId))!.status).toBe('sos');
    expect(await alerts(tripId, 'sos_stopped')).toHaveLength(0);
  });

  it('looks stopped for the duress PIN, while the circle gets a silent SOS', async () => {
    const tripId = await startTrip();
    await pressSos(tripId);
    const before = (await alerts(tripId, 'sos')).length;

    const stopId = newUuid();
    const res = await stop(tripId, DURESS, stopId);
    expect(res.status).toBe(200);
    expect(res.body.trip.status).toBe('active');
    expect(JSON.stringify(res.body)).not.toMatch(/duress|sos/i);
    expect((await TripModel.findById(tripId))!.status).toBe('sos');
    await vi.waitFor(async () => expect((await alerts(tripId, 'sos')).length).toBe(before + 2), 3000);
    for (const a of (await alerts(tripId, 'sos')).slice(-2)) expect(a.body).toContain('Do not call or text them');
    expect(await alerts(tripId, 'sos_stopped')).toHaveLength(0);

    // A retry answers the same and alerts nobody again.
    const again = await stop(tripId, DURESS, stopId);
    expect(again.status).toBe(200);
    expect(again.body.trip.status).toBe('active');
    await new Promise((r) => setTimeout(r, 200));
    expect((await alerts(tripId, 'sos')).length).toBe(before + 2);
  });

  it('refuses when there is no SOS, or on an SOS-only emergency trip', async () => {
    const tripId = await startTrip();
    expect((await stop(tripId, SAFE)).body.error.code).toBe('SOS_NOT_ACTIVE');
    await post(`/trips/${tripId}/arrive`, { pin: SAFE }).expect(200);

    const sos = await post('/me/sos', { sosId: newUuid(), triggeredBy: 'button', location: HERE }).expect(201);
    const emergencyId = sos.body.trip._id as string;
    const res = await stop(emergencyId, SAFE);
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('SOS_NOT_ACTIVE');
    expect((await TripModel.findById(emergencyId))!.status).toBe('sos');
  });
});
