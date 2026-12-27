import mongoose from 'mongoose';
import request from 'supertest';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { eventBus } from '../src/agents/eventBus.js';
import { registerAgents, resetAgentRegistration } from '../src/agents/index.js';
import { resetRiskAgentState } from '../src/agents/riskAgent.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { processDueAlerts, setAlertProviders } from '../src/alerts/alertWorker.js';
import { createApp } from '../src/app.js';
import { newUuid, sha256 } from '../src/lib/ids.js';
import { decryptToken, encryptToken } from '../src/lib/tokenCrypto.js';
import { CheckinModel } from '../src/modules/checkins/checkins.model.js';
import { ShareLinkModel } from '../src/modules/share/share.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers, registerTimerHandler } from '../src/timers/worker.js';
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

interface ShareLinkInfo {
  contactId: string;
  contactName: string;
  role: string;
  token: string;
}

async function startTripFixture(opts: { pin?: string } = {}) {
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

  for (const [name, role, n] of [
    ['Buddy', 'responder', 11],
    ['Watcher', 'watcher', 12],
  ] as const) {
    await request(app)
      .post(`/circles/${circleId}/contacts`)
      .set('Authorization', `Bearer ${token}`)
      .send({
        name,
        relationship: 'Friend',
        email: `${name.toLowerCase()}@example.com`,
        phone: `+9198000000${n}`,
        role,
      });
  }

  const startRes = await request(app)
    .post('/trips')
    .set('Authorization', `Bearer ${token}`)
    .send({
      circleIds: [circleId],
      origin: { lat: 12.95, lng: 77.58 },
      destination: { lat: 12.97, lng: 77.6, label: 'Campus' },
      expectedArrival: new Date(Date.now() + 10 * 60 * 1000).toISOString(),
      ...(opts.pin ? { pin: opts.pin } : {}),
    });

  return {
    token,
    tripId: startRes.body.trip._id as string,
    shareLinks: startRes.body.shareLinks as ShareLinkInfo[],
  };
}

describe('Event bus safety', () => {
  it('never lets a failing handler escape, and still runs the other handlers', async () => {
    eventBus.removeAllListeners();
    const unhandled = vi.fn();
    process.on('unhandledRejection', unhandled);

    const ran = vi.fn();
    eventBus.on('trip.ended', async () => {
      throw new Error('async boom');
    });
    eventBus.on('trip.ended', () => {
      throw new Error('sync boom');
    });
    eventBus.on('trip.ended', ran);

    expect(() => eventBus.emit('trip.ended', { tripId: 't1', reason: 'arrived' })).not.toThrow();
    await new Promise((r) => setTimeout(r, 50));

    expect(ran).toHaveBeenCalledOnce();
    expect(unhandled).not.toHaveBeenCalled();
    process.off('unhandledRejection', unhandled);
    eventBus.removeAllListeners();
  });

  it('off() removes only the given handler', () => {
    eventBus.removeAllListeners();
    const a = vi.fn();
    const b = vi.fn();
    eventBus.on('trip.ended', a);
    eventBus.on('trip.ended', b);
    eventBus.off('trip.ended', a);
    eventBus.emit('trip.ended', { tripId: 't1', reason: 'x' });
    expect(a).not.toHaveBeenCalled();
    expect(b).toHaveBeenCalledOnce();
    eventBus.removeAllListeners();
  });
});

describe('Share token encryption', () => {
  it('round-trips and rejects tampered or malformed payloads', () => {
    const enc = encryptToken('abc123');
    expect(enc).not.toContain('abc123');
    expect(decryptToken(enc)).toBe('abc123');

    // Flip a real byte of the ciphertext: authentication must fail.
    const [iv, tag, data] = enc.split('.');
    const flipped = Buffer.from(data, 'base64url');
    flipped[0] ^= 0xff;
    expect(decryptToken([iv, tag, flipped.toString('base64url')].join('.'))).toBeNull();

    expect(decryptToken('not-a-token')).toBeNull();
  });
});

