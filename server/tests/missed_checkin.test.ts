import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 3000): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return true;
    await new Promise((r) => setTimeout(r, 30));
  }
  return false;
}

const register = async (name: string) =>
  (await registerUser(app, { name, email: `${name.toLowerCase()}@example.com`, phone: '+919876543210', password: 'password123' })).body.accessToken as string;

const kinds = async (t: string) =>
  ((await request(app).get('/notifications').set(auth(t))).body.notifications as Array<{ kind: string; text: string }>)
    .filter((n) => n.kind === 'missed_checkin' || n.kind === 'buddy_nudge' || n.kind === 'sos');

/** Riya's trip, followed by Mom and Bhai (accounts, Bhai is the buddy) and by Nani, saved by email only. */
async function startTrip() {
  const [riya, mom, bhai] = [await register('Riya'), await register('Mom'), await register('Bhai')];
  await request(app).put('/me').set(auth(riya)).send({ safePin: '1357' });
  const circleId = (await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' })).body.circle.id as string;
  const add = (name: string) =>
    request(app).post(`/circles/${circleId}/contacts`).set(auth(riya)).send({
      name, relationship: 'Family', email: `${name.toLowerCase()}@example.com`, phone: '+919811112222', role: 'watcher',
    });
  await add('Mom');
  const buddyUserId = (await add('Bhai')).body.contact._id as string;
  await add('Nani');
  const res = await request(app).post('/trips').set(auth(riya)).send({
    circleIds: [circleId], buddyUserId,
    destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
    expectedArrival: new Date(Date.now() + 10 * 60 * 1000).toISOString(),
  }).expect(201);
  return { riya, mom, bhai, tripId: res.body.trip._id as string };
}

describe('an unanswered check-in', () => {
  it('tells the buddy, then everyone, in the app; emails only people without an account, once; never an SOS', async () => {
    const { riya, mom, bhai, tripId } = await startTrip();
    // Make the next timer due now, instead of waiting for it.
    const step = async (type: string) => {
      await TimerModel.updateMany({ tripId, type, status: 'pending' }, { $set: { dueAt: new Date() } });
      await processDueTimers(new Date());
    };
    await step('eta_due');
    await step('checkin_reprompt');
    expect(await kinds(bhai)).toEqual([]);

    await step('checkin_buddy');
    expect(await waitFor(async () => (await kinds(bhai)).length === 1)).toBe(true);
    expect((await kinds(bhai))[0].kind).toBe('buddy_nudge');
    expect(await kinds(mom)).toEqual([]);

    await step('checkin_alert');
    expect((await TripModel.findById(tripId))?.status).toBe('alert');
    for (const t of [mom, bhai, riya]) {
      expect(await waitFor(async () => (await kinds(t)).some((n) => n.kind === 'missed_checkin'))).toBe(true);
    }
    expect(await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'missed_checkin' })) > 0)).toBe(true);

    // The stall check only looks at active trips, so it asks nothing and ends here.
    await step('stall_check');
    expect((await TripModel.findById(tripId))?.status).toBe('alert');
    // Nothing is left that would repeat or escalate.
    expect(await TimerModel.countDocuments({ tripId, type: { $nin: ['trip_expire', 'trip_stale'] }, status: 'pending' })).toBe(0);
    const sent = await AlertModel.find({ tripId, reason: { $ne: 'trip_started' } });
    expect(sent.map((a) => [a.reason, a.channel, a.to])).toEqual([['missed_checkin', 'email', 'nani@example.com']]);
    expect(sent[0].subject).toBe('Cove: Riya did not answer a check-in');
    expect(sent[0].body).toContain('This is not an SOS.');
    expect(await SosEventModel.countDocuments({ tripId })).toBe(0);
    expect((await kinds(mom)).some((n) => n.kind === 'sos')).toBe(false);

    // Arriving clears the notices and tells Nani, the only one who was emailed.
    await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya)).send({ pin: '1357' }).expect(200);
    expect(await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'all_clear' })) > 0)).toBe(true);
    expect((await AlertModel.find({ tripId, reason: 'all_clear' })).map((a) => a.to)).toEqual(['nani@example.com']);
    expect(await kinds(mom)).toEqual([]);
  });

  it('still lets the traveller send an SOS afterwards, to everyone by email and SMS', async () => {
    const { riya, tripId } = await startTrip();
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'alert' } });
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: 'after-missed' }).expect(201);
    expect(await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 6)).toBe(true);
  });
});
