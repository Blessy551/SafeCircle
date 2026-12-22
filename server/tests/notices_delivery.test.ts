import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { dropOldNoticeIndexes, NotificationModel } from '../src/modules/family/family.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();
const app = createApp();
beforeAll(() => registerAgents());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function register(name: string, email: string): Promise<string> {
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  const token = res.body.accessToken as string;
  await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
  return token;
}

const notices = async (t: string) =>
  (await request(app).get('/notifications').set(auth(t))).body as { unread: number; notifications: Array<{ id: string; kind: string; text: string }> };

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 2000): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return true;
    await new Promise((r) => setTimeout(r, 30));
  }
  return false;
}

async function pair() {
  const riya = await register('Riya', 'riya-n@example.com');
  const mom = await register('Mom', 'mom-n@example.com');
  const circle = (await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' })).body.circle;
  await request(app).post('/circles/join').set(auth(mom)).send({ code: circle.code }).expect(200);
  return { riya, mom, circleId: circle.id as string };
}

describe('in-app notices reach people every time', () => {
  it('tells followers again when a second SOS follows a stopped one on the same trip', async () => {
    const { riya, mom, circleId } = await pair();
    const trip = await request(app).post('/trips').set(auth(riya)).send({
      circleIds: [circleId],
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    }).expect(201);
    const tripId = trip.body.trip._id as string;
    const sos = () => request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: newUuid() }).expect(201);
    const sosNotice = async () => (await notices(mom)).notifications.find((n) => n.kind === 'sos');

    await sos();
    expect(await waitFor(async () => Boolean(await sosNotice()))).toBe(true);
    const first = await sosNotice();
    await request(app).post('/notifications/read').set(auth(mom)).expect(204);
    await request(app).post(`/trips/${tripId}/sos/stop`).set(auth(riya)).send({ stopId: newUuid(), pin: '1357' }).expect(200);
    expect(await waitFor(async () => (await notices(mom)).notifications.some((n) => n.kind === 'sos_stopped'))).toBe(true);
    await request(app).post('/notifications/read').set(auth(mom)).expect(204);

    await sos();
    expect(await waitFor(async () => (await notices(mom)).unread === 1)).toBe(true);
    // The app shows a banner only for an id it has not seen.
    expect((await sosNotice())?.id).not.toBe(first?.id);
  });

  it('still delivers circle notices on a database that kept the first release\'s unique index', async () => {
    await NotificationModel.collection.createIndex({ userId: 1, kind: 1, tripId: 1 }, { unique: true, name: 'userId_1_kind_1_tripId_1' });
    expect(await dropOldNoticeIndexes()).toEqual(['userId_1_kind_1_tripId_1']);
    expect(await dropOldNoticeIndexes()).toEqual([]);
    const { riya, circleId } = await pair();
    expect(await waitFor(async () => (await notices(riya)).notifications.length === 1)).toBe(true);
    const bhai = await register('Bhai', 'bhai-n@example.com');
    const code = (await request(app).get('/circles').set(auth(riya))).body.circles.find((c: { id: string }) => c.id === circleId).code;
    await request(app).post('/circles/join').set(auth(bhai)).send({ code }).expect(200);
    expect(await waitFor(async () => (await notices(riya)).notifications.length === 2)).toBe(true);
  });
});