describe('Reliability fixes', () => {
  beforeEach(() => {
    eventBus.removeAllListeners();
    resetAgentRegistration();
    resetRiskAgentState();
    registerAgents();
  });

  it('retries a failing timer handler with backoff, then marks it failed instead of leaving it stuck', async () => {
    let calls = 0;
    registerTimerHandler('alert_repeat', async () => {
      calls++;
      throw new Error('transient');
    });
    const t0 = new Date();
    await TimerModel.create({
      type: 'alert_repeat',
      tripId: new mongoose.Types.ObjectId(),
      dueAt: new Date(t0.getTime() - 1000),
      status: 'pending',
    });

    await processDueTimers(t0);
    let timer = await TimerModel.findOne({ type: 'alert_repeat' });
    expect(timer?.status).toBe('pending'); // rescheduled, not stuck in "claimed"
    expect(timer?.attempts).toBe(1);

    await processDueTimers(new Date(t0.getTime() + 1000)); // backoff not elapsed yet
    expect(calls).toBe(1);

    let now = t0.getTime();
    for (let i = 0; i < 6; i++) {
      now += 2 * 60 * 1000;
      await processDueTimers(new Date(now));
    }
    timer = await TimerModel.findOne({ type: 'alert_repeat' });
    expect(timer?.status).toBe('failed');
    expect(timer?.attempts).toBe(5);
    expect(calls).toBe(5);
  });

  it('survives an ETA timer and a risk event racing to start a check-in', async () => {
    const { tripId } = await startTripFixture();

    await Promise.all([
      triggerCheckin(tripId, 'eta_passed'),
      triggerCheckin(tripId, 'deviation'),
      triggerCheckin(tripId, 'long_stop'),
    ]);

    const trip = await TripModel.findById(tripId);
    expect(trip?.status).toBe('checkin_due');
    expect(await CheckinModel.countDocuments({ tripId, result: 'pending' })).toBe(1);
    expect(
      await TimerModel.countDocuments({ tripId, type: 'checkin_reprompt', status: 'pending' }),
    ).toBe(1);
  });

  it('still alerts the circle when the first SOS request died after recording the event', async () => {
    const { token, tripId } = await startTripFixture();
    const sosId = newUuid();

    // Simulate a crash right after the SOS was recorded: event exists, trip untouched, no alerts.
    await SosEventModel.create({ sosId, tripId, triggeredBy: 'button', location: null });
    expect((await TripModel.findById(tripId))?.status).toBe('active');
    expect(await AlertModel.countDocuments({ tripId })).toBe(0);

    // The client retries with the same sosId.
    const retry = await request(app)
      .post(`/trips/${tripId}/sos`)
      .set('Authorization', `Bearer ${token}`)
      .send({ sosId, triggeredBy: 'button' });
    expect(retry.status).toBe(200);
    expect(retry.body.deduplicated).toBe(true);
    expect(retry.body.trip.status).toBe('sos');

    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 4);
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos' })).toBe(4);

    // Further retries stay idempotent.
    await request(app)
      .post(`/trips/${tripId}/sos`)
      .set('Authorization', `Bearer ${token}`)
      .send({ sosId, triggeredBy: 'button' });
    await new Promise((r) => setTimeout(r, 100));
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos' })).toBe(4);
    expect(await SosEventModel.countDocuments({ tripId })).toBe(1);
  });

  it('rejects reusing another trip\'s sosId', async () => {
    const a = await startTripFixture();
    const b = await startTripFixture();
    const sosId = newUuid();
    await request(app)
      .post(`/trips/${a.tripId}/sos`)
      .set('Authorization', `Bearer ${a.token}`)
      .send({ sosId });
    const res = await request(app)
      .post(`/trips/${b.tripId}/sos`)
      .set('Authorization', `Bearer ${b.token}`)
      .send({ sosId });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('SOS_ID_IN_USE');
  });

  it('keeps escalation running if a help request cannot be recorded', async () => {
    const a = await startTripFixture();
    const b = await startTripFixture();
    await triggerCheckin(b.tripId, 'eta_passed');
    const checkin = await CheckinModel.findOne({ tripId: b.tripId }).orFail();
    const { checkinId } = checkin;
    // Clients cannot send this id, so it is planted: the point is what happens when recording fails.
    await SosEventModel.create({ sosId: `checkin-help-${checkinId}`, tripId: a.tripId, triggeredBy: 'button' });
    await request(app).post(`/trips/${b.tripId}/checkin`).set('Authorization', `Bearer ${b.token}`)
      .send({ checkinId, answer: 'help' }).expect(409);
    expect((await CheckinModel.findById(checkin._id).orFail()).result).toBe('pending');
    expect(await TimerModel.countDocuments({ tripId: b.tripId, type: 'checkin_reprompt', status: 'pending' })).toBe(1);
  });

  it('does not create a second SOS when "I need help" is retried', async () => {
    const { token, tripId } = await startTripFixture();
    await triggerCheckin(tripId, 'eta_passed');
    const checkin = await CheckinModel.findOne({ tripId });
    const checkinId = checkin!.checkinId;

    const first = await request(app)
      .post(`/trips/${tripId}/checkin`)
      .set('Authorization', `Bearer ${token}`)
      .send({ checkinId, answer: 'help' });
    expect(first.status).toBeLessThan(300);

    const retry = await request(app)
      .post(`/trips/${tripId}/checkin`)
      .set('Authorization', `Bearer ${token}`)
      .send({ checkinId, answer: 'help' });
    expect(retry.status).toBe(200);

    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 4);
    await new Promise((r) => setTimeout(r, 100));
    expect(await SosEventModel.countDocuments({ tripId })).toBe(1);
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos' })).toBe(4);
  });

  it('treats a retried "I am safe" as success instead of a 409', async () => {
    const { token, tripId } = await startTripFixture();
    await triggerCheckin(tripId, 'eta_passed');
    const checkinId = (await CheckinModel.findOne({ tripId }))!.checkinId;

    const first = await request(app)
      .post(`/trips/${tripId}/checkin`)
      .set('Authorization', `Bearer ${token}`)
      .send({ checkinId, answer: 'safe', pin: '1357' });
    expect(first.status).toBe(200);

    const retry = await request(app)
      .post(`/trips/${tripId}/checkin`)
      .set('Authorization', `Bearer ${token}`)
      .send({ checkinId, answer: 'safe', pin: '1357' });
    expect(retry.status).toBe(200);
    expect((await TripModel.findById(tripId))?.status).toBe('arrived');
  });

  it('puts each contact\'s own working link in their alerts (token comes from the database, not memory)', async () => {
    const { token, tripId, shareLinks } = await startTripFixture();
    await request(app)
      .post(`/trips/${tripId}/sos`)
      .set('Authorization', `Bearer ${token}`)
      .send({ sosId: newUuid() });
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 4);

    for (const link of shareLinks) {
      const alerts = await AlertModel.find({ tripId, reason: 'sos', contactId: link.contactId });
      expect(alerts).toHaveLength(2);
      expect(alerts.every((a) => a.body.includes(`/t/${link.token}`))).toBe(true);
      // and the link in the alert actually resolves
      const stored = await ShareLinkModel.findOne({ tokenHash: sha256(link.token) });
      expect(stored).toBeTruthy();
      expect(stored?.tokenEnc).toBeTruthy();
    }
    // No other contact's token leaks into someone else's alert.
    const other = shareLinks[1];
    const firstAlerts = await AlertModel.find({
      tripId,
      reason: 'sos',
      contactId: shareLinks[0].contactId,
    });
    expect(firstAlerts.some((a) => a.body.includes(other.token))).toBe(false);
  });

  it('locks a PIN-protected link even when wrong guesses arrive in parallel', async () => {
    const { shareLinks } = await startTripFixture({ pin: '1234' });
    const link = shareLinks[0];

    await Promise.all(
      Array.from({ length: 10 }, () =>
        request(app).get(`/share/${link.token}`).set('x-share-pin', '0000'),
      ),
    );

    const stored = await ShareLinkModel.findOne({ tokenHash: sha256(link.token) });
    expect(stored?.failedPinAttempts).toBeGreaterThanOrEqual(5);
    expect(stored?.lockedUntil).toBeTruthy();

    const correct = await request(app).get(`/share/${link.token}`).set('x-share-pin', '1234');
    expect(correct.status).toBe(429);
  });

  it('starts counting PIN attempts from zero again after a lock expires', async () => {
    const { shareLinks } = await startTripFixture({ pin: '1234' });
    const link = shareLinks[0];
    await ShareLinkModel.updateOne(
      { tokenHash: sha256(link.token) },
      { $set: { failedPinAttempts: 5, lockedUntil: new Date(Date.now() - 1000) } },
    );

    const wrong = await request(app).get(`/share/${link.token}`).set('x-share-pin', '0000');
    expect(wrong.status).toBe(401); // not instantly re-locked
    const ok = await request(app).get(`/share/${link.token}`).set('x-share-pin', '1234');
    expect(ok.status).toBe(200);
  });

  it('rejects trips whose expected arrival is in the past or more than 24 hours away', async () => {
    const { token } = await startTripFixture();
    const circleId = (await request(app).get('/circles').set('Authorization', `Bearer ${token}`))
      .body.circles[0]._id as string;

    for (const offsetMs of [-5 * 60 * 1000, 25 * 60 * 60 * 1000]) {
      const res = await request(app)
        .post('/trips')
        .set('Authorization', `Bearer ${token}`)
        .send({
          circleIds: [circleId],
          destination: { lat: 12.97, lng: 77.6, label: 'Campus' },
          expectedArrival: new Date(Date.now() + offsetMs).toISOString(),
        });
      expect(res.status).toBe(400);
      expect(res.body.error.code).toBe('VALIDATION_ERROR');
    }
  });

  it('skips a stale "missed check-in" alert once the trip is resolved, but still sends SOS alerts', async () => {
    const { tripId, shareLinks } = await startTripFixture();
    const contactId = shareLinks[0].contactId;
    // Starting a trip queues "trip started" messages in the background; this test is about other alerts.
    // Wait for all four (two contacts, email and SMS): one written after the delete would be sent below.
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'trip_started' })) === 4);
    expect(await AlertModel.countDocuments({ tripId, reason: 'trip_started' })).toBe(4);
    await AlertModel.deleteMany({ reason: 'trip_started' });
    const sent: string[] = [];
    const provider = {
      send: async (a: { body: string }) => {
        sent.push(a.body);
        return { id: 'x' };
      },
    };
    setAlertProviders({ email: provider, sms: provider });

    await AlertModel.create([
      {
        tripId,
        reason: 'missed_checkin',
        contactId,
        channel: 'sms',
        to: '+919800000011',
        body: 'stale missed check-in',
        idempotencyKey: `${tripId}:missed:${contactId}:x`,
      },
      {
        tripId,
        reason: 'sos',
        contactId,
        channel: 'sms',
        to: '+919800000011',
        body: 'real sos',
        idempotencyKey: `${tripId}:sos:${contactId}:x`,
      },
    ]);
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'arrived' } });

    await processDueAlerts(new Date(Date.now() + 1000));

    expect(sent).toEqual(['real sos']);
    const stale = await AlertModel.findOne({ tripId, reason: 'missed_checkin' });
    expect(stale?.status).toBe('skipped');
  });
});

