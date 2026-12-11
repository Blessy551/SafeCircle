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

describe('circle members follow a trip that names no circle', () => {
  it('starts a trip with no circle when the user shares a circle with someone', async () => {
    const parent = await userWithPin('Akhila');
    const student = await userWithPin('Riya');
    const circle = await request(app).post('/circles').set(auth(parent)).send({ name: 'Fam' });
    await request(app).post('/circles/join').set(auth(student)).send({ code: circle.body.circle.code });

    const res = await request(app).post('/trips').set(auth(student)).send(tripBody);
    expect(res.status).toBe(201);
    expect(res.body.trip.circleId).toBeNull();
    expect(res.body.shareLinks).toEqual([]);

    const status = await request(app).get('/family/status').set(auth(parent));
    const riya = status.body.people.find((p: { name: string }) => p.name === 'Riya');
    expect(riya?.trip).toBeTruthy();
  });

  it('refuses a trip when nobody would follow it', async () => {
    const lonely = await userWithPin('Sam');
    const res = await request(app).post('/trips').set(auth(lonely)).send(tripBody);
    expect(res.status).toBe(400);
    expect(res.body.error.code).toBe('NO_CONTACTS');
  });

  it('sends SOS with no trip running to the people she shares a circle with', async () => {
    const parent = await userWithPin('Akhila');
    const student = await userWithPin('Riya');
    const circle = await request(app).post('/circles').set(auth(parent)).send({ name: 'Fam' });
    await request(app).post('/circles/join').set(auth(student)).send({ code: circle.body.circle.code });

    const res = await request(app)
      .post('/me/sos')
      .set(auth(student))
      .send({ sosId: newUuid(), triggeredBy: 'button', location: { lat: 12.96, lng: 77.59 } });
    expect(res.status).toBe(201);
    expect(res.body.trip.status).toBe('sos');
    // The emergency trip uses the circle she shares, so Akhila gets her own live link.
    expect(res.body.trip.circleId).toBe(circle.body.circle.id);

    const tripId = res.body.trip._id as string;
    const familyAlerts = { tripId, reason: 'sos' };
    const deadline = Date.now() + 5000;
    while (Date.now() < deadline && (await AlertModel.countDocuments(familyAlerts)) < 2) {
      await new Promise((r) => setTimeout(r, 50));
    }
    const alerts = await AlertModel.find(familyAlerts);
    expect(alerts.map((a) => a.channel).sort()).toEqual(['email', 'sms']);
  });
});
