import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { stopAllDemoMovers } from '../src/modules/demo/demo.mover.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

// The dispatcher agent turns an SOS into alerts; without it no alert is ever written.
beforeAll(() => registerAgents());
afterAll(() => stopAllDemoMovers());

async function userWithPin(name: string): Promise<string> {
  const reg = await registerUser(app, {
    name,
    email: `${name.toLowerCase()}-${newUuid()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
  return token;
}

const tripBody = {
  destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
  expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
};

async function sharedCircle(owner: string, joiner: string) {
  const circle = (await request(app).post('/circles').set(auth(owner)).send({ name: 'Fam' })).body.circle;
  await request(app).post('/circles/join').set(auth(joiner)).send({ code: circle.code });
  return circle.id as string;
}

describe('a trip needs a circle with someone else in it', () => {
  it('starts a trip shared with a circle, and the circle follows it', async () => {
    const parent = await userWithPin('Akhila');
    const student = await userWithPin('Riya');
    const circleId = await sharedCircle(parent, student);

    const res = await request(app).post('/trips').set(auth(student)).send({ ...tripBody, circleIds: [circleId] });
    expect(res.status).toBe(201);
    expect(res.body.trip.circleIds).toEqual([circleId]);
    // Akhila has an account, and still gets a personal link for the email button.
    expect(res.body.shareLinks).toHaveLength(1);

    const status = await request(app).get('/family/status').set(auth(parent));
    const riya = status.body.people.find((p: { name: string }) => p.name === 'Riya');
    expect(riya?.trip).toBeTruthy();
  });

  it('refuses a trip with no circle, or with a circle that has only the traveller', async () => {
    const lonely = await userWithPin('Sam');
    const none = await request(app).post('/trips').set(auth(lonely)).send(tripBody);
    expect(none.status).toBe(400);
    expect(none.body.error).toMatchObject({ code: 'NO_FOLLOWERS', message: 'Pick a circle with at least one other person in it.' });

    const own = (await request(app).post('/circles').set(auth(lonely)).send({ name: 'Just me' })).body.circle.id;
    const empty = await request(app).post('/trips').set(auth(lonely)).send({ ...tripBody, circleIds: [own] });
    expect(empty.body.error.code).toBe('NO_FOLLOWERS');
  });

  it('refuses a circle the traveller is not in', async () => {
    const parent = await userWithPin('Akhila');
    const other = await userWithPin('Other');
    const student = await userWithPin('Riya');
    const theirs = await sharedCircle(parent, other);
    const res = await request(app).post('/trips').set(auth(student)).send({ ...tripBody, circleIds: [theirs] });
    expect(res.status).toBe(404);
    expect(res.body.error.code).toBe('CIRCLE_NOT_FOUND');
  });

  it('tells an older app that sends one circleId to refresh, instead of dropping its buddy', async () => {
    const parent = await userWithPin('Akhila');
    const student = await userWithPin('Riya');
    const circleId = await sharedCircle(parent, student);
    const res = await request(app).post('/trips').set(auth(student)).send({ ...tripBody, circleId });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('UPDATE_REQUIRED');
  });

  it('takes a buddy only from the chosen circles', async () => {
    const parent = await userWithPin('Akhila');
    const student = await userWithPin('Riya');
    const outsider = await userWithPin('Outsider');
    const circleId = await sharedCircle(parent, student);
    const parentId = (await request(app).get('/me').set(auth(parent))).body.user.id;
    const studentId = (await request(app).get('/me').set(auth(student))).body.user.id;
    const outsiderId = (await request(app).get('/me').set(auth(outsider))).body.user.id;

    for (const bad of [outsiderId, studentId]) {
      const res = await request(app).post('/trips').set(auth(student)).send({ ...tripBody, circleIds: [circleId], buddyUserId: bad });
      expect(res.body.error.code).toBe('INVALID_BUDDY');
    }
    const ok = await request(app).post('/trips').set(auth(student)).send({ ...tripBody, circleIds: [circleId], buddyUserId: parentId });
    expect(ok.status).toBe(201);
    expect(ok.body.trip.buddyUserId).toBe(parentId);
  });

  it('sends SOS with no trip running to every circle she is in', async () => {
    const parent = await userWithPin('Akhila');
    const student = await userWithPin('Riya');
    const circleId = await sharedCircle(parent, student);

    const res = await request(app)
      .post('/me/sos')
      .set(auth(student))
      .send({ sosId: newUuid(), triggeredBy: 'button', location: { lat: 12.96, lng: 77.59 } });
    expect(res.status).toBe(201);
    expect(res.body.trip.status).toBe('sos');
    expect(res.body.trip.circleIds).toEqual([circleId]);

    const tripId = res.body.trip._id as string;
    const alerts = { tripId, reason: 'sos' };
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline && (await AlertModel.countDocuments(alerts)) < 2) {
      await new Promise((r) => setTimeout(r, 50));
    }
    expect((await AlertModel.find(alerts)).map((a) => a.channel).sort()).toEqual(['email', 'sms']);
  });

  it('keeps the NO_CONTACTS answer for an SOS that would reach nobody', async () => {
    const lonely = await userWithPin('Sam');
    await request(app).post('/circles').set(auth(lonely)).send({ name: 'Just me' });
    const res = await request(app).post('/me/sos').set(auth(lonely)).send({ sosId: newUuid(), triggeredBy: 'button' });
    expect(res.status).toBe(400);
    expect(res.body.error.code).toBe('NO_CONTACTS');
    expect(res.body.error.message).toContain('call 112 now');
  });
});
