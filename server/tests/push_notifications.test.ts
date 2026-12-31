import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import type { PushMessage, PushOutcome, PushProvider } from '../src/alerts/push.provider.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { DeviceTokenModel } from '../src/modules/devices/devices.model.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { notifyFollowers, notifyMissedOwnCheckin, notifySosStillOpen } from '../src/modules/family/family.service.js';
import { setPushProvider } from '../src/modules/family/noticePush.service.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb } from './setup.js';

const OWN_TRIP_TEXT = 'Open Cove to check your trip.';

class FakePush implements PushProvider {
  readonly enabled = true;
  sent: PushMessage[] = [];
  tries = 0;
  /** What the next tries answer; "sent" once it runs out. */
  answer: (m: PushMessage, attempt: number) => PushOutcome | Promise<PushOutcome> = () => 'sent';

  async send(messages: PushMessage[]): Promise<PushOutcome[]> {
    const attempt = this.tries++;
    const outcomes = await Promise.all(messages.map((m) => this.answer(m, attempt)));
    this.sent.push(...messages.filter((_, i) => outcomes[i] === 'sent'));
    return outcomes;
  }

  to = (p: Person) => this.sent.filter((m) => m.token === p.phone);
}

setupTestDb();
const app = createApp();
let push: FakePush;
beforeAll(() => registerAgents());
beforeEach(() => {
  push = new FakePush();
  setPushProvider(push, [5, 5, 5]);
});

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
type Person = { token: string; id: string; email: string; phone: string };

/** Only Riya, the traveller, needs PINs; hashing them is slow. */
async function person(name: string): Promise<Person> {
  const email = `${name.toLowerCase()}-${newUuid().slice(0, 8)}@example.com`;
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  const p = { token: res.body.accessToken as string, id: res.body.user.id as string, email, phone: `phone-of-${name}` };
  if (name === 'Riya') await request(app).put('/me').set(auth(p.token)).send({ safePin: '1357', duressPin: '2468' });
  await request(app).post('/me/devices').set(auth(p.token)).send({ token: p.phone }).expect(204);
  return p;
}

async function until(fn: () => boolean | Promise<boolean>, ms = 4000): Promise<void> {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (await fn()) return;
    await new Promise((r) => setTimeout(r, 20));
  }
  throw new Error('Timed out waiting');
}
/** Long enough for anything that should not have been sent to show up. */
const settle = () => new Promise((r) => setTimeout(r, 250));

/** Riya shares a circle with Mom and Bhai and has a trip running. Earlier pushes are forgotten. */
async function world() {
  const [riya, mom, bhai] = [await person('Riya'), await person('Mom'), await person('Bhai')];
  const circle = (await request(app).post('/circles').set(auth(riya.token)).send({ name: 'Family' })).body.circle;
  for (const p of [mom, bhai]) await request(app).post('/circles/join').set(auth(p.token)).send({ code: circle.code }).expect(200);
  await until(() => push.to(riya).length === 2 && push.to(mom).length === 1);
  const joined = [...push.sent];
  push.sent = [];
  const trip = await request(app).post('/trips').set(auth(riya.token)).send({
    circleIds: [circle.id],
    destination: { lat: 12.97, lng: 77.59, label: 'Library' },
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  }).expect(201);
  await until(() => push.sent.length === 2);
  const started = [...push.sent];
  push.sent = [];
  push.tries = 0;
  return { riya, mom, bhai, circleId: circle.id as string, tripId: trip.body.trip._id as string, joined, started };
}

const pressSos = (p: Person, tripId: string, sosId = newUuid()) =>
  request(app).post(`/trips/${tripId}/sos`).set(auth(p.token)).send({ sosId });

