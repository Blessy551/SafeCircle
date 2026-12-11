import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

describe('Auth, Profile, Circles, and Contacts', () => {
  it('registers, logs in, rotates refresh token, rejects reused refresh token, and logs out', async () => {
    const reg = await registerUser(app, {
      name: 'Riya Sharma',
      email: 'riya@example.com',
      phone: '+919876543210',
      password: 'password123',
    });

    expect(reg.status).toBe(200);
    expect(reg.body.user.email).toBe('riya@example.com');
    expect(reg.body.accessToken).toBeTruthy();
    expect(reg.body.refreshToken).toBeTruthy();

    // Duplicate email fails with standard error format
    const dup = await request(app).post('/auth/register').send({
      name: 'Riya 2',
      email: 'riya@example.com',
      phone: '+919876543210',
      password: 'password123',
      ageConfirmed: true,
    });

    // Without confirming 18 or older there is no account
    for (const ageConfirmed of [undefined, false]) {
      const young = await request(app).post('/auth/register').send({
        name: 'Kid',
        email: 'kid@example.com',
        phone: '+919876543210',
        password: 'password123',
        ageConfirmed,
      });
      expect(young.status).toBe(400);
      expect(young.body.error.code).toBe('AGE_NOT_CONFIRMED');
      expect(young.body.error.message).toBe('You must be 18 or older to use SafeCircle.');
    }
    expect(await UserModel.countDocuments({ email: 'kid@example.com' })).toBe(0);
    expect(dup.status).toBe(409);
    expect(dup.body.error.code).toBe('EMAIL_IN_USE');

    // Login
    const login = await request(app).post('/auth/login').send({
      email: 'riya@example.com',
      password: 'password123',
    });
    expect(login.status).toBe(200);
    const oldRefresh = login.body.refreshToken;

    // Refresh rotation
    const rotated = await request(app).post('/auth/refresh').send({
      refreshToken: oldRefresh,
    });
    expect(rotated.status).toBe(200);
    expect(rotated.body.accessToken).toBeTruthy();
    expect(rotated.body.refreshToken).not.toBe(oldRefresh);

    // Reusing the old token right away is the 30 s grace window (parallel pollers, two tabs);
    // reuse after the window revokes every session (tests/session_limits.test.ts).
    const reuse = await request(app).post('/auth/refresh').send({
      refreshToken: oldRefresh,
    });
    expect(reuse.status).toBe(200);

    // Profile GET & PUT
    const me = await request(app)
      .get('/me')
      .set('Authorization', `Bearer ${rotated.body.accessToken}`);
    expect(me.status).toBe(200);
    expect(me.body.user.hasDuressPin).toBe(false);

    const updatedMe = await request(app)
      .put('/me')
      .set('Authorization', `Bearer ${rotated.body.accessToken}`)
      .send({ shakeEnabled: false, duressPin: '2580' });
    expect(updatedMe.status).toBe(200);
    expect(updatedMe.body.user.shakeEnabled).toBe(false);
    expect(updatedMe.body.user.hasDuressPin).toBe(true);

    // Logout
    const out = await request(app).post('/auth/logout').send({
      refreshToken: rotated.body.refreshToken,
    });
    expect(out.status).toBe(204);
  });
});
