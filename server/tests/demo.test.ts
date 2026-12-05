import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

beforeAll(() => registerAgents());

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
});
