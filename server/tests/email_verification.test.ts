import mongoose from 'mongoose';
import request from 'supertest';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createDefaultProviders, setAlertProviders } from '../src/alerts/alertWorker.js';
import type { AlertPayload } from '../src/alerts/provider.js';
import { createApp } from '../src/app.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { codeShownInApp, markExistingUsersVerified, requireEmailService } from '../src/modules/auth/emailCode.service.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const riya = {
  name: 'Riya Sharma',
  email: 'riya@example.com',
  phone: '+919876543210',
  password: 'password123',
  ageConfirmed: true,
};
const creds = { email: riya.email, password: riya.password };
const SECOND = 1000;
const MINUTE = 60 * SECOND;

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
const register = (body: object = riya) => request(app).post('/auth/register').send(body);
const login = (body: object = creds) => request(app).post('/auth/login').send(body);
const verify = (code: string, as: object = creds) => request(app).post('/auth/verify-email').send({ ...as, code });
const resend = (as: object = creds) => request(app).post('/auth/resend-code').send(as);

describe('email verification', () => {
  it('register emails a code, stores only its hash and gives no session', async () => {
    const res = await register();
    expect([res.status, res.body]).toEqual([201, { email: riya.email }]);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({ channel: 'email', to: riya.email });
    expect(sent[0].body).toContain('SafeCircle');
    expect(sent[0].body).toContain('expires in 10 minutes');
    expect(sent[0].body).toContain('If you did not sign up for SafeCircle, ignore this email.');

    for (const c of await mongoose.connection.db!.collections()) {
      expect(JSON.stringify(await c.find().toArray())).not.toContain(`is ${lastCode()}`);
    }
    const user = (await UserModel.findOne({ email: riya.email }))!;
    expect(user.emailVerified).toBe(false);
    expect(user.emailCode!.hash).toMatch(/^\$2/);
    expect(user.refreshTokens).toHaveLength(0);
  });

  it('the right code verifies and signs in, also when repeated', async () => {
    await register();
    const code = lastCode();
    const res = await verify(code);
    expect(res.status).toBe(200);
    const me = await request(app).get('/me').set('Authorization', `Bearer ${res.body.accessToken}`);
    expect(me.body.user.email).toBe(riya.email);
    const user = (await UserModel.findOne({ email: riya.email }))!;
    expect(user.emailVerified).toBe(true);
    expect(user.emailCode).toBeUndefined();

    expect((await verify(code)).status).toBe(200);
    expect((await login()).status).toBe(200);
    expect((await resend()).body.error.code).toBe('EMAIL_ALREADY_VERIFIED');
    expect((await register()).body.error.code).toBe('EMAIL_IN_USE');
  });

  it('login before verifying answers EMAIL_NOT_VERIFIED, but only with the right password', async () => {
    await register();
    const res = await login();
    expect([res.status, res.body.error.code]).toEqual([403, 'EMAIL_NOT_VERIFIED']);
    expect(res.body.accessToken).toBeUndefined();
    const wrong = await login({ ...creds, password: 'not-the-password' });
    expect([wrong.status, wrong.body.error.code]).toEqual([401, 'INVALID_CREDENTIALS']);
  });

  it('five wrong codes lock it until a new code is sent', async () => {
    await register();
    const code = lastCode();
    for (const left of ['4 tries', '3 tries', '2 tries', '1 try']) {
      const res = await verify(wrongCode());
      expect([res.status, res.body.error.code]).toEqual([400, 'INVALID_CODE']);
      expect(res.body.error.message).toContain(`${left} left`);
    }
    const fifth = await verify(wrongCode());
    expect([fifth.status, fifth.body.error.code]).toEqual([429, 'CODE_LOCKED']);
    expect((await verify(code)).body.error.code).toBe('CODE_LOCKED');
    wait(11 * MINUTE);
    expect((await verify(code)).body.error.code).toBe('CODE_LOCKED');

    expect((await resend()).status).toBe(204);
    expect((await verify(lastCode())).status).toBe(200);
  });

  it('parallel guesses get no more than five tries', async () => {
    await register();
    const results = await Promise.all(Array.from({ length: 12 }, () => verify(wrongCode())));
    expect(results.filter((r) => r.body.error.code === 'INVALID_CODE')).toHaveLength(4);
    expect((await verify(lastCode())).body.error.code).toBe('CODE_LOCKED');
  });

  it('a code stops working after 10 minutes, or when a newer one is sent', async () => {
    await register();
    const first = lastCode();
    wait(10 * MINUTE + SECOND);
    const res = await verify(first);
    expect([res.status, res.body.error.code]).toEqual([400, 'CODE_EXPIRED']);
    expect((await login()).body.error.code).toBe('EMAIL_NOT_VERIFIED');

    await resend();
    if (lastCode() !== first) expect((await verify(first)).body.error.code).toBe('INVALID_CODE');
    wait(9 * MINUTE);
    expect((await verify(lastCode())).status).toBe(200);
  });

  it('resends at most once a minute and five times an hour', async () => {
    await register();
    wait(20 * SECOND);
    const soon = await resend();
    expect([soon.status, soon.body.error.code]).toEqual([429, 'RESEND_TOO_SOON']);
    expect(soon.body.error.message).toContain('40 seconds');

    wait(40 * SECOND);
    const both = await Promise.all([resend(), resend()]);
    expect(both.map((r) => r.status).sort()).toEqual([204, 429]);
    for (let i = 0; i < 4; i++) {
      wait(MINUTE);
      expect((await resend()).status).toBe(204);
    }
    wait(MINUTE);
    const sixth = await resend();
    expect([sixth.status, sixth.body.error.code]).toEqual([429, 'RESEND_LIMIT']);
    expect(sixth.body.error.message).toContain('55 minutes');
    // Registering again is no way around it.
    expect((await register()).body.error.code).toBe('RESEND_LIMIT');
    expect(sent).toHaveLength(6);

    wait(55 * MINUTE);
    expect((await resend()).status).toBe(204);
    wait(30 * SECOND);
    expect((await resend()).status).toBe(429);
  });

  it('says so when the email could not be sent, and allows another try at once', async () => {
    mailDown = true;
    const res = await register();
    expect([res.status, res.body.error.code]).toEqual([502, 'EMAIL_NOT_SENT']);
    mailDown = false;
    expect((await register()).status).toBe(201);
    expect((await verify(lastCode())).status).toBe(200);
  });

  it('an unverified address can be registered again, and the code needs the matching password', async () => {
    await register({ ...riya, name: 'Stranger', password: 'stranger-password' });
    wait(MINUTE);
    expect((await register()).status).toBe(201);
    expect(await UserModel.countDocuments()).toBe(1);

    const stranger = { email: riya.email, password: 'stranger-password' };
    expect((await verify(lastCode(), stranger)).status).toBe(401);
    expect((await resend(stranger)).status).toBe(401);
    const ok = await verify(lastCode());
    expect(ok.body.user.name).toBe(riya.name);
  });

  it('hides unverified people from the name search', async () => {
    const asha = await registerUser(app, { ...riya, name: 'Asha', email: 'asha@example.com' });
    const search = async () => {
      const res = await request(app)
        .get('/contacts/search')
        .query({ name: riya.name })
        .set('Authorization', `Bearer ${asha.body.accessToken}`);
      expect(res.status).toBe(200);
      return JSON.stringify(res.body);
    };
    await register();
    expect(await search()).not.toContain(riya.name);
    await verify(lastCode());
    expect(await search()).toContain(riya.name);
  });

  it('the migration verifies accounts from before, and nobody else', async () => {
    const old = { ...creds, email: 'old@example.com' };
    await registerUser(app, { ...riya, ...old });
    await UserModel.collection.updateOne({ email: old.email }, { $unset: { emailVerified: '', emailCode: '' } });
    await register();
    expect((await login(old)).body.error.code).toBe('EMAIL_NOT_VERIFIED');

    expect(await markExistingUsersVerified()).toBe(1);
    expect((await login(old)).status).toBe(200);
    expect((await login()).body.error.code).toBe('EMAIL_NOT_VERIFIED');
    expect(await markExistingUsersVerified()).toBe(0);
  });
});

