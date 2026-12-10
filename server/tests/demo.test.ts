import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createDefaultProviders, processDueAlerts, setAlertProviders } from '../src/alerts/alertWorker.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { stopAllDemoMovers } from '../src/modules/demo/demo.mover.js';
import { setupTestDb } from './setup.js';

// Demo mode is off by default, so this file turns it on before the app is imported.
vi.hoisted(() => {
  process.env.DEMO_ENABLED = 'true';
});

setupTestDb();

const app = createApp();
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());
afterAll(() => stopAllDemoMovers());

async function studentToken(): Promise<string> {
  const res = await request(app).post('/demo/login').send({ persona: 'student' });
  expect(res.status).toBe(200);
  expect(res.body.opens).toBe('app');
  return res.body.accessToken as string;
}

describe('demo personas and scenarios', () => {
  it('lists personas without any admin or hostel role', async () => {
    const res = await request(app).get('/demo/personas');
    const ids = res.body.personas.map((p: { id: string }) => p.id);
    expect(ids).toEqual(['student', 'parent', 'brother', 'friend']);
  });

  it('gives the friend a watcher link to the open demo trip', async () => {
    const res = await request(app).post('/demo/login').send({ persona: 'friend' });
    expect(res.status).toBe(200);
    expect(res.body.opens).toBe('link');
    expect(res.body.url).toMatch(/\/t\//);
    const again = await request(app).post('/demo/login').send({ persona: 'friend' });
    expect(again.body.tripId).toBe(res.body.tripId);
  });

  it.each([
    ['normal_trip', 'active'],
    ['checkin_due', 'checkin_due'],
    ['missed_checkin', 'alert'],
    ['off_route', 'checkin_due'],
    ['sos', 'sos'],
    ['duress', 'sos'],
    ['arrived_safe', 'arrived'],
  ])('runs %s', async (scenario, status) => {
    const token = await studentToken();
    const res = await request(app)
      .post(`/demo/scenarios/${scenario}`)
      .set('Authorization', `Bearer ${token}`);
    expect(res.status).toBe(200);
    expect(res.body.trip.status).toBe(status);
    expect(res.body.links).toHaveLength(2);
  });

  it('refuses scenarios for a real account', async () => {
    const reg = await request(app).post('/auth/register').send({
      name: 'Real',
      email: 'real@example.com',
      phone: '+919876543210',
      password: 'password123',
    });
    const res = await request(app)
      .post('/demo/scenarios/sos')
      .set('Authorization', `Bearer ${reg.body.accessToken}`);
    expect(res.status).toBe(403);
  });

  it('never really sends alerts for demo trips', async () => {
    let realSends = 0;
    const real = { async send() { realSends++; return { id: 'real' }; } };
    setAlertProviders({ email: real, sms: real });
    try {
      const token = await studentToken();
      const res = await request(app).post('/demo/scenarios/sos').set('Authorization', `Bearer ${token}`);
      expect(res.status).toBe(200);
      for (let i = 0; i < 50 && (await AlertModel.countDocuments({})) === 0; i++) {
        await new Promise((r) => setTimeout(r, 20));
      }
      await processDueAlerts(new Date(Date.now() + 60_000));
      expect(await AlertModel.countDocuments({ status: 'sent' })).toBeGreaterThan(0);
      expect(realSends).toBe(0);
    } finally {
      setAlertProviders(createDefaultProviders());
    }
  });

  it('demo parent and brother follow Ananya through circle and family', async () => {
    const parent = (await request(app).post('/demo/login').send({ persona: 'parent' })).body.accessToken as string;
    const brother = (await request(app).post('/demo/login').send({ persona: 'brother' })).body.accessToken as string;
    await request(app).post('/demo/scenarios/normal_trip').set(auth(parent));
    for (const t of [parent, brother]) {
      const s = await request(app).get('/family/status').set(auth(t));
      const ananya = s.body.people.find((p: { name: string }) => p.name === 'Ananya Rao');
      expect(ananya.trip.open).toBe(true);
    }
    const groups = await request(app).get('/family/groups').set(auth(brother));
    expect(groups.body.groups[0].code).toBe('RAOFAM');
  });

  it('lets a demo user start a trip without a safe PIN', async () => {
    const login = await request(app).post('/demo/login').send({ persona: 'student' });
    const token = login.body.accessToken as string;
    const me = await request(app).get('/me').set(auth(token));
    expect(me.body.user.hasSafePin).toBe(false);
    const circles = await request(app).get('/circles').set(auth(token));
    const circleId = circles.body.circles[0]._id as string;
    const res = await request(app).post('/trips').set(auth(token)).send({
      circleId,
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
    expect(res.status).toBe(201);
  });

  it('keeps the demo email domain for the demo people only', async () => {
    const res = await request(app).post('/auth/register').send({
      name: 'Fake',
      email: 'someone@demo.safecircle.local',
      phone: '+919876543210',
      password: 'password123',
    });
    expect(res.status).toBe(400);
    expect(res.body.error.code).toBe('EMAIL_RESERVED');
  });
});
