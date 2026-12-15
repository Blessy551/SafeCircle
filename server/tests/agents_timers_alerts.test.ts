import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { answerCheckin } from '../src/modules/checkins/checkins.service.js';
import request from 'supertest';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { eventBus } from '../src/agents/eventBus.js';
import { registerAgents, resetAgentRegistration } from '../src/agents/index.js';
import { evaluateLocations, resetRiskAgentState } from '../src/agents/riskAgent.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { processDueAlerts, setAlertProviders } from '../src/alerts/alertWorker.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { CheckinModel } from '../src/modules/checkins/checkins.model.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers, recoverStaleTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 2000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return;
    await new Promise((r) => setTimeout(r, 20));
  }
}

async function setupTripFixture(withBuddy = true) {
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
    .send({ name: 'Circle' });
  const circleId = circleRes.body.circle.id as string;

  // The buddy must be an account in the trip's circle; the fixture adds an account as a member.
  const buddyEmail = `buddy-${newUuid()}@example.com`;
  await registerUser(app, { name: 'Buddy', email: buddyEmail, phone: '+919800000011', password: 'password123' });
  const c1 = await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set('Authorization', `Bearer ${token}`)
    .send({
      name: 'Buddy',
      relationship: 'Friend',
      email: buddyEmail,
      phone: '+919800000011',
      role: 'responder',
    });

  await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set('Authorization', `Bearer ${token}`)
    .send({
      name: 'Watcher',
      relationship: 'Mom',
      email: 'mom@example.com',
      phone: '+919800000012',
      role: 'watcher',
    });

  const startRes = await request(app)
    .post('/trips')
    .set('Authorization', `Bearer ${token}`)
    .send({
      circleIds: [circleId],
      buddyUserId: withBuddy ? c1.body.contact._id : undefined,
      origin: { lat: 12.95, lng: 77.58 },
      destination: { lat: 12.97, lng: 77.60, label: 'Campus' },
      expectedArrival: new Date(Date.now() + 10 * 60 * 1000).toISOString(),
    });

  return {
    token,
    refreshToken: reg.body.refreshToken as string,
    tripId: startRes.body.trip._id as string,
  };
}

