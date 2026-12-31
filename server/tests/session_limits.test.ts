import jwt from 'jsonwebtoken';
import request from 'supertest';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { createApp } from '../src/app.js';
import { env } from '../src/config/env.js';
import { newUuid } from '../src/lib/ids.js';
import { isSafetyRoute, limiterKey } from '../src/lib/rateLimitRules.js';
import { joinTrip } from '../src/realtime/socket.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());

async function signIn() {
  const login = await registerUser(app, {
    name: 'Riya',
    email: `riya-${newUuid()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  return login.body as { accessToken: string; refreshToken: string; user: { id: string } };
}

const refresh = (refreshToken: string) => request(app).post('/auth/refresh').send({ refreshToken });

describe('refresh token grace window', () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it('lets two parallel refreshes with the same token both succeed, and both new tokens work', async () => {
    const { refreshToken } = await signIn();
    const [a, b] = await Promise.all([refresh(refreshToken), refresh(refreshToken)]);
    expect(a.status).toBe(200);
    expect(b.status).toBe(200);
    expect(a.body.refreshToken).not.toBe(b.body.refreshToken);

    // Neither tab was signed out: each can keep refreshing with what it got.
    expect((await refresh(a.body.refreshToken)).status).toBe(200);
    expect((await refresh(b.body.refreshToken)).status).toBe(200);
  });

  const later = (ms: number) => {
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(Date.now() + ms);
  };

  it('keeps the session when the answer to a refresh was lost, however long the retry takes', async () => {
    const { refreshToken } = await signIn();
    const lost = await refresh(refreshToken);
    expect(lost.status).toBe(200);

    later(10 * 60_000);
    const retry = await refresh(refreshToken);
    expect(retry.status).toBe(200);
    expect((await refresh(retry.body.refreshToken)).status).toBe(200);
    // Nobody should hold the lost one, so using it ends every session.
    expect((await refresh(lost.body.refreshToken)).status).toBe(401);
    expect((await refresh(retry.body.refreshToken)).status).toBe(401);
  });

  it('treats a token as stolen once its replacement is in use, and revokes every session', async () => {
    const { refreshToken } = await signIn();
    const rotated = await refresh(refreshToken);
    const current = await refresh(rotated.body.refreshToken);
    expect(current.status).toBe(200);

    later(31_000);
    const reuse = await refresh(refreshToken);
    expect(reuse.status).toBe(401);
    expect(reuse.body.error.code).toBe('INVALID_REFRESH_TOKEN');
    // The legitimate newer token is gone too.
    expect((await refresh(current.body.refreshToken)).status).toBe(401);
  });

  it('still logs out', async () => {
    const { refreshToken } = await signIn();
    const out = await request(app).post('/auth/logout').send({ refreshToken });
    expect(out.status).toBe(204);
    expect((await refresh(refreshToken)).status).toBe(401);
  });
});

describe('rate limit rules', () => {
  const req = (method: string, path: string) => ({ method, path });

  it('never limits SOS, check-in and location posts', () => {
    expect(isSafetyRoute(req('POST', '/me/sos'))).toBe(true);
    expect(isSafetyRoute(req('POST', '/me/sos/cancel'))).toBe(true);
    expect(isSafetyRoute(req('POST', '/trips/abc123/sos'))).toBe(true);
    expect(isSafetyRoute(req('POST', '/trips/abc123/checkin'))).toBe(true);
    expect(isSafetyRoute(req('POST', '/trips/abc123/locations'))).toBe(true);
  });

  it('limits everything else', () => {
    expect(isSafetyRoute(req('GET', '/trips/abc123/locations'))).toBe(false);
    expect(isSafetyRoute(req('POST', '/trips'))).toBe(false);
    expect(isSafetyRoute(req('POST', '/auth/login'))).toBe(false);
    expect(isSafetyRoute(req('GET', '/notifications'))).toBe(false);
    expect(isSafetyRoute(req('POST', '/trips/abc/share-links'))).toBe(false);
  });

  it('keys signed-in requests by user and the rest by IP', () => {
    const token = jwt.sign({ sub: 'u1', type: 'access' }, env.JWT_SECRET, { expiresIn: 60 });
    expect(limiterKey({ headers: { authorization: `Bearer ${token}` }, ip: '1.2.3.4' })).toBe('user:u1');
    expect(limiterKey({ headers: {}, ip: '1.2.3.4' })).toBe('ip:1.2.3.4');
    expect(limiterKey({ headers: { authorization: 'Bearer nonsense' }, ip: '1.2.3.4' })).toBe('ip:1.2.3.4');
    const refreshLike = jwt.sign({ sub: 'u1', type: 'refresh' }, env.JWT_SECRET, { expiresIn: 60 });
    expect(limiterKey({ headers: { authorization: `Bearer ${refreshLike}` }, ip: '1.2.3.4' })).toBe('ip:1.2.3.4');
  });
});

describe('join_trip ack', () => {
  it('answers ok for the traveller, TOKEN_EXPIRED for an expired token, and an error for a bad share token', async () => {
    const { accessToken, user } = await signIn();
    await request(app).put('/me').set('Authorization', `Bearer ${accessToken}`).send({ safePin: '1357' });
    const circle = await request(app).post('/circles').set('Authorization', `Bearer ${accessToken}`).send({ name: 'Family' });
    const circleId = circle.body.circle.id as string;
    await request(app)
      .post(`/circles/${circleId}/contacts`)
      .set('Authorization', `Bearer ${accessToken}`)
      .send({ name: 'Mom', relationship: 'Mother', email: 'mom@example.com', phone: '+919800000001', role: 'watcher' });
    const trip = await request(app)
      .post('/trips')
      .set('Authorization', `Bearer ${accessToken}`)
      .send({
        circleIds: [circleId],
        destination: { lat: 12.97, lng: 77.59, label: 'Hostel' },
        expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
      });
    expect(trip.status).toBe(201);
    const tripId = trip.body.trip._id as string;

    const rooms: string[] = [];
    const socket = { join: (room: string) => rooms.push(room) };

    expect(await joinTrip(socket, { tripId, token: accessToken })).toEqual({ ok: true });
    expect(rooms).toEqual([`trip:${tripId}:owner`]);

    const expired = jwt.sign({ sub: user.id, type: 'access' }, env.JWT_SECRET, { expiresIn: -10 });
    expect(await joinTrip(socket, { tripId, token: expired })).toEqual({ ok: false, code: 'TOKEN_EXPIRED' });

    const bad = await joinTrip(socket, { shareToken: 'not-a-real-token' });
    expect(bad.ok).toBe(false);
    expect(rooms).toHaveLength(1);
  });
});
