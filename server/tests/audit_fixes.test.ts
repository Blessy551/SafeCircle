import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { registerAgents } from '../src/agents/index.js';
import { processDueAlerts, setAlertProviders, createDefaultProviders } from '../src/alerts/alertWorker.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { ShareLinkModel } from '../src/modules/share/share.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const SAFE = '1357';
const DURESS = '2468';
const HERE = { lat: 12.96, lng: 77.59 };
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());

type Person = { token: string; id: string; refresh: string };
let riya: Person;
let mom: Person;
let family: { id: string; code: string };

async function register(name: string, email: string): Promise<Person> {
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  return { token: res.body.accessToken, id: res.body.user.id, refresh: res.body.refreshToken };
}

const as = (p: Person) => ({
  post: (path: string, body?: object) => request(app).post(path).set(auth(p.token)).send(body),
  get: (path: string) => request(app).get(path).set(auth(p.token)),
});
const post = (path: string, body?: object) => as(riya).post(path, body);
const status = async (tripId: string) => (await TripModel.findById(tripId))!.status;
const alerts = (tripId: string, reason: string) => AlertModel.find({ tripId, reason });

async function startTrip(extra: object = {}): Promise<{ id: string; links: Array<{ contactId: string; token: string }> }> {
  const res = await post('/trips', {
    circleIds: [family.id],
    destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    ...extra,
  });
  expect(res.status).toBe(201);
  return { id: res.body.trip._id, links: res.body.shareLinks };
}

async function pressSos(tripId: string) {
  await post(`/trips/${tripId}/sos`, { sosId: newUuid(), triggeredBy: 'button', location: HERE }).expect(201);
  await vi.waitFor(async () => expect((await alerts(tripId, 'sos')).length).toBeGreaterThan(0), 3000);
}
const stop = (tripId: string, pin: string) => post(`/trips/${tripId}/sos/stop`, { stopId: newUuid(), pin });

/** A second circle that the trip is not shared with. */
async function workFriend() {
  const friend = await register('Friend', 'friend@example.com');
  const work = (await post('/circles', { name: 'Work' })).body.circle;
  await as(friend).post('/circles/join', { code: work.code }).expect(200);
  return friend;
}

beforeEach(async () => {
  riya = await register('Riya', 'riya@example.com');
  mom = await register('Mom', 'mom@example.com');
  await request(app).put('/me').set(auth(riya.token)).send({ safePin: SAFE, duressPin: DURESS });
  family = (await post('/circles', { name: 'Family' })).body.circle;
  await as(mom).post('/circles/join', { code: family.code }).expect(200);
});

describe('duress PIN', () => {
  it('cannot be blocked by someone who takes its SOS id in advance', async () => {
    const { id } = await startTrip();
    for (const sosId of [`duress-end-${id}`, 'duress-stop-x', 'checkin-help-x']) {
      await as(mom).post('/me/sos', { sosId, triggeredBy: 'button' }).expect(400);
    }
    await post(`/trips/${id}/arrive`, { pin: DURESS }).expect(200);
    expect(await status(id)).toBe('sos');
  });

  it('keeps the share list to the circles the traveller picked', async () => {
    await workFriend();
    const { id } = await startTrip();
    await pressSos(id);
    const res = await stop(id, DURESS).expect(200);
    const links = (await as(riya).get(`/trips/${id}/share-links`)).body.shareLinks;
    expect(links.map((l: { contactName: string }) => l.contactName)).toEqual(['Mom']);
    expect(res.body.trip.circleIds).toEqual([family.id]);
    expect(res.body.trip.pickedCircleIds).toBeUndefined();
    // For everyone else the SOS is still on, with everyone on it.
    expect((await TripModel.findById(id))!.circleIds).toHaveLength(2);
  });
});

