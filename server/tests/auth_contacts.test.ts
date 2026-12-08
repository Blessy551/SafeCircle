import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

describe('Auth, Profile, Circles, and Contacts', () => {
  it('registers, logs in, rotates refresh token, rejects reused refresh token, and logs out', async () => {
    const reg = await request(app).post('/auth/register').send({
      name: 'Riya Sharma',
      email: 'riya@example.com',
      phone: '+919876543210',
      password: 'password123',
    });

    expect(reg.status).toBe(201);
    expect(reg.body.user.email).toBe('riya@example.com');
    expect(reg.body.accessToken).toBeTruthy();
    expect(reg.body.refreshToken).toBeTruthy();

    // Duplicate email fails with standard error format
    const dup = await request(app).post('/auth/register').send({
      name: 'Riya 2',
      email: 'riya@example.com',
      phone: '+919876543210',
      password: 'password123',
    });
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

    // Reusing old refresh token fails and revokes session
    const reuse = await request(app).post('/auth/refresh').send({
      refreshToken: oldRefresh,
    });
    expect(reuse.status).toBe(401);
    expect(reuse.body.error.code).toBe('INVALID_REFRESH_TOKEN');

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

  it('creates circles and performs contact CRUD with ownership checks', async () => {
    const reg = await request(app).post('/auth/register').send({
      name: 'Asha',
      email: 'asha@example.com',
      phone: '+919876543211',
      password: 'password123',
    });
    const token = reg.body.accessToken;

    const circleRes = await request(app)
      .post('/circles')
      .set('Authorization', `Bearer ${token}`)
      .send({ name: 'Close friends' });
    expect(circleRes.status).toBe(201);
    const circleId = circleRes.body.circle._id;

    // Add responder contact
    const contactRes = await request(app)
      .post(`/circles/${circleId}/contacts`)
      .set('Authorization', `Bearer ${token}`)
      .send({
        name: 'Meera',
        relationship: 'Sister',
        email: 'meera@example.com',
        phone: '+919811112222',
        role: 'responder',
      });
    expect(contactRes.status).toBe(201);
    expect(contactRes.body.contact.role).toBe('responder');
    const contactId = contactRes.body.contact._id;

    // List contacts
    const listRes = await request(app)
      .get(`/circles/${circleId}/contacts`)
      .set('Authorization', `Bearer ${token}`);
    expect(listRes.status).toBe(200);
    expect(listRes.body.contacts).toHaveLength(1);

    // Update contact
    const updateRes = await request(app)
      .put(`/contacts/${contactId}`)
      .set('Authorization', `Bearer ${token}`)
      .send({ role: 'watcher' });
    expect(updateRes.status).toBe(200);
    expect(updateRes.body.contact.role).toBe('watcher');

    // Another user cannot access or delete
    const other = await request(app).post('/auth/register').send({
      name: 'Other',
      email: 'other@example.com',
      phone: '+919822223333',
      password: 'password123',
    });
    const forbidden = await request(app)
      .delete(`/contacts/${contactId}`)
      .set('Authorization', `Bearer ${other.body.accessToken}`)
      .send({ pin: '1357' });
    expect(forbidden.status).toBe(404);

    // Owner deletes contact with the safe PIN
    await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357' });
    const delRes = await request(app)
      .delete(`/contacts/${contactId}`)
      .set('Authorization', `Bearer ${token}`)
      .send({ pin: '1357' });
    expect(delRes.status).toBe(204);
  });
});