describe('Agents, Timers, and Alerts', () => {
  beforeEach(() => {
    eventBus.removeAllListeners();
    resetAgentRegistration();
    resetRiskAgentState();
    registerAgents();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('deduplicates SOS by sosId, supports quiet type, and sends all-clear email on arrive', async () => {
    const { token, tripId } = await setupTripFixture();
    const sosId = newUuid();

    const first = await request(app)
      .post(`/trips/${tripId}/sos`)
      .set('Authorization', `Bearer ${token}`)
      .send({ sosId, triggeredBy: 'quiet', location: { lat: 12.96, lng: 77.59 } });
    expect(first.status).toBe(201);
    expect(first.body.deduplicated).toBe(false);
    expect(first.body.trip.status).toBe('sos');

    const second = await request(app)
      .post(`/trips/${tripId}/sos`)
      .set('Authorization', `Bearer ${token}`)
      .send({ sosId, triggeredBy: 'quiet', location: { lat: 12.96, lng: 77.59 } });
    expect(second.status).toBe(200);
    expect(second.body.deduplicated).toBe(true);

    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 4);

    const sosEvents = await SosEventModel.find({ tripId });
    expect(sosEvents).toHaveLength(1);

    // 2 contacts * (email + sms) = 4 alerts
    const alerts = await AlertModel.find({ tripId, reason: 'sos' });
    expect(alerts).toHaveLength(4);
    expect(alerts.some((a) => a.body.includes('pressed SOS'))).toBe(true);

    // Arrive after SOS -> sends all-clear emails only (no SMS)
    const arriveRes = await request(app)
      .post(`/trips/${tripId}/arrive`)
      .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });
    expect(arriveRes.status).toBe(200);

    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'all_clear' })) === 2);
    const allClearAlerts = await AlertModel.find({ tripId, reason: 'all_clear' });
    expect(allClearAlerts).toHaveLength(2);
    expect(allClearAlerts.every((a) => a.channel === 'email')).toBe(true);
  });

  it('climbs the escalation ladder with fake timers including buddy nudge and not_yet cap', async () => {
    const { token: initialToken, refreshToken: initialRefresh, tripId } = await setupTripFixture(true);
    let token = initialToken;
    let refreshToken = initialRefresh;

    vi.useFakeTimers({ toFake: ['Date'] });
    const base = new Date();
    vi.setSystemTime(base);

    // Advance past ETA (10 min + 1s)
    const etaTime = new Date(base.getTime() + 10 * 60 * 1000 + 1000);
    vi.setSystemTime(etaTime);
    await processDueTimers(etaTime);

    let trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('checkin_due');

    // Extend twice with not_yet
    for (let i = 0; i < 2; i++) {
      const refRes = await request(app).post('/auth/refresh').send({ refreshToken });
      token = refRes.body.accessToken;
      refreshToken = refRes.body.refreshToken;

      const checkin = await CheckinModel.findOne({ tripId, result: 'pending' });
      expect(checkin).toBeTruthy();
      const extRes = await request(app)
        .post(`/trips/${tripId}/checkin`)
        .set('Authorization', `Bearer ${token}`)
        .send({ checkinId: checkin!.checkinId, answer: 'not_yet' });
      expect(extRes.status).toBe(200);
      expect(extRes.body.trip.status).toBe('active');

      // Advance past new ETA
      const nextEta = new Date(extRes.body.trip.expectedArrival);
      vi.setSystemTime(new Date(nextEta.getTime() + 1000));
      await processDueTimers(new Date(nextEta.getTime() + 1000));
    }

    // 3rd not_yet is rejected (cap of 2)
    const refRes3 = await request(app).post('/auth/refresh').send({ refreshToken });
    token = refRes3.body.accessToken;
    const thirdCheckin = await CheckinModel.findOne({ tripId, result: 'pending' });
    const capRes = await request(app)
      .post(`/trips/${tripId}/checkin`)
      .set('Authorization', `Bearer ${token}`)
      .send({ checkinId: thirdCheckin!.checkinId, answer: 'not_yet' });
    expect(capRes.status).toBe(409);
    expect(capRes.body.error.code).toBe('MAX_EXTENSIONS_REACHED');

    // Climb ladder: reprompt (+2m) -> buddy nudge (+2m) -> circle alert (+2m)
    const t1 = new Date(Date.now() + 2 * 60 * 1000 + 1000);
    vi.setSystemTime(t1);
    await processDueTimers(t1);

    const t2 = new Date(Date.now() + 2 * 60 * 1000 + 1000);
    vi.setSystemTime(t2);
    await processDueTimers(t2);
    vi.useRealTimers();
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'buddy_nudge' })) === 2);

    const buddyAlerts = await AlertModel.find({ tripId, reason: 'buddy_nudge' });
    expect(buddyAlerts).toHaveLength(2); // 1 email + 1 sms to buddy

    vi.useFakeTimers({ toFake: ['Date'] });
    const t3 = new Date(t2.getTime() + 2 * 60 * 1000 + 1000);
    vi.setSystemTime(t3);
    await processDueTimers(t3);
    vi.useRealTimers();
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'missed_checkin' })) === 4);

    trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('alert');
    const missedAlerts = await AlertModel.find({ tripId, reason: 'missed_checkin' });
    expect(missedAlerts).toHaveLength(4);
  });

  it('ignores a previous prompt timer and an offline extension retry during a new prompt', async () => {
    const { tripId } = await setupTripFixture(false);
    await triggerCheckin(tripId, 'long_stop');
    const first = await TripModel.findById(tripId).orFail();
    const answer = { checkinId: newUuid(), answer: 'not_yet' as const };
    await answerCheckin(String(first.userId), tripId, answer);
    await triggerCheckin(tripId, 'long_stop');
    await answerCheckin(String(first.userId), tripId, answer);
    await TimerModel.create({
      type: 'checkin_alert', tripId, dueAt: new Date(0), status: 'pending',
      payload: { checkinId: first.activeCheckinId },
    });
    await processDueTimers(new Date());
    expect(await TripModel.findById(tripId)).toMatchObject({ status: 'checkin_due', extensions: 1 });
    expect(await CheckinModel.findOne({ checkinId: first.activeCheckinId })).toMatchObject({ result: 'extended' });
  });

  it('ignores a claimed ETA timer superseded by an extension', async () => {
    const { tripId } = await setupTripFixture(false);
    await TimerModel.create({
      type: 'eta_due', tripId, dueAt: new Date(0), status: 'pending', payload: { eta: 123 },
    });
    await processDueTimers(new Date());
    expect((await TripModel.findById(tripId))?.status).toBe('active');
  });

  it('only forwards newly inserted GPS fixes from mixed retry batches', async () => {
    const { tripId, token } = await setupTripFixture(false);
    const received = vi.fn();
    eventBus.on('location.received', received);
    const point = { lat: 12.95, lng: 77.58, accuracy: 8, ts: new Date().toISOString(), pointId: newUuid() };
    const next = { ...point, pointId: newUuid() };
    for (const points of [[point], [point, next]]) {
      const res = await request(app).post('/trips/' + tripId + '/locations')
        .set('Authorization', 'Bearer ' + token).send({ points });
      expect(res.body.inserted).toBe(1);
    }
    expect(received.mock.calls[1][0].points.map((p: { pointId: string }) => p.pointId)).toEqual([next.pointId]);
  });

  it('recovers stale claimed timers after simulated restart', async () => {
    const { tripId } = await setupTripFixture(false);
    const staleTime = new Date(Date.now() - 120_000);
    await TimerModel.create({
      type: 'eta_due',
      tripId,
      dueAt: staleTime,
      status: 'claimed',
      claimedAt: staleTime,
      payload: {},
    });

    const recovered = await recoverStaleTimers(new Date());
    expect(recovered).toBe(1);

    await processDueTimers(new Date());
    const trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('checkin_due');
  });

  it('detects deviation only after 2 consecutive accurate points and detects long stop', async () => {
    const { tripId } = await setupTripFixture(false);
    const t0 = new Date('2026-12-04T10:00:00.000Z');

    // Inaccurate point (>100m) far away is ignored
    await evaluateLocations({
      tripId,
      points: [{ pointId: 'bad1', lat: 13.1, lng: 77.9, accuracy: 250, ts: t0 }],
    });
    let trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('active');

    // 1st accurate point > 500m off corridor -> not enough yet
    await evaluateLocations({
      tripId,
      points: [{ pointId: 'dev1', lat: 12.99, lng: 77.55, accuracy: 15, ts: new Date(t0.getTime() + 10_000) }],
    });
    trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('active');

    // 2nd consecutive accurate point > 500m off corridor -> triggers checkin_due
    await evaluateLocations({
      tripId,
      points: [{ pointId: 'dev2', lat: 12.992, lng: 77.55, accuracy: 15, ts: new Date(t0.getTime() + 20_000) }],
    });
    await waitFor(async () => (await TripModel.findById(tripId))?.status === 'checkin_due');
    trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('checkin_due');

    // Long stop test on a fresh trip
    const { tripId: trip2Id } = await setupTripFixture(false);
    const stopStart = new Date('2026-12-04T11:00:00.000Z');
    const stopEnd = new Date(stopStart.getTime() + 6 * 60 * 1000);
    await LocationModel.create([
      { tripId: trip2Id, pointId: 's1', lat: 12.955, lng: 77.585, accuracy: 10, ts: stopStart },
      { tripId: trip2Id, pointId: 's2', lat: 12.95505, lng: 77.58505, accuracy: 10, ts: stopEnd },
    ]);
    await evaluateLocations({
      tripId: trip2Id,
      points: [{ pointId: 's2', lat: 12.95505, lng: 77.58505, accuracy: 10, ts: stopEnd }],
    });
    await waitFor(async () => (await TripModel.findById(trip2Id))?.status === 'checkin_due');
    const trip2 = await TripModel.findById(trip2Id);
    expect(trip2?.status).toBe('checkin_due');
  });

  it('retries failed alerts with backoff up to 5 attempts then marks failed', async () => {
    const { tripId } = await setupTripFixture(false);
    // Starting a trip queues "trip started" messages in the background; this test is about other alerts.
    for (let i = 0; i < 50 && (await AlertModel.countDocuments({ tripId, reason: 'trip_started' })) === 0; i++) {
      await new Promise((r) => setTimeout(r, 20));
    }
    await AlertModel.deleteMany({ reason: 'trip_started' });
    let sendCalls = 0;
    setAlertProviders({
      email: {
        async send() {
          sendCalls++;
          throw new Error('SES down');
        },
      },
      sms: {
        async send() {
          return { id: 'ok' };
        },
      },
    });

    const alert = await AlertModel.create({
      tripId,
      reason: 'sos',
      contactId: tripId,
      channel: 'email',
      to: 'test@example.com',
      subject: 'Test',
      body: 'Body',
      status: 'pending',
      attempts: 0,
      nextAttemptAt: new Date(0),
      idempotencyKey: `test-retry-${newUuid()}`,
    });

    let now = new Date();
    for (let i = 0; i < 5; i++) {
      await processDueAlerts(now);
      const refreshed = await AlertModel.findById(alert._id);
      if (i < 4) {
        expect(refreshed?.status).toBe('retry');
        now = new Date(refreshed!.nextAttemptAt.getTime() + 100);
      } else {
        expect(refreshed?.status).toBe('failed');
      }
    }
    expect(sendCalls).toBe(5);
  });
});
