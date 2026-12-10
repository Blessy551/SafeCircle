import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { ContactModel } from '../src/modules/contacts/contacts.model.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

beforeAll(() => registerAgents());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function register(name: string, email: string): Promise<{ token: string; id: string }> {
  const res = await request(app).post('/auth/register').send({
    name,
    email,
    phone: '+919876543210',
    password: 'password123',
  });
  return { token: res.body.accessToken as string, id: res.body.user.id as string };
}

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 3000): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return true;
    await new Promise((r) => setTimeout(r, 30));
  }
  return false;
}

/** Owner Riya with a circle holding Meera and Mom (Mom has an account). */
async function setup(withPin = true) {
  const riya = await register('Riya', 'riya@example.com');
  const mom = await register('Mom', 'mom@example.com');
  if (withPin) {
    await request(app).put('/me').set(auth(riya.token)).send({ safePin: '1357', duressPin: '2468' });
  }
  const circle = await request(app).post('/circles').set(auth(riya.token)).send({ name: 'Family' });
  const circleId = circle.body.circle._id as string;
  const add = async (name: string, email: string) => {
    const res = await request(app).post(`/circles/${circleId}/contacts`).set(auth(riya.token)).send({
      name,
      relationship: 'Family',
      email,
      phone: '+919811112222',
      role: 'watcher',
    });
    return res.body.contact._id as string;
  };
  const meeraId = await add('Meera', 'meera@example.com');
  await add('Mom', 'mom@example.com');
  return { riya, mom, meeraId };
}

const del = (token: string, contactId: string, body?: object) => {
  const req = request(app).delete(`/contacts/${contactId}`).set(auth(token));
  return body ? req.send(body) : req;
};

describe('Removing a circle contact needs the safe PIN', () => {
  it('rejects a missing or malformed PIN', async () => {
    const { riya, meeraId } = await setup();
    expect((await del(riya.token, meeraId)).status).toBe(400);
    expect((await del(riya.token, meeraId, { pin: '12' })).status).toBe(400);
    expect(await ContactModel.exists({ _id: meeraId })).toBeTruthy();
  });

  it('returns 409 PIN_NOT_SET when no safe PIN exists', async () => {
    const { riya, meeraId } = await setup(false);
    const res = await del(riya.token, meeraId, { pin: '1357' });
    expect(res.status).toBe(409);
    expect(res.body.error.code).toBe('PIN_NOT_SET');
    expect(await ContactModel.exists({ _id: meeraId })).toBeTruthy();
  });

  it('returns 403 INVALID_PIN with attempts left, then 429 PIN_LOCKED', async () => {
    const { riya, meeraId } = await setup();
    const wrong = await del(riya.token, meeraId, { pin: '0000' });
    expect(wrong.status).toBe(403);
    expect(wrong.body.error.code).toBe('INVALID_PIN');
    expect(wrong.body.error.message).toContain('4 attempts left');

    for (let i = 0; i < 3; i++) await del(riya.token, meeraId, { pin: '0000' });
    const fifth = await del(riya.token, meeraId, { pin: '0000' });
    expect(fifth.status).toBe(429);
    expect(fifth.body.error.code).toBe('PIN_LOCKED');

    // Even the right PIN is refused while locked.
    const locked = await del(riya.token, meeraId, { pin: '1357' });
    expect(locked.status).toBe(429);
    expect(await ContactModel.exists({ _id: meeraId })).toBeTruthy();
  });

  it('deletes with the safe PIN and notifies the owner and remaining circle members', async () => {
    const { riya, mom, meeraId } = await setup();
    const res = await del(riya.token, meeraId, { pin: '1357' });
    expect(res.status).toBe(204);
    expect(await ContactModel.exists({ _id: meeraId })).toBeFalsy();

    const text = "Meera was removed from Riya's circle.";
    expect(
      await waitFor(async () => (await NotificationModel.countDocuments({ kind: 'contact_removed' })) === 2),
    ).toBe(true);
    for (const user of [riya, mom]) {
      const list = await request(app).get('/notifications').set(auth(user.token));
      // Mom also has the invite she got when she was added to the circle.
      const removed = list.body.notifications.filter((n: { kind: string }) => n.kind === 'contact_removed');
      expect(removed).toEqual([
        expect.objectContaining({ kind: 'contact_removed', text, tripId: null, read: false }),
      ]);
    }
  });

  it('with the duress PIN returns 204 but keeps the contact and sends no notice', async () => {
    const { riya, meeraId } = await setup();
    const res = await del(riya.token, meeraId, { pin: '2468' });
    expect(res.status).toBe(204);
    await new Promise((r) => setTimeout(r, 100));
    expect(await ContactModel.exists({ _id: meeraId })).toBeTruthy();
    expect(await NotificationModel.countDocuments({ kind: 'contact_removed' })).toBe(0);
  });

  it('another user cannot delete the contact, even with their own PIN', async () => {
    const { meeraId } = await setup();
    const other = await register('Other', 'other@example.com');
    await request(app).put('/me').set(auth(other.token)).send({ safePin: '9999' });
    const res = await del(other.token, meeraId, { pin: '9999' });
    expect(res.status).toBe(404);
    expect(await ContactModel.exists({ _id: meeraId })).toBeTruthy();
  });
});