describe('email service missing', () => {
  it('is reported only in production, where a console provider would lose the code', () => {
    const err = (e: Parameters<typeof requireEmailService>[0]) => {
      try {
        requireEmailService(e);
        return null;
      } catch (x) {
        return (x as { code: string }).code;
      }
    };
    expect(err({ NODE_ENV: 'production', ALERT_PROVIDER: 'console' })).toBe('EMAIL_NOT_SET_UP');
    expect(err({ NODE_ENV: 'production', ALERT_PROVIDER: 'smtp' })).toBeNull();
    expect(err({ NODE_ENV: 'production', ALERT_PROVIDER: 'aws' })).toBeNull();
    expect(err({ NODE_ENV: 'development', ALERT_PROVIDER: 'console' })).toBeNull();
  });
});

describe('code shown in the app', () => {
  it('only in local development with no email service, never in production or tests', () => {
    expect(codeShownInApp({ NODE_ENV: 'development', ALERT_PROVIDER: 'console' })).toBe(true);
    expect(codeShownInApp({ NODE_ENV: 'production', ALERT_PROVIDER: 'console' })).toBe(false);
    expect(codeShownInApp({ NODE_ENV: 'test', ALERT_PROVIDER: 'console' })).toBe(false);
    expect(codeShownInApp({ NODE_ENV: 'development', ALERT_PROVIDER: 'smtp' })).toBe(false);
    expect(codeShownInApp({ NODE_ENV: 'development', ALERT_PROVIDER: 'aws' })).toBe(false);
  });
});
