import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { LADDER_CONFIG } from '../src/agents/checkinAgent.js';
import { eventBus } from '../src/agents/eventBus.js';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { scheduleTimer } from '../src/timers/timerService.js';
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

/** A trip with two contacts, already in the alert state. */
async function alertTrip(): Promise<string> {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: 'riya@example.com',
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  // Starting a trip needs a safe PIN.
  await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357' });
  const circle = await request(app).post('/circles').set(auth(token)).send({ name: 'Family' });
  const circleId = circle.body.circle.id as string;
  for (const [name, email, role] of [
    ['Mom', 'mom@example.com', 'watcher'],
    ['Bhai', 'bhai@example.com', 'responder'],
  ]) {
    await request(app).post(`/circles/${circleId}/contacts`).set(auth(token)).send({
      name,
      relationship: 'Family',
      email,
      phone: '+919811112222',
      role,
    });
  }
  const res = await request(app)
    .post('/trips')
    .set(auth(token))
    .send({
      circleIds: [circleId],
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
  const tripId = res.body.trip._id as string;
  await TripModel.updateOne({ _id: tripId }, { $set: { status: 'alert' } });
  return tripId;
}

const finalCount = (tripId: string) => AlertModel.countDocuments({ tripId, reason: 'still_unconfirmed' });

describe('missed check-in ladder end', () => {
  it('sends one final "still unconfirmed" alert to every contact after the last repeat, then stops', async () => {
    const tripId = await alertTrip();
    const start = Date.now();
    await scheduleTimer('alert_repeat', tripId, new Date(start), { repeatCount: LADDER_CONFIG.maxAlertRepeats });

    // Last ordinary repeat: no final alert yet.
    await processDueTimers(new Date(start + 1000));
    expect(
      await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'missed_checkin' })) > 0),
    ).toBe(true);
    expect(await finalCount(tripId)).toBe(0);

    // One repeat interval later: the final alert, email and SMS to both contacts.
    await processDueTimers(new Date(start + LADDER_CONFIG.alertRepeatMs + 2000));
    expect(await waitFor(async () => (await finalCount(tripId)) === 4)).toBe(true);
    const finals = await AlertModel.find({ tripId, reason: 'still_unconfirmed', channel: 'email' });
    expect(finals.map((a) => a.subject)).toEqual([
      'SafeCircle Final Alert: Riya is still unconfirmed',
      'SafeCircle Final Alert: Riya is still unconfirmed',
    ]);

    // The ladder has stopped: nothing left to run.
    expect(await TimerModel.countDocuments({ tripId, type: 'alert_repeat', status: 'pending' })).toBe(0);
    await processDueTimers(new Date(start + 10 * LADDER_CONFIG.alertRepeatMs));

    // A repeated request with the same windowKey adds nothing.
    eventBus.emit('alert.requested', { tripId, reason: 'still_unconfirmed', windowKey: 'final' });
    await new Promise((r) => setTimeout(r, 200));
    expect(await finalCount(tripId)).toBe(4);
  });

  it('does not send the final alert once the trip has left the alert state', async () => {
    const tripId = await alertTrip();
    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'arrived' } });
    await scheduleTimer('alert_repeat', tripId, new Date(), { repeatCount: LADDER_CONFIG.maxAlertRepeats + 1 });
    await processDueTimers(new Date(Date.now() + 1000));
    await new Promise((r) => setTimeout(r, 200));
    expect(await finalCount(tripId)).toBe(0);
  });
});
