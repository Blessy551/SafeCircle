import mongoose from 'mongoose';
import request from 'supertest';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { triggerCheckin } from '../src/agents/checkinAgent.js';
import { eventBus } from '../src/agents/eventBus.js';
import { registerAgents, resetAgentRegistration } from '../src/agents/index.js';
import { resetRiskAgentState } from '../src/agents/riskAgent.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());

async function startTrip(): Promise<{ tripId: string; shareTokens: string[] }> {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: `riya-${newUuid()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357' });
  const circle = await request(app).post('/circles').set('Authorization', `Bearer ${token}`).send({ name: 'Circle' });
  const circleId = circle.body.circle.id as string;
  await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set('Authorization', `Bearer ${token}`)
    .send({ name: 'Mom', relationship: 'Mother', email: 'mom@example.com', phone: '+919800000012', role: 'watcher' });
  const res = await request(app)
    .post('/trips')
    .set('Authorization', `Bearer ${token}`)
    .send({
      circleIds: [circleId],
      origin: { lat: 12.95, lng: 77.58 },
      destination: { lat: 12.97, lng: 77.6, label: 'Campus' },
      expectedArrival: new Date(Date.now() + 10 * 60 * 1000).toISOString(),
    });
  expect(res.status).toBe(201);
  return {
    tripId: res.body.trip._id as string,
    shareTokens: (res.body.shareLinks as Array<{ token: string }>).map((l) => l.token),
  };
}

/** Runs [type]'s timer, then runs it again as a retry after a crash would. */
async function runTwice(tripId: string, type: 'checkin_reprompt' | 'checkin_buddy'): Promise<void> {
  const timer = await TimerModel.findOne({ tripId, type });
  expect(timer).not.toBeNull();
  for (let i = 0; i < 2; i++) {
    await TimerModel.updateOne({ _id: timer!._id }, { $set: { status: 'pending', dueAt: new Date(Date.now() - 1000) } });
    await processDueTimers(new Date());
  }
}

describe('Remaining audit fixes', () => {
  beforeEach(() => {
    eventBus.removeAllListeners();
    resetAgentRegistration();
    resetRiskAgentState();
    registerAgents();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('C4: /health answers 503 when the Mongo ping fails, instead of hanging', async () => {
    const ok = await request(app).get('/health');
    expect(ok.status).toBe(200);
    expect(ok.body.mongo).toBe('ok');

    vi.spyOn(mongoose.connection.db!, 'command').mockRejectedValueOnce(new Error('mongo down'));
    const down = await request(app).get('/health');
    expect(down.status).toBe(503);
    expect(down.body.mongo).toBe('error');
  });

  it('C5: a re-run reprompt timer schedules the next step only once', async () => {
    const { tripId } = await startTrip();
    await triggerCheckin(tripId, 'eta_passed');

    await runTwice(tripId, 'checkin_reprompt');
    expect(await TimerModel.countDocuments({ tripId, type: 'checkin_alert' })).toBe(1);
  });

  it('C5: a re-run buddy timer schedules the alert only once', async () => {
    const { tripId } = await startTrip();
    await triggerCheckin(tripId, 'eta_passed');
    // Pretend the ladder already reached the buddy step for this check-in.
    const reprompt = await TimerModel.findOne({ tripId, type: 'checkin_reprompt' });
    await TripModel.updateOne({ _id: tripId }, { $set: { buddyUserId: new mongoose.Types.ObjectId() } });
    await TimerModel.create({
      type: 'checkin_buddy',
      tripId,
      dueAt: new Date(Date.now() - 1000),
      status: 'pending',
      payload: { checkinId: reprompt?.payload?.checkinId },
    });

    await runTwice(tripId, 'checkin_buddy');
    expect(await TimerModel.countDocuments({ tripId, type: 'checkin_alert' })).toBe(1);
  });

  it('B6: the share view names its viewer, and that id marks their own response', async () => {
    const { shareTokens } = await startTrip();
    const token = shareTokens[0];
    const view = await request(app).get(`/share/${token}`);
    expect(view.status).toBe(200);
    expect(typeof view.body.viewerId).toBe('string');

    await request(app).post(`/share/${token}/respond`).send({ action: 'checking' }).expect(201);
    const after = await request(app).get(`/share/${token}`);
    const mine = (after.body.acks as Array<{ contactId: string; kind: string }>).find((a) => a.contactId === view.body.viewerId);
    expect(mine?.kind).toBe('checking');
  });
});
