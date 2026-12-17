import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

async function signUp(email = 'pin@example.com'): Promise<string> {
  const reg = await registerUser(app, {
    name: 'Pin Tester',
    email,
    phone: '+919876543299',
    password: 'password123',
  });
  return reg.body.accessToken as string;
}

const auth = (token: string) => ({ Authorization: `Bearer ${token}` });

describe('Safe PIN and verify-pin', () => {
  it('sets a safe PIN and reports hasSafePin without exposing it', async () => {
    const token = await signUp();
    const before = await request(app).get('/me').set(auth(token));
    expect(before.body.user.hasSafePin).toBe(false);

    const set = await request(app).put('/me').set(auth(token)).send({ safePin: '1234' });
    expect(set.status).toBe(200);
    expect(set.body.user.hasSafePin).toBe(true);
    expect(JSON.stringify(set.body)).not.toContain('1234');
  });

  it('rejects a safe PIN that equals the duress PIN', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ duressPin: '2580' });
    const res = await request(app).put('/me').set(auth(token)).send({ safePin: '2580' });
    expect(res.status).toBe(400);
    expect(res.body.error.code).toBe('PIN_CONFLICT');
  });

  it('rejects the same PIN for both at setup, and a duress PIN equal to the safe PIN', async () => {
    const token = await signUp();
    const both = await request(app).put('/me').set(auth(token)).send({ safePin: '4321', duressPin: '4321' });
    expect(both.status).toBe(400);
    expect(both.body.error.code).toBe('PIN_CONFLICT');
    await request(app).put('/me').set(auth(token)).send({ safePin: '4321' }).expect(200);
    const dup = await request(app).put('/me').set(auth(token)).send({ duressPin: '4321', currentPin: '4321' });
    expect(dup.status).toBe(400);
    expect(dup.body.error.code).toBe('PIN_CONFLICT');
  });

  it('tells the safe PIN and the duress PIN apart', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1111', duressPin: '2222' }).expect(200);
    const check = (pin: string) => request(app).post('/auth/verify-pin').set(auth(token)).send({ pin });
    expect((await check('1111')).body).toEqual({ ok: true, mode: 'cancel' });
    expect((await check('2222')).body).toEqual({ ok: true, mode: 'duress' });
    expect((await check('3333')).body.ok).toBe(false);
  });

  it('requires the current PIN to change an existing safe PIN', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1234' });

    const missing = await request(app).put('/me').set(auth(token)).send({ safePin: '9999' });
    expect(missing.status).toBe(403);
    expect(missing.body.error.code).toBe('CURRENT_PIN_REQUIRED');

    const wrong = await request(app)
      .put('/me')
      .set(auth(token))
      .send({ safePin: '9999', currentPin: '0000' });
    expect(wrong.status).toBe(403);
    expect(wrong.body.error.code).toBe('CURRENT_PIN_REQUIRED');

    const ok = await request(app)
      .put('/me')
      .set(auth(token))
      .send({ safePin: '9999', currentPin: '1234' });
    expect(ok.status).toBe(200);

    const verify = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '9999' });
    expect(verify.body).toEqual({ ok: true, mode: 'cancel' });
  });

  it('returns 409 PIN_NOT_SET when the user has no safe PIN', async () => {
    const token = await signUp();
    const res = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '1234' });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('PIN_NOT_SET');
  });

  it('requires sign-in and a 4 to 6 digit pin', async () => {
    const anon = await request(app).post('/auth/verify-pin').send({ pin: '1234' });
    expect(anon.status).toBe(401);

    const token = await signUp();
    const bad = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: 'abcd' });
    expect(bad.status).toBe(400);
  });

  it('verifies the safe PIN, and reports duress mode for the duress PIN', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1234', duressPin: '2580' });

    const safe = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '1234' });
    expect(safe.status).toBe(200);
    expect(safe.body).toEqual({ ok: true, mode: 'cancel' });

    const duress = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '2580' });
    expect(duress.status).toBe(200);
    expect(duress.body).toEqual({ ok: true, mode: 'duress' });
  });

  it('counts wrong attempts, locks for 15 minutes after 5, and refuses even the right PIN while locked', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1234' });

    for (let i = 1; i <= 4; i++) {
      const res = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '0000' });
      expect(res.status).toBe(200);
      expect(res.body).toEqual({ ok: false, attemptsLeft: 5 - i });
    }

    const fifth = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '0000' });
    expect(fifth.status).toBe(200);
    expect(fifth.body.ok).toBe(false);
    expect(fifth.body.lockedUntilMs).toBeGreaterThan(Date.now() + 14 * 60 * 1000);

    const locked = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '1234' });
    expect(locked.body.ok).toBe(false);
    expect(locked.body.lockedUntilMs).toBeGreaterThan(Date.now());
  });

  it('resets the attempt counter after a correct PIN', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1234' });
    await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '0000' });
    await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '1234' });
    const next = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '0000' });
    expect(next.body).toEqual({ ok: false, attemptsLeft: 4 });
  });

  it('counts parallel wrong guesses atomically', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1234' });
    await Promise.all(
      Array.from({ length: 8 }, () =>
        request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '0000' }),
      ),
    );
    const after = await request(app).post('/auth/verify-pin').set(auth(token)).send({ pin: '1234' });
    expect(after.body.ok).toBe(false);
    expect(after.body.lockedUntilMs).toBeGreaterThan(Date.now());
  });
});
