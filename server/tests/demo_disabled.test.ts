import request from 'supertest';
import { afterEach, describe, expect, it, vi } from 'vitest';

// A developer's own .env must not decide what these tests see.
vi.hoisted(() => {
  process.env.DEMO_ENABLED = '';
});
vi.mock('dotenv', () => ({ default: { config: () => ({}) } }));

import { createApp } from '../src/app.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { issueSession } from '../src/modules/auth/auth.service.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

/** A session left over from when demo mode was on. */
async function oldDemoSession() {
  const user = await UserModel.create({
    name: 'Ananya Rao',
    email: 'student@demo.safecircle.local',
    phone: '+919800000100',
    passwordHash: 'unused',
  });
  return issueSession(String(user._id));
}

describe('DEMO_ENABLED', () => {
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.resetModules();
  });

  async function demoEnabled(nodeEnv: string | undefined, value: string | undefined): Promise<boolean> {
    vi.resetModules();
    vi.stubEnv('NODE_ENV', nodeEnv);
    vi.stubEnv('DEMO_ENABLED', value);
    vi.stubEnv('JWT_SECRET', 'a'.repeat(32));
    vi.stubEnv('JWT_REFRESH_SECRET', 'b'.repeat(32));
    return (await import('../src/config/env.js')).env.DEMO_ENABLED;
  }

  it.each([
    ['production', undefined, false],
    ['development', undefined, false],
    [undefined, undefined, false],
    ['development', '', false],
    ['development', 'false', false],
    ['production', 'true', false],
    ['development', 'true', true],
  ])('NODE_ENV=%s DEMO_ENABLED=%s gives %s', async (nodeEnv, value, expected) => {
    expect(await demoEnabled(nodeEnv, value)).toBe(expected);
  });
});

describe('with demo mode off', () => {
  it('has no demo routes', async () => {
    expect((await request(app).post('/demo/login').send({ persona: 'student' })).status).toBe(404);
    expect((await request(app).get('/demo/personas')).status).toBe(404);
  });

  it('asks a demo account for a safe PIN like anyone else', async () => {
    const { accessToken } = await oldDemoSession();
    const res = await request(app)
      .post('/trips')
      .set(auth(accessToken))
      .send({
        destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
        expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
      });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('PIN_REQUIRED');
  });

  it('does not refresh an old demo session', async () => {
    const { refreshToken } = await oldDemoSession();
    const res = await request(app).post('/auth/refresh').send({ refreshToken });
    expect(res.status).toBe(401);
  });
});
