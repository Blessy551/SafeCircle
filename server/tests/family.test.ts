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

async function register(name: string, email: string): Promise<string> {
  const res = await request(app).post('/auth/register').send({
    name,
    email,
    phone: '+919876543210',
    password: 'password123',
  });
  const token = res.body.accessToken as string;
  // Starting a trip needs a safe PIN.
  await request(app).put('/me').set({ Authorization: `Bearer ${token}` }).send({ safePin: '1357' });
  return token;
}

async function waitFor(fn: () => Promise<boolean>, timeoutMs = 3000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (await fn()) return;
    await new Promise((r) => setTimeout(r, 30));
  }
}

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

describe('Family status and notifications', () => {
  it('links people by circle email and by family code, and notifies all of them on trip start', async () => {
    const tag = newUuid().slice(0, 8);
    const riya = await register('Riya', `riya-${tag}@example.com`);
    const mom = await register('Mom', `mom-${tag}@example.com`);
    const bhai = await register('Bhai', `bhai-${tag}@example.com`);
    const stranger = await register('Stranger', `x-${tag}@example.com`);

    // Mom is in Riya's circle by email.
    const circle = await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' });
    const circleId = circle.body.circle._id as string;
    await request(app).post(`/circles/${circleId}/contacts`).set(auth(riya)).send({
      name: 'Mom',
      relationship: 'Mother',
      email: `mom-${tag}@example.com`,
      phone: '+919800000001',
      role: 'watcher',
    });

    // Bhai joins Riya's family group with the code.
    const group = await request(app).post('/family/groups').set(auth(riya)).send({ name: 'Home' });
    expect(group.status).toBe(201);
    const join = await request(app).post('/family/groups/join').set(auth(bhai)).send({ code: group.body.group.code.toLowerCase() });
    expect(join.status).toBe(200);
    expect(join.body.group.members).toHaveLength(2);
    expect((await request(app).post('/family/groups/join').set(auth(bhai)).send({ code: 'NOPE99' })).status).toBe(404);

    const trip = await request(app).post('/trips').set(auth(riya)).send({
      circleId,
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
    expect(trip.status).toBe(201);
    const tripId = trip.body.trip._id as string;

    // Email and SMS with the live link go to the circle contact.
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'trip_started' })) === 2);
    const alerts = await AlertModel.find({ tripId, reason: 'trip_started' });
    expect(alerts.map((a) => a.channel).sort()).toEqual(['email', 'sms']);
    expect(alerts[0].body).toContain('/t/');

    // Both Mom (circle) and Bhai (family) get an in-app notice.
    for (const t of [mom, bhai]) {
      await waitFor(async () => (await request(app).get('/notifications').set(auth(t))).body.unread === 1);
      const n = await request(app).get('/notifications').set(auth(t));
      expect(n.body.notifications[0].text).toBe('Riya started a trip to Library.');
    }
    await request(app).post('/notifications/read').set(auth(mom));
    expect((await request(app).get('/notifications').set(auth(mom))).body.unread).toBe(0);

    // Status cards.
    const momStatus = await request(app).get('/family/status').set(auth(mom));
    expect(momStatus.body.people).toHaveLength(1);
    expect(momStatus.body.people[0]).toMatchObject({ name: 'Riya', via: ['circle'], trip: { status: 'active', open: true } });
    const bhaiStatus = await request(app).get('/family/status').set(auth(bhai));
    expect(bhaiStatus.body.people[0]).toMatchObject({ name: 'Riya', via: ['family'] });
    // Family groups are both ways; a circle is not.
    const riyaStatus = await request(app).get('/family/status').set(auth(riya));
    expect(riyaStatus.body.people.map((p: { name: string }) => p.name)).toEqual(['Bhai']);

    // Live map data for followers only.
    const riyaId = momStatus.body.people[0].userId as string;
    const view = await request(app).get(`/family/people/${riyaId}/trip`).set(auth(mom));
    expect(view.status).toBe(200);
    expect(view.body.trip.destination.label).toBe('Library');
    expect((await request(app).get(`/family/people/${riyaId}/trip`).set(auth(stranger))).status).toBe(404);
    expect((await request(app).get('/family/status').set(auth(stranger))).body.people).toHaveLength(0);

    // SOS reaches followers too, and is listed first.
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: newUuid() });
    await waitFor(async () => (await request(app).get('/notifications').set(auth(mom))).body.unread === 1);
    const sos = await request(app).get('/notifications').set(auth(mom));
    expect(sos.body.notifications[0].text).toBe('Riya pressed SOS. Call them now.');

    // Leaving the group stops Bhai from following.
    await request(app).delete(`/family/groups/${group.body.group.id}/members/me`).set(auth(bhai));
    expect((await request(app).get('/family/status').set(auth(bhai))).body.people).toHaveLength(0);
  });

  it('demo parent and brother follow Ananya through circle and family', async () => {
    const parent = (await request(app).post('/demo/login').send({ persona: 'parent' })).body.accessToken as string;
    const brother = (await request(app).post('/demo/login').send({ persona: 'brother' })).body.accessToken as string;
    await request(app).post('/demo/scenarios/normal_trip').set(auth(parent));
    for (const t of [parent, brother]) {
      const s = await request(app).get('/family/status').set(auth(t));
      const ananya = s.body.people.find((p: { name: string }) => p.name === 'Ananya Rao');
      expect(ananya.trip.open).toBe(true);
    }
    const groups = await request(app).get('/family/groups').set(auth(brother));
    expect(groups.body.groups[0].code).toBe('RAOFAM');
  });
});

describe('SOS with no trip running', () => {
  it('opens an emergency trip, alerts the circle once, and refuses when nobody is in the circle', async () => {
    const tag = newUuid().slice(0, 8);
    const lonely = await register('Lonely', `lonely-${tag}@example.com`);
    const none = await request(app).post('/me/sos').set(auth(lonely)).send({ sosId: newUuid() });
    expect(none.status).toBe(400);
    expect(none.body.error.code).toBe('NO_CONTACTS');

    const riya = await register('Riya', `riya2-${tag}@example.com`);
    const circle = await request(app).post('/circles').set(auth(riya)).send({ name: 'Family' });
    await request(app).post(`/circles/${circle.body.circle._id}/contacts`).set(auth(riya)).send({
      name: 'Mom',
      relationship: 'Mother',
      email: `mom2-${tag}@example.com`,
      phone: '+919800000001',
      role: 'watcher',
    });

    const sosId = newUuid();
    const body = { sosId, triggeredBy: 'quiet', location: { lat: 12.93, lng: 77.62 } };
    const first = await request(app).post('/me/sos').set(auth(riya)).send(body);
    expect(first.status).toBe(201);
    expect(first.body.trip.status).toBe('sos');
    const retry = await request(app).post('/me/sos').set(auth(riya)).send(body);
    expect(retry.status).toBe(200);
    expect(retry.body.trip._id).toBe(first.body.trip._id);

    const tripId = first.body.trip._id as string;
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 2);
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos' })).toBe(2);
    // No confusing "started a trip" message for an emergency trip.
    expect(await AlertModel.countDocuments({ tripId, reason: 'trip_started' })).toBe(0);
  });
});
