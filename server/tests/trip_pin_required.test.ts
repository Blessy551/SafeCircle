import request from 'supertest';
import { afterAll, describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { stopAllDemoMovers } from '../src/modules/demo/demo.mover.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

afterAll(() => stopAllDemoMovers());

async function userWithCircle(): Promise<{ token: string; circleId: string }> {
  const reg = await request(app).post('/auth/register').send({
    name: 'Riya',
    email: `riya-${newUuid()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  const circle = await request(app).post('/circles').set(auth(token)).send({ name: 'Family' });
  const circleId = circle.body.circle._id as string;
  await request(app).post(`/circles/${circleId}/contacts`).set(auth(token)).send({
    name: 'Mom',
    relationship: 'Mother',
    email: 'mom@example.com',
    phone: '+919811112222',
    role: 'watcher',
  });
  return { token, circleId };
}

function tripBody(circleId: string) {
  return {
    circleId,
    destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  };
}

describe('safe PIN required to start a trip', () => {
  it('returns 409 PIN_REQUIRED when the user has no safe PIN', async () => {
    const { token, circleId } = await userWithCircle();
    const res = await request(app).post('/trips').set(auth(token)).send(tripBody(circleId));
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('PIN_REQUIRED');
  });

  it('starts the trip once a safe PIN is set', async () => {
    const { token, circleId } = await userWithCircle();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
    const res = await request(app).post('/trips').set(auth(token)).send(tripBody(circleId));
    expect(res.status).toBe(201);
  });

  it('lets a demo user start a trip without a safe PIN', async () => {
    const login = await request(app).post('/demo/login').send({ persona: 'student' });
    const token = login.body.accessToken as string;
    const me = await request(app).get('/me').set(auth(token));
    expect(me.body.user.hasSafePin).toBe(false);
    const circles = await request(app).get('/circles').set(auth(token));
    const circleId = circles.body.circles[0]._id as string;
    const res = await request(app).post('/trips').set(auth(token)).send(tripBody(circleId));
    expect(res.status).toBe(201);
  });

  it('still sends an emergency SOS without a safe PIN', async () => {
    const { token } = await userWithCircle();
    const res = await request(app)
      .post('/me/sos')
      .set(auth(token))
      .send({ sosId: newUuid(), triggeredBy: 'button', location: { lat: 12.96, lng: 77.59 } });
    expect(res.status).toBe(201);
  });
});
