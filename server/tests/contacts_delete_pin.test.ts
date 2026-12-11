import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());

beforeAll(() => registerAgents());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function register(name: string, email: string): Promise<{ token: string; id: string }> {
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  return { token: res.body.accessToken as string, id: res.body.user.id as string };
}

/** Owner Riya with a circle holding Meera, an email-only person from her old contact list. */
async function setup(withPin = true) {
  const riya = await register('Riya', 'riya@example.com');
  if (withPin) {
    await request(app).put('/me').set(auth(riya.token)).send({ safePin: '1357', duressPin: '2468' });
  }
  const circleId = (await request(app).post('/circles').set(auth(riya.token)).send({ name: 'Family' })).body.circle.id as string;
  const meera = await request(app).post(`/circles/${circleId}/contacts`).set(auth(riya.token)).send({
    name: 'Meera',
    relationship: 'Aunt',
    email: 'meera@example.com',
    phone: '+919811112222',
  });
  return { riya, circleId, meeraId: meera.body.contact._id as string };
}

const del = (token: string, circleId: string, entryId: string, body?: object) => {
  const req = request(app).delete(`/circles/${circleId}/email-only/${entryId}`).set(auth(token));
  return body ? req.send(body) : req;
};
const stillThere = async (circleId: string, entryId: string) =>
  Boolean((await CircleModel.findById(circleId))?.emailOnly.some((e) => String(e._id) === entryId));

describe('Removing an email-only person needs the safe PIN', () => {
  it('rejects a missing or malformed PIN', async () => {
    const { riya, circleId, meeraId } = await setup();
    expect((await del(riya.token, circleId, meeraId)).status).toBe(400);
    expect((await del(riya.token, circleId, meeraId, { pin: '12' })).status).toBe(400);
    expect(await stillThere(circleId, meeraId)).toBe(true);
  });

  it('returns 409 PIN_NOT_SET when no safe PIN exists', async () => {
    const { riya, circleId, meeraId } = await setup(false);
    const res = await del(riya.token, circleId, meeraId, { pin: '1357' });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('PIN_NOT_SET');
    expect(await stillThere(circleId, meeraId)).toBe(true);
  });

  it('returns 403 INVALID_PIN with attempts left, then 429 PIN_LOCKED', async () => {
    const { riya, circleId, meeraId } = await setup();
    const wrong = await del(riya.token, circleId, meeraId, { pin: '0000' });
    expect(wrong.status).toBe(403);
    expect(wrong.body.error.code).toBe('INVALID_PIN');

    for (let i = 0; i < 3; i++) await del(riya.token, circleId, meeraId, { pin: '0000' });
    const fifth = await del(riya.token, circleId, meeraId, { pin: '0000' });
    expect(fifth.status).toBe(429);
    expect(fifth.body.error.code).toBe('PIN_LOCKED');

    // Even the right PIN is refused while locked.
    expect((await del(riya.token, circleId, meeraId, { pin: '1357' })).status).toBe(429);
    expect(await stillThere(circleId, meeraId)).toBe(true);
  });

  it('removes with the safe PIN', async () => {
    const { riya, circleId, meeraId } = await setup();
    expect((await del(riya.token, circleId, meeraId, { pin: '1357' })).status).toBe(204);
    expect(await stillThere(circleId, meeraId)).toBe(false);
  });

  it('with the duress PIN returns 204 but keeps the person', async () => {
    const { riya, circleId, meeraId } = await setup();
    expect((await del(riya.token, circleId, meeraId, { pin: '2468' })).status).toBe(204);
    expect(await stillThere(circleId, meeraId)).toBe(true);
  });

  it('someone outside the circle cannot remove them, even with their own PIN', async () => {
    const { circleId, meeraId } = await setup();
    const other = await register('Other', 'other@example.com');
    await request(app).put('/me').set(auth(other.token)).send({ safePin: '9999' });
    expect((await del(other.token, circleId, meeraId, { pin: '9999' })).status).toBe(404);
    expect(await stillThere(circleId, meeraId)).toBe(true);
  });

  it('only the owner sees email-only people', async () => {
    const { riya, circleId } = await setup();
    const code = (await request(app).get('/circles').set(auth(riya.token))).body.circles[0].code;
    const mom = await register('Mom', 'mom@example.com');
    await request(app).post('/circles/join').set(auth(mom.token)).send({ code });
    const momView = (await request(app).get('/circles').set(auth(mom.token))).body.circles[0];
    expect(momView.id).toBe(circleId);
    expect(momView.emailOnly).toBeUndefined();
    const riyaView = (await request(app).get('/circles').set(auth(riya.token))).body.circles[0];
    expect(riyaView.emailOnly).toEqual([expect.objectContaining({ name: 'Meera', relationship: 'Aunt' })]);
  });
});