describe('who gets a push', () => {
  it('an invite, a join and a trip start reach the others, never the person who caused them', async () => {
    const { riya, mom, bhai, circleId, joined, started } = await world();
    expect(joined.map((m) => [m.token, m.body]).sort()).toEqual([
      [mom.phone, 'Bhai joined "Family".'],
      [riya.phone, 'Bhai joined "Family".'],
      [riya.phone, 'Mom joined "Family".'],
    ]);
    expect(started.map((m) => m.token).sort()).toEqual([bhai.phone, mom.phone]);
    expect(started[0]).toMatchObject({
      title: 'Cove', body: 'Riya started a trip to Library.', priority: 'normal', channelId: 'safecircle_updates', ttlMs: 86_400_000,
    });

    const dad = await person('Dad');
    await request(app).post(`/circles/${circleId}/invites`).set(auth(riya.token)).send({ userId: dad.id });
    await until(() => push.sent.length === 1);
    await settle();
    expect(push.sent).toHaveLength(1);
    expect(push.to(dad)[0].body).toContain('Riya invited you to "Family".');
    expect(push.to(dad)[0].data).toMatchObject({ kind: 'circle_invite', fromUserId: riya.id, tripId: '' });
  });

  it('an SOS goes to the followers as an emergency alert, and not to the traveller', async () => {
    const { riya, mom, bhai, tripId } = await world();
    await pressSos(riya, tripId).expect(201);
    await until(() => push.sent.length === 2);
    await settle();
    expect(push.sent.map((m) => m.token).sort()).toEqual([bhai.phone, mom.phone]);
    const notice = await NotificationModel.findOne({ userId: mom.id, kind: 'sos' });
    expect(push.to(mom)[0]).toEqual({
      token: mom.phone,
      title: 'Cove',
      body: 'Riya pressed SOS. Call them now.',
      data: { kind: 'sos', fromUserId: riya.id, tripId, noticeId: String(notice!._id) },
      channelId: 'safecircle_alerts',
      priority: 'high',
      tag: `notice-${notice!._id}`,
      ttlMs: 3_600_000,
    });
  });

  it('a replayed SOS does not push again; a second real SOS does, in place of the first', async () => {
    const { riya, mom, tripId } = await world();
    const sosId = newUuid();
    await pressSos(riya, tripId, sosId).expect(201);
    await until(() => push.to(mom).length === 1);
    await pressSos(riya, tripId, sosId);
    await settle();
    expect(push.to(mom)).toHaveLength(1);

    await request(app).post(`/trips/${tripId}/sos/stop`).set(auth(riya.token)).send({ stopId: newUuid(), pin: '1357' }).expect(200);
    await until(() => push.to(mom).some((m) => m.data.kind === 'sos_stopped'));
    await pressSos(riya, tripId).expect(201);
    await until(() => push.to(mom).filter((m) => m.data.kind === 'sos').length === 2);
    const tags = push.to(mom).filter((m) => m.data.kind === 'sos').map((m) => m.tag);
    expect(new Set(tags).size).toBe(1);
  });

  it('a notice that was already there is not pushed again', async () => {
    const { mom, tripId } = await world();
    await notifyFollowers(tripId, 'trip_started');
    await settle();
    expect(push.sent).toEqual([]);
    expect(await NotificationModel.countDocuments({ userId: mom.id, kind: 'trip_started' })).toBe(1);
  });
});

