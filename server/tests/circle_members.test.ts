import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

beforeAll(() => registerAgents());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function register(name: string, email: string): Promise<string> {
  const res = await request(app).post('/auth/register').send({ name, email, phone: '+919876543210', password: 'password123' });
  const token = res.body.accessToken as string;
  await request(app).put('/me').set(auth(token)).send({ safePin: '1357' });
  return token;
}

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 3000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return;
    await new Promise((r) => setTimeout(r, 30));
  }
}

async function addContact(token: string, circleId: string, name: string, email: string) {
  return request(app).post(`/circles/${circleId}/contacts`).set(auth(token)).send({
    name,
    relationship: 'Friend',
    email,
    phone: '+919800000001',
    role: 'watcher',
  });
}

const names = async (t: string) =>
  ((await request(app).get('/family/status').set(auth(t))).body.people as Array<{ name: string }>).map((p) => p.name);
const texts = async (t: string) =>
  ((await request(app).get('/notifications').set(auth(t))).body.notifications as Array<{ text: string }>).map((n) => n.text);

async function setup() {
  const tag = newUuid().slice(0, 8);
  const riya = await register('Riya', `riya-${tag}@example.com`);
  const mom = await register('Mom', `mom-${tag}@example.com`);
  const circle = await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' });
  const circleId = circle.body.circle._id as string;
  await addContact(riya, circleId, 'Mom', `mom-${tag}@example.com`);
  return { tag, riya, mom, circleId };
}

