import { spawn } from 'node:child_process';
import http from 'node:http';
import mongoose from 'mongoose';
import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { initSocket } from '../src/realtime/socket.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const SAFE = '1357';
const DURESS = '2468';
const WRONG = '0000';
const HERE = { lat: 12.96, lng: 77.59 };
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());

async function register(name: string, email: string): Promise<{ token: string; id: string }> {
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  return { token: res.body.accessToken, id: res.body.user.id };
}

let riya: { token: string; id: string };
let mom: { token: string; id: string };
let circleId: string;

async function startTrip() {
  const res = await request(app)
    .post('/trips')
    .set(auth(riya.token))
    .send({
      circleIds: [circleId],
      origin: { lat: 12.95, lng: 77.58 },
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
  expect(res.status).toBe(201);
  return { tripId: res.body.trip._id as string, shareToken: res.body.shareLinks[0].token as string };
}

const post = (path: string, body?: object) => request(app).post(path).set(auth(riya.token)).send(body);
const sosAlerts = (tripId: string) => AlertModel.find({ tripId, reason: 'sos' });
const myTrips = async () => (await request(app).get('/trips').set(auth(riya.token))).body.trips;
const myNotices = async () => (await request(app).get('/notifications').set(auth(riya.token))).body.notifications;

/** Email and SMS to the one contact, worded so that nobody calls the traveller. */
async function expectSilentAlert(tripId: string, count = 2) {
  await vi.waitFor(async () => expect(await sosAlerts(tripId)).toHaveLength(count), 3000);
  const latest = (await sosAlerts(tripId)).slice(-2);
  for (const a of latest) expect(a.body).toContain('Do not call or text them');
}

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

describe('ending a trip needs the PIN', () => {
  it.each(['arrive', 'cancel'])('rejects %s without a PIN, and does not count it as a wrong one', async (action) => {
    const { tripId } = await startTrip();
    for (let i = 0; i < 6; i++) {
      const res = await post(`/trips/${tripId}/${action}`);
      expect(res.status).toBe(403);
      expect(res.body.error.code).toBe('PIN_REQUIRED');
    }
    expect((await TripModel.findById(tripId))!.status).toBe('active');
    expect((await post(`/trips/${tripId}/${action}`, { pin: SAFE })).status).toBe(200);
  });

  it('rejects the check-in answer "safe" without a PIN, but not "need more time"', async () => {
    const { tripId } = await startTrip();
    await triggerCheckin(tripId, 'eta_passed');
    const safe = await post(`/trips/${tripId}/checkin`, { checkinId: newUuid(), answer: 'safe' });
    expect(safe.body.error.code).toBe('PIN_REQUIRED');
    const more = await post(`/trips/${tripId}/checkin`, { checkinId: newUuid(), answer: 'not_yet' });
    expect(more.status).toBe(200);
  });

  it('does not let a running trip be deleted instead', async () => {
    const { tripId } = await startTrip();
    const del = () => request(app).delete(`/trips/${tripId}`).set(auth(riya.token));
    expect((await del()).body.error.code).toBe('TRIP_OPEN');
    await post(`/trips/${tripId}/arrive`, { pin: SAFE });
    expect((await del()).status).toBe(204);
    expect(await TripModel.countDocuments({})).toBe(0);
  });

  it('ends with the safe PIN, and repeating the call changes nothing', async () => {
    const { tripId } = await startTrip();
    const res = await post(`/trips/${tripId}/arrive`, { pin: SAFE, location: HERE });
    expect(res.status).toBe(200);
    expect(res.body.trip.status).toBe('arrived');
    expect((await TripModel.findById(tripId))!.status).toBe('arrived');
    expect((await post(`/trips/${tripId}/arrive`, { pin: SAFE })).body).toEqual(res.body);
    expect(await SosEventModel.countDocuments({})).toBe(0);
  });

  it('rejects a wrong PIN, never treats it as duress, and locks after five', async () => {
    const { tripId } = await startTrip();
    const first = await post(`/trips/${tripId}/arrive`, { pin: WRONG });
    expect(first.status).toBe(403);
    expect(first.body.error).toEqual({ code: 'INVALID_PIN', message: 'Incorrect PIN. 4 tries left.' });
    for (let i = 0; i < 3; i++) await post(`/trips/${tripId}/cancel`, { pin: WRONG });
    const fifth = await post(`/trips/${tripId}/checkin`, { checkinId: newUuid(), answer: 'safe', pin: WRONG });
    expect(fifth.status).toBe(429);
    expect(fifth.body.error.code).toBe('PIN_LOCKED');
    expect((await post(`/trips/${tripId}/arrive`, { pin: SAFE })).status).toBe(429);

    const trip = (await TripModel.findById(tripId))!;
    expect(trip.status).toBe('active');
    expect(trip.duress).toBeFalsy();
    expect(await SosEventModel.countDocuments({})).toBe(0);
  });
});

describe('ending a trip with the duress PIN', () => {
  const ways: Array<[string, string, (id: string, pin: string) => ReturnType<typeof post>]> = [
    ['arrive', 'arrived', (id, pin) => post(`/trips/${id}/arrive`, { pin, location: HERE })],
    ['cancel', 'cancelled', (id, pin) => post(`/trips/${id}/cancel`, { pin, location: HERE })],
    [
      'check-in',
      'arrived',
      (id, pin) => post(`/trips/${id}/checkin`, { checkinId: newUuid(), answer: 'safe', pin, location: HERE }),
    ],
  ];

  it.each(ways)('%s answers like the safe PIN, but alerts silently and keeps the trip', async (_n, shown, end) => {
    const real = await startTrip();
    const safe = await end(real.tripId, SAFE);
    const { tripId, shareToken } = await startTrip();
    const duress = await end(tripId, DURESS);

    expect(duress.status).toBe(safe.status);
    const shape = (b: { trip: Record<string, unknown> }) =>
      Object.fromEntries(Object.entries(b.trip).map(([k, v]) => [k, v === null ? 'null' : typeof v]));
    expect(shape(duress.body)).toEqual(shape(safe.body));
    expect(Object.keys(duress.body)).toEqual(Object.keys(safe.body));
    expect(duress.body.trip.status).toBe(shown);
    expect(duress.body.trip.endedReason).toBe(safe.body.trip.endedReason);

    // Stored in MongoDB: read it back raw, with nothing kept in the process.
    const stored = await mongoose.connection.db!
      .collection('trips')
      .findOne({ _id: new mongoose.Types.ObjectId(tripId) });
    expect(stored).toMatchObject({ status: 'sos', endedAt: null, duress: { shownStatus: shown } });
    await expectSilentAlert(tripId);
    expect((await SosEventModel.findOne({ tripId }))!.location).toMatchObject(HERE);

    // Followers still see the trip.
    const view = await request(app).get(`/share/${shareToken}`);
    expect(view.body.trip).toMatchObject({ status: 'sos', silent: true });
  });

  it('survives a server restart', async () => {
    const { tripId } = await startTrip();
    await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    await expectSilentAlert(tripId);

    // A second, real server process that shares nothing with this one but the database.
    // Below the ports the system hands out, which the other test files use at the same time.
    const port = 20_000 + Math.floor(Math.random() * 10_000);
    const { host, port: dbPort, name } = mongoose.connection;
    const server = spawn(process.execPath, ['--import', 'tsx', 'src/server.ts'], {
      env: { ...process.env, PORT: String(port), MONGO_URI: `mongodb://${host}:${dbPort}/${name}` },
      stdio: 'ignore',
    });
    try {
      const restarted = `http://127.0.0.1:${port}`;
      await vi.waitFor(async () => expect((await fetch(`${restarted}/health`)).status).toBe(200), {
        timeout: 20_000,
        interval: 200,
      });
      const list = await request(restarted).get('/trips').set(auth(riya.token));
      expect(list.body.trips[0].status).toBe('arrived');
      const points = [{ pointId: newUuid(), ...HERE, accuracy: 10, ts: new Date().toISOString() }];
      const sent = await request(restarted).post(`/trips/${tripId}/locations`).set(auth(riya.token)).send({ points });
      expect(sent.status).toBe(201);
      expect(await LocationModel.countDocuments({ tripId })).toBe(1);
      const view = await request(restarted).get('/family/status').set(auth(mom.token));
      expect(view.body.people[0].trip).toMatchObject({ id: tripId, status: 'sos', silent: true });
    } finally {
      const exited = new Promise((r) => server.once('exit', r));
      server.kill();
      await exited;
    }
  });

  it('shows the traveller nothing, while followers see a silent SOS first', async () => {
    const { tripId, shareToken } = await startTrip();
    await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    await expectSilentAlert(tripId);
    await startTrip();

    const status = await request(app).get('/family/status').set(auth(mom.token));
    expect(status.body.people[0].trip).toMatchObject({ id: tripId, status: 'sos', silent: true });
    const inbox = async () => (await request(app).get('/notifications').set(auth(mom.token))).body.notifications;
    await vi.waitFor(async () =>
      expect((await inbox()).map((n: { text: string }) => n.text)).toContain(
        'Silent SOS: Riya may be in danger. Do not call or text them.',
      ),
    );

    // People respond, and none of it reaches the traveller.
    await request(app).post(`/share/${shareToken}/ack`).send({});
    await request(app).post(`/family/people/${riya.id}/respond`).set(auth(mom.token)).send({ action: 'on_my_way' });
    await new Promise((r) => setTimeout(r, 200));
    expect((await myNotices()).filter((n: { tripId: string }) => n.tripId === tripId)).toEqual([]);
    expect((await request(app).get(`/trips/${tripId}/share-links`).set(auth(riya.token))).body.shareLinks).toEqual([]);
    const one = await request(app).get(`/trips/${tripId}`).set(auth(riya.token));
    expect(one.body.trip.status).toBe('arrived');
    expect(JSON.stringify(one.body)).not.toMatch(/duress|sos/i);

    // Deleting it looks like it worked, and does nothing.
    expect((await request(app).delete(`/trips/${tripId}`).set(auth(riya.token))).status).toBe(204);
    expect((await TripModel.findById(tripId))!.status).toBe('sos');
  });

  it('pushes the SOS and responses to followers only', async () => {
    const io = initSocket(http.createServer());
    const pushed: Array<{ room: string; event: string; data: Record<string, unknown> }> = [];
    vi.spyOn(io, 'to').mockImplementation(((room: string) => ({
      emit: (event: string, data: Record<string, unknown>) => pushed.push({ room, event, data }),
    })) as never);
    const { tripId, shareToken } = await startTrip();
    await vi.waitFor(() => expect(pushed.filter((p) => p.event === 'alert')).toHaveLength(2));
    const sendPoint = () =>
      post(`/trips/${tripId}/locations`, {
        points: [{ pointId: newUuid(), ...HERE, accuracy: 10, ts: new Date().toISOString() }],
      });
    await sendPoint();
    pushed.length = 0;
    await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    await expectSilentAlert(tripId);
    await request(app).post(`/share/${shareToken}/ack`).send({});
    await sendPoint();

    const to = (who: string) => pushed.filter((p) => p.room === `trip:${tripId}:${who}`);
    expect(to('owner').map((p) => [p.event, p.data.state])).toEqual([['status', 'arrived']]);
    expect(JSON.stringify(to('owner'))).not.toMatch(/silent|sos/i);
    expect(to('watchers').find((p) => p.event === 'status')!.data).toMatchObject({ state: 'sos', silent: true });
    expect(to('watchers').some((p) => p.event === 'ack')).toBe(true);
    // The newest position when the SOS went out, then the new point.
    await vi.waitFor(() => expect(to('watchers').filter((p) => p.event === 'location')).toHaveLength(2));
  });

  it('alerts once when the call is repeated, and fails like the safe PIN does', async () => {
    const { tripId } = await startTrip();
    const first = await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    const again = await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    expect(again.body).toEqual(first.body);
    await new Promise((r) => setTimeout(r, 200));
    expect(await sosAlerts(tripId)).toHaveLength(2);

    const other = await startTrip();
    await post(`/trips/${other.tripId}/arrive`, { pin: SAFE });
    const a = await post(`/trips/${tripId}/cancel`, { pin: DURESS });
    const b = await post(`/trips/${other.tripId}/cancel`, { pin: SAFE });
    expect([a.status, a.body]).toEqual([b.status, b.body]);
    expect(a.status).toBe(409);
  });

  it('is closed, with an all-clear, when the safe PIN later ends another trip', async () => {
    const { tripId } = await startTrip();
    await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    await expectSilentAlert(tripId);
    const next = await startTrip();
    await post(`/trips/${next.tripId}/arrive`, { pin: SAFE });
    const old = (await TripModel.findById(tripId))!;
    expect(old.status).toBe('arrived');
    expect(old.duress).toBeNull();
    await vi.waitFor(async () => expect(await AlertModel.countDocuments({ tripId, reason: 'all_clear' })).toBe(1));
  });

  it('opens a new trip for an SOS pressed after a fake end', async () => {
    const { tripId } = await startTrip();
    await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    const sos = await post('/me/sos', { sosId: newUuid(), triggeredBy: 'button', location: HERE });
    expect(sos.status).toBe(201);
    expect(sos.body.trip._id).not.toBe(tripId);
    expect(sos.body.trip.status).toBe('sos');
  });
});

describe('cancelling an SOS', () => {
  const cancel = (pin?: string) => post('/me/sos/cancel', { sosId: newUuid(), pin, location: HERE });

  it('sends nothing for the safe PIN', async () => {
    const { tripId } = await startTrip();
    const res = await cancel(SAFE);
    expect([res.status, res.body]).toEqual([200, { cancelled: true }]);
    expect((await TripModel.findById(tripId))!.status).toBe('active');
    expect(await SosEventModel.countDocuments({})).toBe(0);
  });

  it('does nothing for a missing or wrong PIN, except count the wrong one', async () => {
    const { tripId } = await startTrip();
    expect((await cancel()).body.error.code).toBe('PIN_REQUIRED');
    for (let left = 4; left > 0; left--) {
      expect((await cancel(WRONG)).body.error.message).toMatch(`Incorrect PIN. ${left} `);
    }
    expect((await cancel(WRONG)).body.error.code).toBe('PIN_LOCKED');
    expect((await TripModel.findById(tripId))!.status).toBe('active');
    expect(await SosEventModel.countDocuments({})).toBe(0);
  });

  it('answers the duress PIN like a real cancel, and the running trip looks unchanged', async () => {
    const { tripId } = await startTrip();
    const res = await cancel(DURESS);
    expect([res.status, res.body]).toEqual([200, { cancelled: true }]);
    await expectSilentAlert(tripId);
    expect(await TripModel.findById(tripId)).toMatchObject({ status: 'sos', duress: { shownStatus: 'active' } });
    expect((await myTrips()).map((t: { status: string }) => t.status)).toEqual(['active']);

    // Forced to end it as well: a second silent alert. The safe PIN then really ends it.
    await post(`/trips/${tripId}/arrive`, { pin: DURESS });
    await expectSilentAlert(tripId, 4);
    expect((await myTrips())[0].status).toBe('arrived');
    await post(`/trips/${tripId}/arrive`, { pin: SAFE });
    expect((await TripModel.findById(tripId))!.status).toBe('arrived');
  });

  it('can still be cancelled or extended like a normal trip after a fake cancel', async () => {
    const a = await startTrip();
    await triggerCheckin(a.tripId, 'eta_passed');
    await cancel(DURESS);
    const more = await post(`/trips/${a.tripId}/checkin`, { checkinId: newUuid(), answer: 'not_yet' });
    expect(more.body.trip).toMatchObject({ status: 'active', extensions: 1 });
    expect((await TripModel.findById(a.tripId))!.status).toBe('sos');
    const res = await post(`/trips/${a.tripId}/cancel`, { pin: SAFE });
    expect([res.status, res.body.trip.status]).toEqual([200, 'cancelled']);
  });

  it('raises a hidden SOS for the duress PIN when no trip is running', async () => {
    const res = await cancel(DURESS);
    expect([res.status, res.body]).toEqual([200, { cancelled: true }]);
    const trip = (await TripModel.findOne({ userId: riya.id }))!;
    expect(trip.status).toBe('sos');
    await expectSilentAlert(String(trip._id));
    expect(await myTrips()).toEqual([]);
    expect((await request(app).get(`/trips/${trip._id}`).set(auth(riya.token))).status).toBe(404);
  });

  it('answers the same when there is nobody to alert', async () => {
    const lone = await register('Lone', 'lone@example.com');
    await request(app).put('/me').set(auth(lone.token)).send({ safePin: SAFE, duressPin: DURESS });
    const res = await request(app).post('/me/sos/cancel').set(auth(lone.token)).send({ sosId: newUuid(), pin: DURESS });
    expect([res.status, res.body]).toEqual([200, { cancelled: true }]);
  });
});

describe('home safety confirmation', () => {
  it('keeps a silent SOS after duress, then resolves it once without a visible trip', async () => {
    await post('/me/sos/cancel', { pin: DURESS, sosId: newUuid() }).expect(200);
    const trip = await TripModel.findOne({ userId: riya.id }).orFail();
    expect(await myTrips()).toEqual([]);
    const safe = (pin: string) => post('/me/sos/safe', { pin });
    await safe(WRONG).expect(403);
    const masked = await safe(DURESS).expect(200);
    expect((await TripModel.findById(trip._id))?.status).toBe('sos');
    const real = await safe(SAFE).expect(200);
    expect(real.body).toEqual(masked.body);
    expect(real.body).toEqual({ ok: true });
    await safe(SAFE).expect(200);
    expect((await TripModel.findById(trip._id))?.status).toBe('arrived');
    await vi.waitFor(async () => expect(await AlertModel.countDocuments({
      tripId: trip._id, reason: 'all_clear',
    })).toBe(1));
  });

  it('closes a visible SOS too, so followers stop seeing it', async () => {
    const sos = await post('/me/sos', { sosId: newUuid(), triggeredBy: 'button', location: HERE }).expect(201);
    const tripId = sos.body.trip._id as string;
    const momSees = async () => (await request(app).get('/family/status').set(auth(mom.token))).body.people[0].trip.status;
    expect(await momSees()).toBe('sos');
    await post('/me/sos/safe', { pin: DURESS }).expect(200);
    expect((await TripModel.findById(tripId))?.status).toBe('sos');
    await post('/me/sos/safe', { pin: SAFE }).expect(200);
    expect((await TripModel.findById(tripId))?.status).toBe('arrived');
    expect(await momSees()).toBe('arrived');
  });

  it('honours lockout and leaves ordinary trips open', async () => {
    const { tripId } = await startTrip();
    await post('/me/sos/safe', { pin: SAFE }).expect(200);
    for (let i = 0; i < 5; i++) await post('/me/sos/safe', { pin: WRONG });
    await post('/me/sos/safe', { pin: SAFE }).expect(429);
    expect((await TripModel.findById(tripId))?.status).toBe('active');
  });
});

it('allows just one concurrent start, keeps SOS available and releases the trip after arrival', async () => {
  const start = () => post('/trips', {
    circleIds: [circleId],
    destination: { ...HERE, label: 'Library' },
    expectedArrival: new Date(Date.now() + 1800000).toISOString(),
  });
  const replies = await Promise.all([start(), start()]);
  expect(replies.map(r => r.status).sort()).toEqual([201, 409]);
  expect(replies.find(r => r.status === 409)?.body.error.code).toBe('TRIP_ALREADY_OPEN');
  const id = replies.find(r => r.status === 201)!.body.trip._id;
  const sos = await post('/me/sos', { sosId: newUuid() }).expect(201);
  expect(sos.body.trip._id).toBe(id);
  await start().expect(409);
  await post('/trips/' + id + '/arrive', { pin: SAFE }).expect(200);
  await start().expect(201);
});