describe('after an SOS is stopped', () => {
  it('drops the circles the SOS added, after telling them', async () => {
    const friend = await workFriend();
    const { id } = await startTrip();
    await pressSos(id);
    const res = await stop(id, SAFE).expect(200);

    expect(res.body.trip.circleIds).toEqual([family.id]);
    expect((await ShareLinkModel.findOne({ tripId: id, recipientUserId: friend.id }))!.revokedAt).toBeTruthy();
    await vi.waitFor(async () => {
      expect((await alerts(id, 'sos_stopped')).map((a) => String(a.userId))).toContain(friend.id);
      expect(await NotificationModel.exists({ userId: friend.id, kind: 'sos_stopped' })).toBeTruthy();
    }, 3000);

    // A second SOS reaches them again, on the same link.
    await pressSos(id);
    expect((await ShareLinkModel.findOne({ tripId: id, recipientUserId: friend.id }))!.revokedAt).toBeNull();
  });

  it('checks the resumed trip for staleness again', async () => {
    const { id } = await startTrip();
    await pressSos(id);
    await TripModel.updateOne({ _id: id }, { $set: { lastActivityAt: new Date(Date.now() - 25 * 3600e3) } });
    await processDueTimers(new Date(Date.now() + 25 * 3600e3));
    await stop(id, SAFE).expect(200);
    expect(await TimerModel.countDocuments({ tripId: id, type: 'trip_stale', status: 'pending' })).toBe(1);
  });
});

describe('PIN lock', () => {
  it('checks at most five guesses sent at once', async () => {
    const pins = Array.from({ length: 60 }, (_, i) => String(3000 + i));
    pins[55] = SAFE;
    const res = await Promise.all(pins.map((pin) => post('/auth/verify-pin', { pin })));
    expect(res.filter((r) => r.body.ok === true)).toHaveLength(0);
    expect(res.filter((r) => r.body.attemptsLeft !== undefined).length).toBeLessThanOrEqual(4);
    expect((await UserModel.findById(riya.id))!.pinLockedUntil).toBeTruthy();
  });

  it('holds for a share link too', async () => {
    const { links } = await startTrip({ pin: '7777' });
    const pins = Array.from({ length: 30 }, (_, i) => String(3000 + i));
    pins[25] = '7777';
    const res = await Promise.all(pins.map((p) => request(app).get(`/share/${links[0].token}`).set('x-share-pin', p)));
    expect(res.filter((r) => r.status === 200)).toHaveLength(0);
    expect(res.filter((r) => r.status === 401).length).toBeLessThanOrEqual(4);
  });
});

describe('check-in answers', () => {
  it('"I need help" keeps where and when it was tapped', async () => {
    const { id } = await startTrip();
    const pressedAt = new Date(Date.now() - 60_000).toISOString();
    await post(`/trips/${id}/checkin`, { checkinId: newUuid(), answer: 'help', location: HERE, pressedAt }).expect(200);
    const event = (await SosEventModel.findOne({ tripId: id }))!;
    expect(event.location).toMatchObject(HERE);
    expect(event.ts.toISOString()).toBe(pressedAt);
  });

  it('ignores a "Not yet" given before the question now open', async () => {
    const { id } = await startTrip();
    await triggerCheckin(id, 'eta_passed');
    await post(`/trips/${id}/checkin`, { checkinId: newUuid(), answer: 'not_yet', queuedForMs: 3_600_000 }).expect(200);
    expect(await status(id)).toBe('checkin_due');
    await post(`/trips/${id}/checkin`, { checkinId: newUuid(), answer: 'not_yet', queuedForMs: 0 }).expect(200);
    expect(await status(id)).toBe('active');
  });
});

describe('the check-in countdown', () => {
  it('gets the time the server really waits', async () => {
    const { id } = await startTrip();
    await TripModel.updateOne({ _id: id }, { $set: { checkinWindowMs: 60_000 } });
    expect((await post(`/trips/${id}/heartbeat`)).body).toEqual({ status: 'active' });
    await triggerCheckin(id, 'eta_passed');
    const { body } = await post(`/trips/${id}/heartbeat`);
    expect(body.status).toBe('checkin_due');
    expect(body.checkinEndsInMs).toBeGreaterThan(50_000);
    expect(body.checkinEndsInMs).toBeLessThanOrEqual(60_000);
  });
});

