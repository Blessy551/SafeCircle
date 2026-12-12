import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
const auth = (token: string) => ({ Authorization: `Bearer ${token}` });

async function signUp(): Promise<string> {
  const reg = await registerUser(app, {
    name: 'Old Name',
    email: 'profile@example.com',
    phone: '+919876543210',
    password: 'password123',
  });
  return reg.body.accessToken as string;
}

describe('Edit profile', () => {
  it('saves a new name and phone, trimmed, and keeps the email', async () => {
    const token = await signUp();
    const res = await request(app).put('/me').set(auth(token)).send({ name: '  New Name ', phone: ' +91 99887 76655 ' });
    expect(res.status).toBe(200);
    expect(res.body.user.name).toBe('New Name');
    expect(res.body.user.phone).toBe('+91 99887 76655');
    expect(res.body.user.email).toBe('profile@example.com');

    const me = await request(app).get('/me').set(auth(token));
    expect(me.body.user.name).toBe('New Name');
  });

  it('needs no PIN for a name change, even with a safe PIN set', async () => {
    const token = await signUp();
    await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
    const res = await request(app).put('/me').set(auth(token)).send({ name: 'Renamed' });
    expect(res.status).toBe(200);
    expect(res.body.user.name).toBe('Renamed');
  });

  it('rejects an empty name and a too-short phone', async () => {
    const token = await signUp();
    expect((await request(app).put('/me').set(auth(token)).send({ name: '   ' })).status).toBe(400);
    expect((await request(app).put('/me').set(auth(token)).send({ phone: '123' })).status).toBe(400);
    expect((await request(app).put('/me').set(auth(token)).send({ email: 'x@example.com' })).body.user?.email).not.toBe(
      'x@example.com',
    );
  });

  it('needs a session', async () => {
    expect((await request(app).put('/me').send({ name: 'Nobody' })).status).toBe(401);
  });
});