describe("the traveller's own phone", () => {
  /** Every notice a traveller can get about their own trip, with the followers' version if any. */
  async function ownNotices() {
    const w = await world();
    const { riya, mom, bhai, tripId } = w;
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'alert' } });
    await Promise.all([notifyMissedOwnCheckin(tripId), notifyFollowers(tripId, 'missed_checkin')]);
    await until(() => push.sent.length === 3);
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'sos' } });
    await notifySosStillOpen(tripId);
    for (const [i, action] of (['on_my_way', 'checking', 'reached'] as const).entries()) {
      await request(app).post(`/family/people/${riya.id}/respond`).set(auth(mom.token)).send({ action }).expect(201);
      await until(() => push.to(riya).length === 3 + i && push.to(bhai).length === 2 + i);
    }
    return w;
  }

  it('never shows the notice text or the real kind, and keeps one notification per trip', async () => {
    const { riya, tripId } = await ownNotices();
    const own = push.to(riya);
    expect(own).toHaveLength(5);
    const saved = await NotificationModel.find({ userId: riya.id, tripId });
    expect(saved.map((n) => n.kind).sort()).toEqual(['contact_checking', 'contact_reached', 'missed_checkin', 'on_the_way', 'sos_still_open']);
    for (const m of own) {
      expect(m).toMatchObject({
        title: 'Cove', body: OWN_TRIP_TEXT, priority: 'high', channelId: 'safecircle_updates', tag: `own-trip-${tripId}`, ttlMs: 86_400_000,
      });
      expect(m.data).toMatchObject({ kind: 'own_trip', fromUserId: riya.id, tripId });
      const whole = JSON.stringify(m);
      for (const n of saved) {
        expect(whole).not.toContain(n.kind);
        expect(whole).not.toContain(n.text);
      }
    }
    // In the app the full text is still there.
    expect(saved.find((n) => n.kind === 'on_the_way')?.text).toBe('Mom is on the way.');
  });

  it('asks a due check-in out loud, and again on the second prompt', async () => {
    const { riya, mom, tripId } = await world();
    await triggerCheckin(tripId, 'eta_passed');
    await until(() => push.to(riya).length === 1);
    expect(push.to(riya)[0]).toMatchObject({
      body: 'Did you reach safely? Open Cove to answer.', priority: 'high', channelId: 'safecircle_alerts', ttlMs: 300_000,
    });
    await TimerModel.updateOne({ tripId, type: 'checkin_reprompt' }, { $set: { dueAt: new Date() } });
    await processDueTimers();
    await until(() => push.to(riya).length === 2);
    expect(push.to(mom)).toHaveLength(0);

    // Answered or escalated: the question is no longer asked.
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'active' } });
    const list = await request(app).get('/notifications').set(auth(riya.token));
    expect(list.body.notifications.map((n: { kind: string }) => n.kind)).not.toContain('checkin_due');
  });

  it('asks "Are you safe?" after a stall, also on a trip with a destination, and on the second prompt', async () => {
    const { riya, mom, tripId } = await world();
    await triggerCheckin(tripId, 'long_stop');
    await until(() => push.to(riya).length === 1);
    await TimerModel.updateOne({ tripId, type: 'checkin_reprompt' }, { $set: { dueAt: new Date() } });
    await processDueTimers();
    await until(() => push.to(riya).length === 2);
    for (const m of push.to(riya)) {
      expect(m).toMatchObject({
        body: 'Are you safe? Open Cove to answer.', priority: 'high', channelId: 'safecircle_alerts', ttlMs: 300_000,
      });
    }
    expect(push.to(mom)).toHaveLength(0);
  });

  it('followers get the full text for the same events', async () => {
    const { bhai, mom } = await ownNotices();
    expect(push.to(bhai).map((m) => [m.data.kind, m.body])).toEqual([
      ['missed_checkin', 'Riya did not answer a check-in on the way to Library.'],
      ['on_the_way', 'Mom is on the way to Riya.'],
      ['contact_checking', 'Mom is checking on Riya.'],
      ['contact_reached', 'Mom has reached Riya.'],
    ]);
    expect(push.to(bhai).every((m) => m.priority === 'high')).toBe(true);
    expect(push.to(mom).map((m) => m.data.kind)).toEqual(['missed_checkin']);
  });

  it('under duress gets nothing, while followers get the silent text', async () => {
    const { riya, mom, bhai, tripId } = await world();
    await pressSos(riya, tripId).expect(201);
    await until(() => push.sent.length === 2);
    push.sent = [];
    await request(app).post(`/trips/${tripId}/sos/stop`).set(auth(riya.token)).send({ stopId: newUuid(), pin: '2468' }).expect(200);
    await until(() => push.sent.length === 2);
    await request(app).post(`/family/people/${riya.id}/respond`).set(auth(mom.token)).send({ action: 'on_my_way' }).expect(201);
    await notifyMissedOwnCheckin(tripId);
    await notifySosStillOpen(tripId);
    await until(() => push.to(bhai).length === 2);
    await settle();
    expect(push.to(riya)).toEqual([]);
    expect(push.to(mom)[0].body).toBe('Silent SOS: Riya may be in danger. Do not call or text them.');
    expect(push.to(bhai).map((m) => m.body)).toEqual([
      'Silent SOS: Riya may be in danger. Do not call or text them.',
      'Mom is on the way to Riya.',
    ]);
  });

  it('gets nothing when duress is set after the notice was saved and before it is sent', async () => {
    const { riya, tripId } = await world();
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'sos' } });
    const find = DeviceTokenModel.find.bind(DeviceTokenModel);
    const spy = vi.spyOn(DeviceTokenModel, 'find').mockImplementationOnce(((filter: object) =>
      TripModel.updateOne({ _id: tripId }, { $set: { duress: { at: new Date(), shownStatus: 'active' } } }).then(() => find(filter))) as never);
    await notifySosStillOpen(tripId);
    await settle();
    expect(spy).toHaveBeenCalled();
    spy.mockRestore();
    expect(await NotificationModel.countDocuments({ userId: riya.id, kind: 'sos_still_open' })).toBe(1);
    expect(push.tries).toBe(0);
  });

  it('gets nothing on a retry once duress is set', async () => {
    const { tripId } = await world();
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'sos' } });
    push.answer = async () => {
      await TripModel.updateOne({ _id: tripId }, { $set: { duress: { at: new Date(), shownStatus: 'active' } } });
      return 'retry';
    };
    await notifySosStillOpen(tripId);
    await until(() => push.tries === 1);
    await settle();
    expect(push.tries).toBe(1);
    expect(push.sent).toEqual([]);
  });
});