describe('CORS', () => {
  it('allows the circle view and local dev ports, and blocks unknown sites', async () => {
    const allowedOrigins = ['http://localhost:5173', 'http://localhost:5174', 'http://127.0.0.1:61234'];
    for (const origin of allowedOrigins) {
      const res = await request(app).get('/health').set('Origin', origin);
      expect(res.headers['access-control-allow-origin']).toBe(origin);
    }
    const blocked = await request(app).get('/health').set('Origin', 'https://evil.example.com');
    expect(blocked.headers['access-control-allow-origin']).toBeUndefined();
  });
});

describe('Nearby places failure handling', () => {
  it('does not cache a failed lookup, retries another server, and widens an empty search', async () => {
    const { findNearbyPlaces } = await import('../src/modules/places/places.service.js');
    const { PlacesCacheModel } = await import('../src/modules/places/places.model.js');
    await PlacesCacheModel.deleteMany({});

    const hospital = { id: 7, type: 'node', lat: 17.386, lon: 78.487, tags: { name: 'City Hospital' } };
    // Round 1: every server fails (rate limited, or 200 with a failure remark).
    // Round 2: only the first server works; 2 km is empty, 5 km finds one.
    let round = 1;
    const fetchMock = vi.fn(async (url: string, init: { body: string }) => {
      const body = decodeURIComponent(init.body);
      if (round === 1) {
        return url.includes('overpass-api.de')
          ? { ok: false, status: 429, json: async () => ({}) }
          : { ok: true, json: async () => ({ elements: [], remark: 'runtime error: Query timed out' }) };
      }
      if (!url.includes('overpass-api.de')) return { ok: false, status: 503, json: async () => ({}) };
      return { ok: true, json: async () => ({ elements: body.includes('around:5000') ? [hospital] : [] }) };
    });
    vi.stubGlobal('fetch', fetchMock);

    // All servers fail -> error, and nothing is cached
    await expect(
      findNearbyPlaces({ lat: 17.385, lng: 78.4867, type: 'hospital', radius: 2000 }),
    ).rejects.toMatchObject({ statusCode: 502, code: 'PLACES_UNAVAILABLE' });
    expect(await PlacesCacheModel.countDocuments()).toBe(0);

    round = 2;
    // Now it works, widening the radius once, and the result is cached
    const ok = await findNearbyPlaces({ lat: 17.385, lng: 78.4867, type: 'hospital', radius: 2000 });
    expect(ok.places).toHaveLength(1);
    expect(ok.places[0].name).toBe('City Hospital');
    expect(await PlacesCacheModel.countDocuments()).toBe(1);

    // An old empty cache entry is ignored, not served
    await PlacesCacheModel.deleteMany({});
    await PlacesCacheModel.create({ geohashKey: 'tep1v8', type: 'police', results: [], fetchedAt: new Date() });
    vi.unstubAllGlobals();
    const f2 = vi.fn().mockResolvedValue({ ok: true, json: async () => ({ elements: [{ id: 1, type: 'node', lat: 17.385, lon: 78.4867, tags: { name: 'PS' } }] }) });
    vi.stubGlobal('fetch', f2);
    const r = await findNearbyPlaces({ lat: 17.385, lng: 78.4867, type: 'police', radius: 2000 });
    expect(r.places).toHaveLength(1);
    expect(f2).toHaveBeenCalled();
    vi.unstubAllGlobals();
  });
});
