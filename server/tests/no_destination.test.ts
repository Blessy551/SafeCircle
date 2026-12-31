import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { evaluateLocations, resetRiskAgentState } from '../src/agents/riskAgent.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { renderSmsBody } from '../src/alerts/templates.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { RiskEventModel } from '../src/modules/checkins/riskEvents.model.js';
import { RouteProfileModel } from '../src/modules/routes/routes.model.js';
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
const DAY = 24 * 60 * MIN;
const HOME = { lat: 12.9, lng: 77.6 };
const WAIT = { timeout: 5000, interval: 50 };
/** For checking that nothing happens. Anything that should happen is waited for. */
const settle = () => new Promise((r) => setTimeout(r, 200));

async function people() {
  const riya = (await registerUser(app, { name: 'Riya', email: 'riya-n@example.com', phone: '+919876543210', password: 'password123' })).body.accessToken as string;
  const momReg = (await registerUser(app, { name: 'Mom', email: 'mom-n@example.com', phone: '+919876543211', password: 'password123' })).body;
  const mom = momReg.accessToken as string;
  await request(app).put('/me').set(auth(riya)).send({ safePin: '1357' });
  const circle = (await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' })).body.circle;
  await request(app).post('/circles/join').set(auth(mom)).send({ code: circle.code }).expect(200);
  return { riya, mom, circleId: circle.id as string };
}

async function start(extra: Record<string, unknown> = {}) {
  const p = await people();
  const res = await request(app).post('/trips').set(auth(p.riya)).send({ circleIds: [p.circleId], origin: HOME, ...extra }).expect(201);
  const tripId = res.body.trip._id as string;
  await vi.waitFor(async () => expect(await AlertModel.countDocuments({ tripId })).toBe(2), WAIT);
  return { ...p, tripId, trip: res.body.trip, token: res.body.shareLinks[0].token as string };
}

const load = async (tripId: string) => (await TripModel.findById(tripId))!;
const reaches = (tripId: string, status: string) =>
  vi.waitFor(async () => expect((await load(tripId)).status).toBe(status), WAIT);
const runEtaTimer = async (tripId: string) => {
  await TimerModel.updateOne({ tripId, type: 'eta_due', status: 'pending' }, { $set: { dueAt: new Date(Date.now() - 1000) } });
  await processDueTimers();
};
const answer = (token: string, tripId: string, body: Record<string, unknown>) =>
  request(app).post(`/trips/${tripId}/checkin`).set(auth(token)).send({ checkinId: newUuid(), ...body });

describe('a trip without a destination', () => {
  it('starts, tells the circle and shares the live location', async () => {
    const { riya, mom, tripId, trip, token } = await start();
    expect(trip).toMatchObject({ destination: null, expectedArrival: null, status: 'active' });

    const alerts = await AlertModel.find({ tripId });
    expect(alerts.map((a) => a.channel).sort()).toEqual(['email', 'sms']);
    expect(alerts.find((a) => a.channel === 'sms')!.body).toMatch(/^Cove: Riya started a trip at .*Follow live: http/);
    expect(alerts.find((a) => a.channel === 'email')!.body).toContain('They did not set an arrival time.');
    await vi.waitFor(async () => {
      const notices = (await request(app).get('/notifications').set(auth(mom)).expect(200)).body.notifications;
      expect(notices[0]?.text).toBe('Riya started a trip without a set destination.');
    }, WAIT);

    await request(app).post(`/trips/${tripId}/locations`).set(auth(riya)).send({
      points: [{ pointId: newUuid(), lat: 12.91, lng: 77.61, accuracy: 10, ts: new Date().toISOString() }],
    }).expect((r) => expect(r.status).toBeLessThan(300));
    const view = (await request(app).get(`/share/${token}`).expect(200)).body;
    expect(view.trip).toMatchObject({ destination: null, expectedArrival: null });
    expect(view.lastLocation).toMatchObject({ lat: 12.91, lng: 77.61 });

    // Installed apps from before this option read the destination without a check.
    const status = (await request(app).get('/family/status').set(auth(mom)).expect(200)).body;
    expect(status.people[0].trip).toMatchObject({
      hasDestination: false, expectedArrival: null, destination: { lat: 12.91, lng: 77.61, label: 'No destination set' },
    });
  });

  it('ends with the PIN and learns no route', async () => {
    const { riya, mom, tripId } = await start();
    await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya)).send({ pin: '1357' }).expect(200);
    await settle();
    expect((await load(tripId)).status).toBe('arrived');
    expect(await RouteProfileModel.countDocuments()).toBe(0);
    await vi.waitFor(async () => {
      const notices = (await request(app).get('/notifications').set(auth(mom))).body.notifications;
      expect(notices.map((n: { text: string }) => n.text)).toContain('Riya ended their trip safely.');
    }, WAIT);
  });

  it('never calls a place off the way', async () => {
    const { tripId } = await start();
    const t = Date.now();
    await evaluateLocations({
      tripId,
      points: [0.05, 0.1, 0.2].map((d, i) => ({ pointId: newUuid(), lat: HOME.lat + d, lng: HOME.lng, accuracy: 10, ts: new Date(t + i * MIN) })),
    });
    await settle();
    expect((await load(tripId)).status).toBe('active');
  });

  it('asks once a day, as often as needed, and alerts the circle when nobody answers', async () => {
    const { riya, tripId } = await start();
    expect(await TimerModel.countDocuments({ tripId, type: 'trip_expire' })).toBe(0);
    for (let day = 0; day < 3; day++) {
      const timers = await TimerModel.find({ tripId, type: 'eta_due', status: 'pending' });
      expect(timers).toHaveLength(1);
      expect(Math.abs(timers[0].dueAt.getTime() - Date.now() - DAY)).toBeLessThan(MIN);
      await runEtaTimer(tripId);
      expect((await load(tripId)).status).toBe('checkin_due');
      await answer(riya, tripId, { answer: 'not_yet' }).expect(200);
      expect((await load(tripId)).status).toBe('active');
    }
    await runEtaTimer(tripId);
    for (const type of ['checkin_reprompt', 'checkin_alert']) {
      await TimerModel.updateOne({ tripId, type, status: 'pending' }, { $set: { dueAt: new Date(Date.now() - 1000) } });
      await processDueTimers();
    }
    expect((await load(tripId)).status).toBe('alert');
  });

  describe('stall', () => {
    /** Points as minutes ago and metres north of home, the last batch having arrived [arrived] minutes ago. */
    async function track(tripId: string, points: Array<[ago: number, metres: number, accuracy?: number]>, arrived: number, contact = 0) {
      const now = Date.now();
      await LocationModel.insertMany(points.map(([ago, metres, accuracy = 10]) => ({
        tripId, pointId: newUuid(), lat: HOME.lat + metres / 111_195, lng: HOME.lng, accuracy, ts: new Date(now - ago * MIN),
      })));
      await TripModel.updateOne({ _id: tripId }, {
        $set: { lastActivityAt: new Date(now - arrived * MIN), lastContactAt: new Date(now - contact * MIN) },
      });
    }
    /** Runs the stall check now and returns the minutes until the next one. */
    async function check(tripId: string): Promise<number> {
      await TimerModel.updateOne({ tripId, type: 'stall_check', status: 'pending' }, { $set: { dueAt: new Date(Date.now() - 1000) } });
      await processDueTimers();
      const next = await TimerModel.find({ tripId, type: 'stall_check', status: 'pending' });
      expect(next).toHaveLength(1);
      return Math.round((next[0].dueAt.getTime() - Date.now()) / MIN);
    }

    it('asks although a phone that is not moving sends no points', async () => {
      const { tripId } = await start();
      expect(await TimerModel.countDocuments({ tripId, type: 'stall_check', status: 'pending' })).toBe(1);
      await track(tripId, [[30, 0], [25, 400], [21, 800]], 21);
      await check(tripId);
      await reaches(tripId, 'checkin_due');
    });

    it('asks when GPS only drifts around one place', async () => {
      const { tripId } = await start();
      await track(tripId, [[40, 900], [24, 0], [18, 20], [12, 5], [6, 45, 50], [1, 10]], 1);
      await check(tripId);
      await reaches(tripId, 'checkin_due');
    });

    it('asks indoors, where only rough fixes still arrive', async () => {
      const { tripId } = await start();
      await track(tripId, [[40, 900], [25, 0], [15, 300, 400], [2, 200, 500]], 2);
      await check(tripId);
      await reaches(tripId, 'checkin_due');
    });

    it('waits until 20 minutes after the last movement', async () => {
      const { tripId } = await start();
      await track(tripId, [[30, 0], [15, 500], [8, 1000]], 8);
      expect(await check(tripId)).toBe(12);
      await settle();
      expect((await load(tripId)).status).toBe('active');
    });

    it('is not fooled by a phone clock that runs an hour late', async () => {
      const { tripId } = await start();
      await track(tripId, [[75, 0], [65, 500], [60, 1000]], 0);
      expect(await check(tripId)).toBe(20);
      await settle();
      expect((await load(tripId)).status).toBe('active');
    });

    it('does not take a phone without a connection for a stall', async () => {
      const { tripId } = await start();
      await track(tripId, [[30, 0]], 30, 30);
      expect(await check(tripId)).toBe(5);
      await settle();
      expect((await load(tripId)).status).toBe('active');
    });

    it('asks again only half an hour after the last question', async () => {
      const { riya, tripId } = await start();
      await track(tripId, [[30, 0]], 30);
      await check(tripId);
      await reaches(tripId, 'checkin_due');
      await answer(riya, tripId, { answer: 'not_yet' }).expect(200);
      expect(await load(tripId)).toMatchObject({ status: 'active', extensions: 0, expectedArrival: null });
      await track(tripId, [], 21);
      expect(await check(tripId)).toBe(30);
      await RiskEventModel.updateMany({ tripId }, { $set: { detectedAt: new Date(Date.now() - 31 * MIN) } });
      await check(tripId);
      await reaches(tripId, 'checkin_due');
    });
  });

  it('goes back to the same trip after an SOS is stopped', async () => {
    const { riya, tripId } = await start();
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: newUuid(), triggeredBy: 'button' })
      .expect((r) => expect(r.status).toBeLessThan(300));
    await reaches(tripId, 'sos');
    expect(await TimerModel.countDocuments({ tripId, type: 'eta_due', status: 'pending' })).toBe(0);
    await request(app).post(`/trips/${tripId}/sos/stop`).set(auth(riya)).send({ stopId: newUuid(), pin: '1357' }).expect(200);
    expect((await load(tripId)).status).toBe('active');
    expect(await TimerModel.countDocuments({ tripId, type: 'eta_due', status: 'pending' })).toBe(1);
  });

  it('checks on the traveller at the arrival time when they set one', async () => {
    const eta = new Date(Date.now() + 45 * MIN);
    const { tripId } = await start({ expectedArrival: eta.toISOString() });
    expect(await TimerModel.countDocuments({ tripId, type: 'eta_due', dueAt: eta })).toBe(1);
    expect((await AlertModel.findOne({ tripId, channel: 'sms' }))!.body).toMatch(/Expected by .* IST.*Follow live: http/);
    await runEtaTimer(tripId);
    expect((await load(tripId)).status).toBe('checkin_due');
  });

  it('still needs an arrival time when there is a destination', async () => {
    const { riya, circleId } = await people();
    const res = await request(app).post('/trips').set(auth(riya)).send({
      circleIds: [circleId], destination: { ...HOME, label: 'Library' },
    });
    expect(res.status).toBe(400);
  });
});

it('a long name drops the arrival time from the SMS, never the link', () => {
  const link = `https://safecircle-app.duckdns.org/t/${'x'.repeat(32)}`;
  const sms = (name: string) => renderSmsBody('trip_started', { name, time: '9:42 PM IST', link, arrival: '10:30 PM IST' });
  expect(sms('Riya')).toBe(`Cove: Riya started a trip. Expected by 10:30 PM IST. Follow live: ${link}`);
  expect(sms('Venkata Subramaniam Ramachandran')).not.toContain('Expected by');
  for (const name of ['Riya', 'Venkata Subramaniam Ramachandran']) {
    expect(sms(name).endsWith(link)).toBe(true);
    expect(sms(name).length).toBeLessThanOrEqual(160);
  }
});