describe('when sending goes wrong', () => {
  it('a provider that throws does not fail the SOS, and the emails are still queued', async () => {
    const { riya, mom, bhai, tripId } = await world();
    push.send = async () => {
      push.tries++;
      throw new Error('FCM is down');
    };
    await pressSos(riya, tripId).expect(201);
    await until(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos', channel: 'email' })) === 2);
    expect(await AlertModel.distinct('to', { tripId, reason: 'sos', channel: 'email' })).toEqual([bhai.email, mom.email].sort());
    await until(() => push.tries === 4);
    await settle();
    expect(push.tries).toBe(4); // The first try and 3 retries.
    expect(await NotificationModel.countDocuments({ tripId, kind: 'sos' })).toBe(2);
  });

  it('a retry goes only to the phones that did not get it', async () => {
    const { riya, mom, bhai, tripId } = await world();
    push.answer = (m, attempt) => (m.token === bhai.phone && attempt === 0 ? 'retry' : 'sent');
    await pressSos(riya, tripId).expect(201);
    await until(() => push.to(bhai).length === 1);
    await settle();
    expect(push.to(mom)).toHaveLength(1);
    expect(push.to(bhai)).toHaveLength(1);
  });

  it('an SOS that was stopped meanwhile is not announced by a late retry', async () => {
    const { riya, tripId } = await world();
    push.answer = async (m) => {
      if (m.data.kind !== 'sos') return 'sent';
      await TripModel.updateOne({ _id: tripId }, { $set: { status: 'active' } });
      return 'retry';
    };
    await pressSos(riya, tripId).expect(201);
    await until(() => push.tries >= 1);
    await settle();
    expect(push.sent.filter((m) => m.data.kind === 'sos')).toEqual([]);
    expect(push.tries).toBe(1);
  });

  it('an all-clear is not sent by a late retry once there is a new SOS', async () => {
    const { riya, mom, bhai, tripId } = await world();
    await pressSos(riya, tripId).expect(201);
    await until(() => push.sent.length === 2);
    push.sent = [];
    let allClearTries = 0;
    push.answer = async (m) => {
      if (m.data.kind !== 'sos_stopped') return 'sent';
      if (allClearTries++ === 0) await pressSos(riya, tripId).expect(201);
      return 'retry';
    };
    await request(app).post(`/trips/${tripId}/sos/stop`).set(auth(riya.token)).send({ stopId: newUuid(), pin: '1357' }).expect(200);
    await until(() => push.sent.length === 2);
    await settle();
    expect(allClearTries).toBe(2); // the first try, to Mom and to Bhai
    expect(push.sent.map((m) => [m.token, m.data.kind]).sort()).toEqual([[bhai.phone, 'sos'], [mom.phone, 'sos']]);

    const listed = await request(app).get('/notifications').set(auth(mom.token)).expect(200);
    expect(listed.body.notifications.map((n: { kind: string }) => n.kind)).toContain('sos_stopped');
  });

  it('a phone FCM no longer knows is forgotten', async () => {
    const { riya, mom, bhai, tripId } = await world();
    push.answer = (m) => (m.token === mom.phone ? 'dead_token' : 'sent');
    await pressSos(riya, tripId).expect(201);
    await until(async () => (await DeviceTokenModel.countDocuments({ token: mom.phone })) === 0);
    expect(await DeviceTokenModel.countDocuments({ token: bhai.phone })).toBe(1);
  });
});

describe('/me/devices', () => {
  it('needs a session and a token', async () => {
    await request(app).post('/me/devices').send({ token: 'x' }).expect(401);
    await request(app).delete('/me/devices').send({ token: 'x' }).expect(401);
    const riya = await person('Riya');
    await request(app).post('/me/devices').set(auth(riya.token)).send({}).expect(400);
    await request(app).post('/me/devices').set(auth(riya.token)).send({ token: 'x'.repeat(5000) }).expect(400);
    await request(app).delete('/me/devices').set(auth(riya.token)).send({ token: 7 }).expect(400);
  });

  it('a phone belongs to whoever signed in last, and only they can remove it', async () => {
    const [riya, mom] = [await person('Riya'), await person('Mom')];
    await request(app).post('/me/devices').set(auth(mom.token)).send({ token: riya.phone }).expect(204);
    const moved = await DeviceTokenModel.find({ token: riya.phone });
    expect(moved.map((d) => String(d.userId))).toEqual([mom.id]);

    await request(app).delete('/me/devices').set(auth(riya.token)).send({ token: riya.phone }).expect(204);
    expect(await DeviceTokenModel.countDocuments({ token: riya.phone })).toBe(1);
    await request(app).delete('/me/devices').set(auth(mom.token)).send({ token: riya.phone }).expect(204);
    expect(await DeviceTokenModel.countDocuments({ token: riya.phone })).toBe(0);
  });

  it('deleting the account removes its phones; the duress PIN removes nothing', async () => {
    const [riya, mom] = [await person('Riya'), await person('Mom')];
    const del = (pin: string) => request(app).delete('/me').set(auth(riya.token)).send({ password: 'password123', pin }).expect(204);
    await del('2468');
    expect(await DeviceTokenModel.countDocuments({ userId: riya.id })).toBe(1);
    await del('1357');
    expect(await DeviceTokenModel.countDocuments({ userId: riya.id })).toBe(0);
    expect(await DeviceTokenModel.countDocuments({ userId: mom.id })).toBe(1);
  });
});
