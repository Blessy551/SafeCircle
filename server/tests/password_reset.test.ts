import request from 'supertest';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createDefaultProviders, setAlertProviders } from '../src/alerts/alertWorker.js';
import type { AlertPayload } from '../src/alerts/provider.js';
import { createApp } from '../src/app.js';
import { DEMO_DOMAIN } from '../src/lib/demo.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { DeviceTokenModel } from '../src/modules/devices/devices.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const riya = { name: 'Riya Sharma', email: 'riya@example.com', phone: '+919876543210', password: 'password123' };
const NEW = 'a-new-password';
const MINUTE = 60 * 1000;

let sent: AlertPayload[];
let mailDown: boolean;

beforeEach(() => {
  sent = [];
  mailDown = false;
  const email = {
    send: async (a: AlertPayload) => {
      if (mailDown) throw new Error('smtp down');
      sent.push(a);
      return { id: 'test' };
    },
  };
  setAlertProviders({ email, sms: email });
  vi.useFakeTimers({ toFake: ['Date'] });
});

afterEach(() => {
  vi.useRealTimers();
  setAlertProviders(createDefaultProviders());
});

const wait = (ms: number) => vi.setSystemTime(Date.now() + ms);
const lastCode = () => /\b\d{6}\b/.exec(sent.at(-1)!.body)![0];
const wrongCode = () => (lastCode() === '000000' ? '000001' : '000000');
const forgot = (email = riya.email) => request(app).post('/auth/forgot-password').send({ email });
const reset = (code: string, password = NEW, email = riya.email) =>
  request(app).post('/auth/reset-password').send({ email, code, password });
const login = (password: string) => request(app).post('/auth/login').send({ email: riya.email, password });
const signUp = async () => {
  const res = await registerUser(app, riya);
  sent = [];
  return res.body as { accessToken: string; refreshToken: string };
};

describe('forgot password', () => {
  it('stops notices to phones that were signed in before', async () => {
    const old = await signUp();
    await request(app).post('/me/devices').set('Authorization', `Bearer ${old.accessToken}`).send({ token: 'lost-phone' }).expect(204);
    await forgot();
    expect((await reset(lastCode())).status).toBe(200);
    expect(await DeviceTokenModel.countDocuments()).toBe(0);
  });

  it('the emailed code sets a new password, signs in and ends older sessions', async () => {
    const old = await signUp();
    await request(app).put('/me').set('Authorization', `Bearer ${old.accessToken}`).send({ safePin: '1234' }).expect(200);

    expect((await forgot(' RIYA@example.com ')).status).toBe(204);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({ channel: 'email', to: riya.email, subject: 'Your SafeCircle password code' });
    expect(sent[0].body).toContain('If you did not ask for this, ignore this email.');
    const code = lastCode();
    expect((await UserModel.findOne({ email: riya.email }))!.passwordReset!.hash).toMatch(/^\$2/);

    const res = await reset(code);
    expect(res.status).toBe(200);
    // The PIN is not touched by a new password.
    expect(res.body.user).toMatchObject({ email: riya.email, hasSafePin: true });
    await request(app).get('/me').set('Authorization', `Bearer ${res.body.accessToken}`).expect(200);

    expect((await login(riya.password)).status).toBe(401);
    expect((await login(NEW)).status).toBe(200);
    expect((await request(app).post('/auth/refresh').send({ refreshToken: old.refreshToken })).status).toBe(401);
    // Once only.
    expect((await reset(code, 'another-password')).body.error.code).toBe('INVALID_RESET_CODE');
    expect((await login('another-password')).status).toBe(401);
  });

  it('never tells whether an address has an account', async () => {
    await signUp();
    const known = await forgot();
    const unknown = await forgot('nobody@example.com');
    const tooSoon = await forgot();
    expect([known, unknown, tooSoon].map((r) => [r.status, r.text])).toEqual([[204, ''], [204, ''], [204, '']]);
    expect(sent.map((s) => s.to)).toEqual([riya.email]);

    const wrong = await reset(wrongCode());
    const nobody = await reset('123456', NEW, 'nobody@example.com');
    expect(wrong.status).toBe(400);
    expect(nobody.body.error).toEqual(wrong.body.error);
  });

  it('five wrong codes, also in parallel, lock it until a new code is sent', async () => {
    await signUp();
    await forgot();
    const code = lastCode();
    await Promise.all(Array.from({ length: 8 }, () => reset(wrongCode())));
    expect((await reset(code)).body.error.code).toBe('INVALID_RESET_CODE');
    expect((await login(riya.password)).status).toBe(200);

    wait(MINUTE);
    await forgot();
    expect((await reset(lastCode())).status).toBe(200);
  });

  it('a code stops working after 10 minutes', async () => {
    await signUp();
    await forgot();
    wait(10 * MINUTE + 1000);
    expect((await reset(lastCode())).status).toBe(400);
  });

  it('sends at most one code a minute and five resends an hour', async () => {
    await signUp();
    for (let i = 0; i < 9; i++) {
      await forgot();
      wait(MINUTE);
    }
    expect(sent).toHaveLength(6);
  });

  it('a failed email is not told to the caller, and the next try does not have to wait', async () => {
    await signUp();
    mailDown = true;
    expect((await forgot()).status).toBe(204);
    await vi.waitFor(async () =>
      expect((await UserModel.findOne({ email: riya.email }))!.passwordReset!.sentAt).toBeUndefined(),
    );
    mailDown = false;
    await forgot();
    expect((await reset(lastCode())).status).toBe(200);
  });

  it('also verifies the address, but a sign-up code cannot set a password', async () => {
    await request(app).post('/auth/register').send(riya).expect(201);
    expect((await reset(lastCode())).body.error.code).toBe('INVALID_RESET_CODE');
    await forgot();
    expect((await reset(lastCode())).status).toBe(200);
    expect((await login(NEW)).status).toBe(200);
  });

  it('refuses a short password and keeps the code usable', async () => {
    await signUp();
    await forgot();
    expect((await reset(lastCode(), 'short')).status).toBe(400);
    expect((await reset(lastCode())).status).toBe(200);
  });

  it('never changes a demo account', async () => {
    const email = `riya@${DEMO_DOMAIN}`;
    await UserModel.create({ ...riya, email, passwordHash: 'x', emailVerified: true });
    expect((await forgot(email)).status).toBe(204);
    expect(sent).toHaveLength(0);
  });
});
