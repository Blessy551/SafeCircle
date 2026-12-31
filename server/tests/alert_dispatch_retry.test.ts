import request from 'supertest';
import { afterEach, beforeAll, beforeEach, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { processDueTimers } from '../src/timers/worker.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();
const app = createApp();
beforeAll(() => registerAgents());
afterEach(() => vi.restoreAllMocks());

let token: string;
let tripId: string;
const post = (path: string, body: object) => request(app).post(path).set('Authorization', `Bearer ${token}`).send(body);
const sosAlerts = () => AlertModel.countDocuments({ tripId, reason: 'sos' });
const backups = (status: string) => TimerModel.countDocuments({ tripId, type: 'alert_dispatch', status });
const runBackups = async () => {
  await TimerModel.updateMany({ tripId, type: 'alert_dispatch' }, { $set: { dueAt: new Date() } });
  await processDueTimers();
};

beforeEach(async () => {
  const user = { phone: '+919876543210', password: 'password123' };
  token = (await registerUser(app, { ...user, name: 'Riya', email: 'riya@example.com' })).body.accessToken;
  await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357' });
  const { circle } = (await post('/circles', { name: 'Family' })).body;
  const mom = (await registerUser(app, { ...user, name: 'Mom', email: 'mom@example.com' })).body.accessToken;
  await request(app).post('/circles/join').set('Authorization', `Bearer ${mom}`).send({ code: circle.code }).expect(200);
  tripId = (
    await post('/trips', {
      circleIds: [circle.id],
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    })
  ).body.trip._id;
  await vi.waitFor(async () => expect(await AlertModel.countDocuments({ tripId })).toBe(2));
});

const pressSos = () => post(`/trips/${tripId}/sos`, { sosId: newUuid(), triggeredBy: 'button' }).expect(201);

it('queues the SOS messages later when saving them failed, once per person', async () => {
  const insert = vi.spyOn(AlertModel, 'insertMany').mockRejectedValue(new Error('database down'));
  await pressSos();
  await vi.waitFor(() => expect(insert).toHaveBeenCalled());
  expect(await sosAlerts()).toBe(0);

  insert.mockRestore();
  await runBackups();
  expect(await sosAlerts()).toBe(2);
  await processDueTimers();
  expect(await sosAlerts()).toBe(2);
});

it('drops the saved copy once the messages are queued', async () => {
  await pressSos();
  await vi.waitFor(async () => expect(await backups('cancelled')).toBe(1));
  expect(await sosAlerts()).toBe(2);
  expect(await backups('pending')).toBe(0);
});

it('does not send the SOS late when it was stopped meanwhile', async () => {
  const insert = vi.spyOn(AlertModel, 'insertMany').mockRejectedValue(new Error('database down'));
  await pressSos();
  await vi.waitFor(() => expect(insert).toHaveBeenCalled());
  insert.mockRestore();
  await post(`/trips/${tripId}/sos/stop`, { stopId: newUuid(), pin: '1357' }).expect(200);
  await runBackups();
  expect(await sosAlerts()).toBe(0);
});