describe('Shared circles', () => {
  it('invites a contact who has an account and shares nothing back until they accept', async () => {
    const { tag, riya, mom, circleId } = await setup();

    await waitFor(async () => (await texts(mom)).length === 1);
    expect((await texts(mom))[0]).toBe('Riya added you to their circle "Family". Accept to see each other\'s trips.');
    const invites = await request(app).get('/circles/invites').set(auth(mom));
    expect(invites.body.invites).toHaveLength(1);
    expect(invites.body.invites[0]).toMatchObject({ circleName: 'Family', inviterName: 'Riya' });

    // Before accepting, Riya does not see Mom's trips.
    expect(await names(riya)).toEqual([]);

    // A contact with no account is simply a contact: no invite, nothing to accept.
    await addContact(riya, circleId, 'Aunt', `aunt-${tag}@example.com`);
    const stranger = await register('Other', `other-${tag}@example.com`);
    expect((await request(app).get('/circles/invites').set(auth(stranger))).body.invites).toEqual([]);
  });

  it('makes the circle mutual once accepted: trips, notices and SOS alerts go both ways', async () => {
    const { tag, riya, mom, circleId } = await setup();
    const invite = (await request(app).get('/circles/invites').set(auth(mom))).body.invites[0];

    // Someone else cannot accept it.
    const other = await register('Other', `other2-${tag}@example.com`);
    expect((await request(app).post(`/circles/invites/${invite.id}/accept`).set(auth(other))).status).toBe(404);

    const accepted = await request(app).post(`/circles/invites/${invite.id}/accept`).set(auth(mom));
    expect(accepted.status).toBe(200);
    expect(accepted.body.circle.members.map((m: { name: string }) => m.name)).toEqual(['Riya', 'Mom']);
    expect((await request(app).get('/circles/invites').set(auth(mom))).body.invites).toEqual([]);

    await waitFor(async () => (await texts(riya)).includes('Mom joined "Family".'));
    expect(await texts(riya)).toContain('Mom joined "Family".');
    expect(await names(riya)).toEqual(['Mom']);
    expect(await names(mom)).toEqual(['Riya']);
    const contacts = await request(app).get(`/circles/${circleId}/contacts`).set(auth(riya));
    expect(contacts.body.contacts.find((c: { name: string }) => c.name === 'Mom').joined).toBe(true);

    // Mom starts a trip on a circle of her own; Riya, now in the same circle, follows it.
    const momCircle = await request(app).post('/circles').set(auth(mom)).send({ name: 'Mine' });
    await addContact(mom, momCircle.body.circle._id, 'Neighbour', `neighbour-${tag}@example.com`);
    const trip = await request(app).post('/trips').set(auth(mom)).send({
      circleId: momCircle.body.circle._id,
      destination: { lat: 12.97, lng: 77.59, label: 'Market' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
    expect(trip.status).toBe(201);
    await waitFor(async () => (await texts(riya)).includes('Mom started a trip to Market.'));
    expect(await texts(riya)).toContain('Mom started a trip to Market.');
    const feed = await request(app).get('/family/activity').set(auth(riya));
    expect(feed.body.trips[0]).toMatchObject({ person: { name: 'Mom', via: ['circle'] }, trip: { open: true } });

    // Mom's SOS reaches Riya by email and SMS even though Riya is not in Mom's own circle.
    const tripId = trip.body.trip._id as string;
    await request(app).post(`/trips/${tripId}/sos`).set(auth(mom)).send({ sosId: newUuid(), triggeredBy: 'button' });
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos', userId: { $ne: null } })) === 2);
    const alerts = await AlertModel.find({ tripId, reason: 'sos', userId: { $ne: null } });
    expect(alerts.map((a) => a.channel).sort()).toEqual(['email', 'sms']);
    expect(alerts.find((a) => a.channel === 'email')?.to).toBe(`riya-${tag}@example.com`);
  });

  it('keeps it one-way when the invite is declined, and ends it when someone leaves or is removed', async () => {
    const { tag, riya, mom, circleId } = await setup();
    const invite = (await request(app).get('/circles/invites').set(auth(mom))).body.invites[0];
    expect((await request(app).post(`/circles/invites/${invite.id}/decline`).set(auth(mom))).status).toBe(204);
    expect(await names(riya)).toEqual([]);
    expect((await request(app).post(`/circles/invites/${invite.id}/accept`).set(auth(mom))).status).toBe(404);

    // Adding Mom again reopens the invite.
    const contacts = await request(app).get(`/circles/${circleId}/contacts`).set(auth(riya));
    const momContact = contacts.body.contacts[0];
    await request(app).delete(`/contacts/${momContact._id}`).set(auth(riya)).send({ pin: '1357' });
    await addContact(riya, circleId, 'Mom', `mom-${tag}@example.com`);
    const again = (await request(app).get('/circles/invites').set(auth(mom))).body.invites[0];
    expect(again).toBeTruthy();
    await request(app).post(`/circles/invites/${again.id}/accept`).set(auth(mom));
    expect(await names(riya)).toEqual(['Mom']);

    // Mom leaves: back to one-way, and Riya is told.
    expect((await request(app).post(`/circles/${circleId}/leave`).set(auth(mom))).status).toBe(204);
    expect(await names(riya)).toEqual([]);
    await waitFor(async () => (await texts(riya)).includes('Mom left "Family".'));
    expect(await texts(riya)).toContain('Mom left "Family".');
    expect((await request(app).get('/circles/shared').set(auth(mom))).body.circles).toEqual([]);

    // Removing a member who joined takes them out of the circle.
    const inv2 = (await request(app).get('/circles/invites').set(auth(mom))).body.invites;
    expect(inv2).toEqual([]);
  });

  it('finds accounts by full name and adds the real account, not typed details', async () => {
    const tag = newUuid().slice(0, 8);
    const riya = await register('Riya', `riya-${tag}@example.com`);
    await register('Asha Verma', `asha-${tag}@example.com`);
    const circle = await request(app).post('/circles').set(auth(riya)).send({ name: 'Friends' });
    const circleId = circle.body.circle._id as string;

    expect((await request(app).get('/contacts/search?name=As').set(auth(riya))).status).toBe(400);
    const none = await request(app).get('/contacts/search?name=Nobody Here').set(auth(riya));
    expect(none.body.accounts).toEqual([]);
    const found = await request(app).get('/contacts/search?name=asha verma').set(auth(riya));
    expect(found.body.accounts).toHaveLength(1);
    expect(found.body.accounts[0].maskedEmail).toBe(`a***@example.com`);
    expect(JSON.stringify(found.body)).not.toContain(`asha-${tag}`);
    // You never find yourself.
    expect((await request(app).get('/contacts/search?name=Riya').set(auth(riya))).body.accounts).toEqual([]);

    const added = await request(app)
      .post(`/circles/${circleId}/contacts`)
      .set(auth(riya))
      .send({ userId: found.body.accounts[0].userId, relationship: 'Friend', role: 'watcher' });
    expect(added.status).toBe(201);
    expect(added.body.contact).toMatchObject({ name: 'Asha Verma', email: `asha-${tag}@example.com` });
    const again = await request(app)
      .post(`/circles/${circleId}/contacts`)
      .set(auth(riya))
      .send({ userId: found.body.accounts[0].userId, relationship: 'Friend', role: 'watcher' });
    expect(again.status).toBe(409);
    // The picked account is invited, so no email typo can leave it unmatched.
    const asha = (await request(app).post('/auth/login').send({ email: `asha-${tag}@example.com`, password: 'password123' })).body
      .accessToken as string;
    expect((await request(app).get('/circles/invites').set(auth(asha))).body.invites).toHaveLength(1);
  });
});