describe('cutting followers off', () => {
  it('needs the PIN to revoke a link during a trip, and the duress PIN revokes nothing', async () => {
    const { id, links } = await startTrip();
    const path = `/trips/${id}/share-links/${links[0].contactId}`;
    const del = (body?: object) => request(app).delete(path).set(auth(riya.token)).send(body);
    await del().expect(403);
    await del({ pin: DURESS }).expect(204);
    expect((await ShareLinkModel.findOne({ tripId: id }))!.revokedAt).toBeNull();
    await del({ pin: SAFE }).expect(204);
    expect((await ShareLinkModel.findOne({ tripId: id }))!.revokedAt).toBeTruthy();
  });
});

describe('signing out', () => {
  const signOut = (pin?: string) =>
    post('/me/sign-out', { sosId: newUuid(), refreshToken: riya.refresh, location: HERE, ...(pin ? { pin } : {}) });
  const sessionWorks = async () =>
    (await request(app).post('/auth/refresh').send({ refreshToken: riya.refresh })).status === 200;

  it('ends the session on the server', async () => {
    await signOut().expect(204);
    expect(await sessionWorks()).toBe(false);
  });

  it('needs the PIN during a trip', async () => {
    const { id } = await startTrip();
    await signOut().expect(403);
    await signOut('0000').expect(403);
    await signOut(SAFE).expect(204);
    expect(await status(id)).toBe('active');
  });

  it('with the duress PIN signs out and alerts the circle silently', async () => {
    const { id } = await startTrip();
    await signOut(DURESS).expect(204);
    expect(await status(id)).toBe('sos');
    expect((await TripModel.findById(id))!.duress).toBeTruthy();
  });
});

describe('alerts that keep failing', () => {
  const down = { async send(): Promise<{ id: string }> { throw new Error('mail down'); } };

  async function failingAlert(reason: 'sos' | 'trip_started', tripId: string, attempts = 5) {
    return AlertModel.create({
      tripId, reason, userId: mom.id, channel: 'email', to: 'mom@example.com', subject: 's', body: 'b',
      status: 'retry', attempts, nextAttemptAt: new Date(0), idempotencyKey: newUuid(),
    });
  }

  it('keeps trying an SOS while it is on, and drops it once it is over', async () => {
    const { id } = await startTrip();
    await pressSos(id);
    setAlertProviders({ email: down, sms: down });
    const alert = await failingAlert('sos', id);
    await processDueAlerts(new Date());
    expect((await AlertModel.findById(alert._id))!.status).toBe('retry');

    await TripModel.updateOne({ _id: id }, { $set: { status: 'arrived' } });
    await processDueAlerts(new Date(Date.now() + 10 * 60 * 1000));
    expect((await AlertModel.findById(alert._id))!.status).toBe('skipped');
    setAlertProviders(createDefaultProviders());
  });

  it('does not send an SOS on its second try when the SOS was stopped meanwhile', async () => {
    const { id } = await startTrip();
    const alert = await failingAlert('sos', id, 1);
    await processDueAlerts(new Date());
    expect((await AlertModel.findById(alert._id))!.status).toBe('skipped');
  });

  it('does not hand a message to a second poll while a slow server is still taking it', async () => {
    const { id } = await startTrip();
    await pressSos(id);
    let sends = 0;
    let finish = () => {};
    const slow = { send: () => { sends++; return new Promise<{ id: string }>((r) => { finish = () => r({ id: 'x' }); }); } };
    await AlertModel.deleteMany({});
    setAlertProviders({ email: slow, sms: slow });
    await failingAlert('sos', id);
    const first = processDueAlerts(new Date());
    await vi.waitFor(() => expect(sends).toBe(1));
    await processDueAlerts(new Date(Date.now() + 100_000));
    expect(sends).toBe(1);
    finish();
    await first;
    setAlertProviders(createDefaultProviders());
  });
});
