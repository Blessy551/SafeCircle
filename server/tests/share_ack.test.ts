import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { ResponderAckModel } from '../src/modules/share/responderAck.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 3000): Promise<boolean> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return true;
    await new Promise((r) => setTimeout(r, 30));
  }
  return false;
}

/** Riya starts a trip shared with Mom (watcher) and Bhai (responder), PIN 4321. */
async function startTrip() {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: 'riya@example.com',
    phone: '+919876543210',
    password: 'password123',
  });
  const token = reg.body.accessToken as string;
  // Starting a trip needs a safe PIN.
  await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357' });
  const circle = await request(app).post('/circles').set(auth(token)).send({ name: 'Family' });
  const circleId = circle.body.circle.id as string;
  for (const [name, email, role] of [
    ['Mom', 'mom@example.com', 'watcher'],
    ['Bhai', 'bhai@example.com', 'responder'],
  ]) {
    await request(app).post(`/circles/${circleId}/contacts`).set(auth(token)).send({
      name,
      relationship: 'Family',
      email,
      phone: '+919811112222',
      role,
    });
  }
  const res = await request(app)
    .post('/trips')
    .set(auth(token))
    .send({
      circleIds: [circleId],
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
      pin: '4321',
    });
  expect(res.status).toBe(201);
  const links = res.body.shareLinks as Array<{ role: string; token: string; contactId: string }>;
  return {
    token,
    tripId: res.body.trip._id as string,
    watcher: links.find((l) => l.role === 'watcher')!,
    responder: links.find((l) => l.contactName === 'Bhai')!,
  };
}

const ack = (shareToken: string, pin = '4321') =>
  request(app).post(`/share/${shareToken}/ack`).set('x-share-pin', pin);

describe('I am on my way', () => {
  it('lets a watcher confirm, and tells the trip owner in the app', async () => {
    const { token, tripId, watcher } = await startTrip();
    const res = await ack(watcher.token);
    expect(res.status).toBe(201);
    expect(res.body.ack.contactName).toBe('Mom');

    expect(
      await waitFor(async () => (await NotificationModel.countDocuments({ kind: 'on_the_way' })) === 1),
    ).toBe(true);
    const list = await request(app).get('/notifications').set(auth(token));
    expect(list.body.notifications).toEqual([
      expect.objectContaining({ kind: 'on_the_way', text: 'Mom is on the way.', tripId, read: false }),
    ]);
  });

  it('still needs the share PIN', async () => {
    const { watcher } = await startTrip();
    expect((await ack(watcher.token, '0000')).status).toBe(401);
    expect(await ResponderAckModel.countDocuments({})).toBe(0);
  });

  it('is idempotent: tapping again keeps one ack and one notice per contact', async () => {
    const { tripId, watcher, responder } = await startTrip();
    expect((await ack(watcher.token)).status).toBe(201);
    expect((await ack(watcher.token)).status).toBe(201);
    expect((await ack(responder.token)).status).toBe(201);

    expect(
      await waitFor(async () => (await NotificationModel.countDocuments({ kind: 'on_the_way' })) === 2),
    ).toBe(true);
    // Give any late handler a moment, then check nothing was duplicated.
    await new Promise((r) => setTimeout(r, 100));
    expect(await ResponderAckModel.countDocuments({ tripId })).toBe(2);
    expect(await NotificationModel.countDocuments({ kind: 'on_the_way', tripId })).toBe(2);
    expect(
      await NotificationModel.countDocuments({ kind: 'on_the_way', contactId: watcher.contactId }),
    ).toBe(1);
  });
});

const respond = (shareToken: string, body: object, pin = '4321') =>
  request(app).post(`/share/${shareToken}/respond`).set('x-share-pin', pin).send(body);

describe('Checking on them / reached them', () => {
  it('works for a watcher and a responder, shows in the share view and tells the owner', async () => {
    const { token, tripId, watcher, responder } = await startTrip();

    const checking = await respond(watcher.token, { action: 'checking' });
    expect(checking.status).toBe(201);
    expect(checking.body.ack).toMatchObject({ contactName: 'Mom', kind: 'checking' });
    const reached = await respond(responder.token, { action: 'reached' });
    expect(reached.status).toBe(201);
    expect(reached.body.ack).toMatchObject({ contactName: 'Bhai', kind: 'reached' });

    const view = await request(app).get(`/share/${watcher.token}`).set('x-share-pin', '4321');
    expect(view.body.acks).toEqual(
      expect.arrayContaining([
        expect.objectContaining({ contactName: 'Mom', kind: 'checking' }),
        expect.objectContaining({ contactName: 'Bhai', kind: 'reached' }),
      ]),
    );

    expect(
      await waitFor(
        async () => (await NotificationModel.countDocuments({ tripId, kind: { $in: ['contact_checking', 'contact_reached'] } })) === 2,
      ),
    ).toBe(true);
    const list = await request(app).get('/notifications').set(auth(token));
    const texts = list.body.notifications.map((n: { text: string }) => n.text);
    expect(texts).toEqual(expect.arrayContaining(['Mom is checking on you.', 'Bhai has reached you.']));
  });

  it('keeps one latest response per contact, and the old ack still reads as on_my_way', async () => {
    const { tripId, watcher } = await startTrip();
    await ack(watcher.token);
    let view = await request(app).get(`/share/${watcher.token}`).set('x-share-pin', '4321');
    expect(view.body.acks).toEqual([expect.objectContaining({ contactName: 'Mom', kind: 'on_my_way' })]);

    await respond(watcher.token, { action: 'checking' });
    await respond(watcher.token, { action: 'checking' });
    view = await request(app).get(`/share/${watcher.token}`).set('x-share-pin', '4321');
    expect(view.body.acks).toEqual([expect.objectContaining({ contactName: 'Mom', kind: 'checking' })]);
    expect(await ResponderAckModel.countDocuments({ tripId })).toBe(1);
    expect(await waitFor(async () => (await NotificationModel.countDocuments({ kind: 'contact_checking' })) === 1)).toBe(true);
  });

  it('rejects an invalid action with 400', async () => {
    const { watcher } = await startTrip();
    expect((await respond(watcher.token, { action: 'arrived' })).status).toBe(400);
    expect((await respond(watcher.token, {})).status).toBe(400);
    expect(await ResponderAckModel.countDocuments({})).toBe(0);
  });

  it('needs the share PIN, and refuses revoked and expired links', async () => {
    const { token, tripId, watcher, responder } = await startTrip();
    expect((await respond(watcher.token, { action: 'checking' }, '0000')).status).toBe(401);

    await request(app).delete(`/trips/${tripId}/share-links/${responder.contactId}`).set(auth(token)).send({ pin: '1357' });
    const revoked = await respond(responder.token, { action: 'checking' });
    expect(revoked.status).toBe(410);
    expect(revoked.body.error.code).toBe('LINK_REVOKED');

    await request(app).post(`/trips/${tripId}/cancel`).set(auth(token)).send({ pin: '1357' });
    const expired = await respond(watcher.token, { action: 'reached' });
    expect(expired.status).toBe(410);
    expect(expired.body.error.code).toBe('LINK_EXPIRED');
    expect(await ResponderAckModel.countDocuments({})).toBe(0);
  });
});
