import { TripModel } from '../src/modules/trips/trips.model.js';
import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

beforeAll(() => registerAgents());

async function register(name: string, email: string): Promise<string> {
  const res = await registerUser(app, {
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

/** Creates a circle as `owner` and lets each of `joiners` join it with the code. */
async function circleWith(owner: string, name: string, ...joiners: string[]) {
  const circle = (await request(app).post('/circles').set(auth(owner)).send({ name })).body.circle;
  for (const t of joiners) {
    expect((await request(app).post('/circles/join').set(auth(t)).send({ code: circle.code })).status).toBe(200);
  }
  return circle as { id: string; code: string };
}

describe('Family status and notifications', () => {
  it('reports a two-minute contact gap only to followers, without SOS, and clears it on recovery', async () => {
    const owner = await register('Riya', 'owner-gap@example.com');
    const viewer = await register('Mom', 'viewer-gap@example.com');
    const { id } = await circleWith(owner, 'Family', viewer);
    const start = await request(app).post('/trips').set(auth(owner)).send({
      circleIds: [id], destination: { lat: 12, lng: 77, label: 'Home' },
      expectedArrival: new Date(Date.now() + 1800000).toISOString(),
    }).expect(201);
    const tripId = start.body.trip._id;
    const notices = async (token: string) => (await request(app).get('/notifications').set(auth(token)))
      .body.notifications.filter((n: {kind: string}) => n.kind === 'connection_lost');
    const gap = (ms: number) => TripModel.updateOne({ _id: tripId }, { lastContactAt: new Date(Date.now() - ms) });
    await gap(90000);
    expect(await notices(viewer)).toHaveLength(0);
    await gap(120000);
    const first = await notices(viewer);
    expect(first).toHaveLength(1);
    expect(first[0].text).not.toContain('SOS');
    expect(await notices(owner)).toHaveLength(0);
    await request(app).post('/notifications/read').set(auth(viewer));
    expect(await notices(viewer)).toMatchObject([{ id: first[0].id, read: true }]);
    await request(app).post(`/trips/${tripId}/heartbeat`).set(auth(viewer)).expect(404);
    await request(app).post(`/trips/${tripId}/heartbeat`).set(auth(owner)).expect(200, { status: 'active' });
    expect(await notices(viewer)).toHaveLength(0);
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos' })).toBe(0);
    const beat = (body: object) => request(app).post(`/trips/${tripId}/heartbeat`).set(auth(owner)).send(body).expect(200);
    await beat({ locationOff: true });
    const off = await notices(viewer);
    await beat({ locationOff: true });
    await beat({}); // An app version that does not say.
    expect(off[0].text).toContain('Location is off');
    expect(await notices(viewer)).toEqual(off);
    expect((await request(app).get('/family/status').set(auth(viewer))).body.people[0].trip.locationOff).toBe(true);
    await beat({ locationOff: false });
    expect(await notices(viewer)).toHaveLength(0);
    await gap(121000);
    await request(app).post(`/trips/${tripId}/sos`).set(auth(owner)).send({ sosId: newUuid() }).expect(201);
    expect(await notices(viewer)).toHaveLength(0);
  });

  it('shows a trip only to the circles it was shared with, until an SOS shares it with all', async () => {
    const tag = newUuid().slice(0, 8);
    const riya = await register('Riya', `riya-${tag}@example.com`);
    const mom = await register('Mom', `mom-${tag}@example.com`);
    const bhai = await register('Bhai', `bhai-${tag}@example.com`);
    const stranger = await register('Stranger', `x-${tag}@example.com`);

    // Mom joins Riya's circle the trip is shared with; Bhai joins another of Riya's circles.
    const { id: circleId } = await circleWith(riya, 'Family', mom);
    const home = await circleWith(riya, 'Home');
    const join = await request(app).post('/circles/join').set(auth(bhai)).send({ code: home.code.toLowerCase() });
    expect(join.status).toBe(200);
    expect(join.body.circle.members).toHaveLength(2);
    expect((await request(app).post('/circles/join').set(auth(bhai)).send({ code: 'NOPE99' })).status).toBe(404);

    const trip = await request(app).post('/trips').set(auth(riya)).send({
      circleIds: [circleId],
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
    expect(trip.status).toBe(201);
    const tripId = trip.body.trip._id as string;

    // Email and SMS with the live link go to Mom, who is in the trip's circle.
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'trip_started' })) === 2);
    const alerts = await AlertModel.find({ tripId, reason: 'trip_started' });
    expect(alerts.map((a) => a.channel).sort()).toEqual(['email', 'sms']);
    expect(alerts[0].body).toContain('/t/');

    // Mom gets an in-app notice. Bhai is not in the trip's circle and hears nothing.
    await waitFor(async () => (await request(app).get('/notifications').set(auth(mom))).body.unread === 1);
    const n = await request(app).get('/notifications').set(auth(mom));
    expect(n.body.notifications[0].text).toBe('Riya started a trip to Library.');
    expect((await request(app).get('/notifications').set(auth(bhai))).body.unread).toBe(0);
    await request(app).post('/notifications/read').set(auth(mom));
    expect((await request(app).get('/notifications').set(auth(mom))).body.unread).toBe(0);

    // Status cards.
    const momStatus = await request(app).get('/family/status').set(auth(mom));
    expect(momStatus.body.people).toHaveLength(1);
    expect(momStatus.body.people[0]).toMatchObject({ name: 'Riya', via: ['circle'], trip: { status: 'active', open: true } });
    // Bhai still has Riya in his directory, with no trip: not its destination, not where she is.
    const bhaiStatus = await request(app).get('/family/status').set(auth(bhai));
    expect(bhaiStatus.body.people[0]).toMatchObject({ name: 'Riya', via: ['circle'], trip: null });
    const bhaiView = await request(app).get(`/family/people/${bhaiStatus.body.people[0].userId}/trip`).set(auth(bhai));
    expect(bhaiView.body).toMatchObject({ trip: null, path: [] });
    expect(JSON.stringify(bhaiView.body)).not.toContain('Library');
    expect((await request(app).get('/family/activity').set(auth(bhai))).body.trips).toEqual([]);
    expect(
      (await request(app).post(`/family/people/${bhaiStatus.body.people[0].userId}/respond`).set(auth(bhai)).send({ action: 'on_my_way' })).status,
    ).toBe(409);
    // Circles go both ways, like a family.
    const riyaStatus = await request(app).get('/family/status').set(auth(riya));
    expect(riyaStatus.body.people.map((p: { name: string }) => p.name)).toEqual(['Bhai', 'Mom']);

    // Live map data for followers only.
    const riyaId = momStatus.body.people[0].userId as string;
    const view = await request(app).get(`/family/people/${riyaId}/trip`).set(auth(mom));
    expect(view.status).toBe(200);
    expect(view.body.trip.destination.label).toBe('Library');
    expect((await request(app).get(`/family/people/${riyaId}/trip`).set(auth(stranger))).status).toBe(404);
    expect((await request(app).get('/family/status').set(auth(stranger))).body.people).toHaveLength(0);

    // SOS reaches everyone in every one of her circles, Bhai included.
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: newUuid() });
    for (const t of [mom, bhai]) {
      await waitFor(async () => (await request(app).get('/notifications').set(auth(t))).body.unread === 1);
      const sos = await request(app).get('/notifications').set(auth(t));
      expect(sos.body.notifications[0].text).toBe('Riya pressed SOS. Call them now.');
    }
    expect((await request(app).get('/family/status').set(auth(bhai))).body.people[0].trip).toMatchObject({ status: 'sos' });
    // With no duress Riya sees it too: the trip now goes to both of her circles.
    expect((await request(app).get(`/trips/${tripId}`).set(auth(riya))).body.trip.circleIds).toHaveLength(2);

    // Leaving the circle stops Bhai from following.
    expect((await request(app).post(`/circles/${home.id}/leave`).set(auth(bhai)).send({ pin: '1357' })).status).toBe(204);
    expect((await request(app).get('/family/status').set(auth(bhai))).body.people).toHaveLength(0);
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
    const mom = await register('Mom', `mom2-${tag}@example.com`);
    // A circle with only Riya in it reaches nobody either.
    await circleWith(riya, 'Empty');
    expect((await request(app).post('/me/sos').set(auth(riya)).send({ sosId: newUuid() })).body.error.code).toBe('NO_CONTACTS');
    await circleWith(riya, 'Family', mom);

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

describe('SOS response, family alerts and trip activity', () => {
  async function setup() {
    const tag = newUuid().slice(0, 8);
    const riya = await register('Riya', `riya3-${tag}@example.com`);
    const mom = await register('Mom', `mom3-${tag}@example.com`);
    const bhai = await register('Bhai', `bhai3-${tag}@example.com`);
    const stranger = await register('Stranger', `x3-${tag}@example.com`);
    const { id: circleId } = await circleWith(riya, 'Family', mom);
    // Bhai is only in another of Riya's circles, not the one the trip is shared with.
    await circleWith(riya, 'Home', bhai);
    const trip = await request(app).post('/trips').set(auth(riya)).send({
      circleIds: [circleId],
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
    const tripId = trip.body.trip._id as string;
    const riyaId = (await request(app).get('/family/status').set(auth(mom))).body.people[0].userId as string;
    return { tag, riya, mom, bhai, stranger, tripId, riyaId };
  }

  it('removes resolved SOS prompts and ignores delivery retries after arrival', async () => {
    const { riya, mom, tripId } = await setup();
    const body = { sosId: newUuid() };
    const notices = async () => (await request(app).get('/notifications').set(auth(mom))).body.notifications;
    await request(app).post('/me/sos').set(auth(riya)).send(body).expect(201);
    await waitFor(async () => (await notices()).some((n: { kind: string }) => n.kind === 'sos'));
    expect(await notices()).toContainEqual(expect.objectContaining({ kind: 'sos' }));
    await request(app).post('/trips/' + tripId + '/arrive').set(auth(riya)).send({ pin: '1357' }).expect(200);
    const replay = await request(app).post('/me/sos').set(auth(riya)).send(body).expect(200);
    expect(replay.body.trip.status).toBe('arrived');
    expect(await notices()).not.toContainEqual(expect.objectContaining({ kind: 'sos' }));
  });

  it('sends SOS to members of her other circles with their own links, once per person', async () => {
    const { tag, riya, tripId } = await setup();
    await request(app)
      .post(`/trips/${tripId}/sos`)
      .set(auth(riya))
      .send({ sosId: newUuid(), triggeredBy: 'button', location: { lat: 12.9, lng: 77.6 } });

    // The SOS widens the trip to her Home circle too, so Bhai gets email and SMS with his own live link.
    await waitFor(async () => (await AlertModel.countDocuments({ tripId, reason: 'sos' })) === 4);
    const bhaiEmail = await AlertModel.findOne({ tripId, reason: 'sos', channel: 'email', to: `bhai3-${tag}@example.com` });
    expect(bhaiEmail?.body).toContain('/t/');
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos', channel: 'sms', userId: bhaiEmail?.userId })).toBe(1);
    // Mom is in the trip's circle and gets exactly one email, not one per circle.
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos', channel: 'email', to: `mom3-${tag}@example.com` })).toBe(1);
    expect((await AlertModel.find({ tripId, reason: 'sos' })).map((a) => a.channel).sort()).toEqual(['email', 'email', 'sms', 'sms']);
  });

  it('shows the SOS position to followers before any tracked point exists', async () => {
    const { riya, mom, tripId } = await setup();
    await request(app)
      .post(`/trips/${tripId}/sos`)
      .set(auth(riya))
      .send({ sosId: newUuid(), triggeredBy: 'button', location: { lat: 12.9, lng: 77.6 } });
    const status = await request(app).get('/family/status').set(auth(mom));
    expect(status.body.people[0].trip.lastLocation).toMatchObject({ lat: 12.9, lng: 77.6 });
  });

  it('lets a follower respond, tells the traveller and the rest of the family, and stops once the trip ends', async () => {
    const { riya, mom, bhai, stranger, tripId, riyaId } = await setup();
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: newUuid(), triggeredBy: 'button' });

    const respond = (t: string, action: string) =>
      request(app).post(`/family/people/${riyaId}/respond`).set(auth(t)).send({ action });
    expect((await respond(mom, 'nonsense')).status).toBe(400);
    expect((await respond(stranger, 'on_my_way')).status).toBe(404);

    const ok = await respond(mom, 'on_my_way');
    expect(ok.status).toBe(201);
    expect(ok.body.response).toMatchObject({ name: 'Mom', kind: 'on_my_way', isYou: true });

    const texts = async (t: string) =>
      (await request(app).get('/notifications').set(auth(t))).body.notifications.map((n: { text: string }) => n.text);
    await waitFor(async () => (await texts(riya)).includes('Mom is on the way.'));
    expect(await texts(riya)).toContain('Mom is on the way.');
    await waitFor(async () => (await texts(bhai)).includes('Mom is on the way to Riya.'));
    expect(await texts(bhai)).toContain('Mom is on the way to Riya.');
    // The responder is not told about her own response.
    expect(await texts(mom)).not.toContain('Mom is on the way to Riya.');

    // Everyone who follows Riya sees who is helping.
    const view = await request(app).get(`/family/people/${riyaId}/trip`).set(auth(bhai));
    expect(view.body.responses[0]).toMatchObject({ name: 'Mom', kind: 'on_my_way', isYou: false });

    // A second answer replaces the first; there is still one entry for Mom.
    await respond(mom, 'reached');
    const again = await request(app).get(`/family/people/${riyaId}/trip`).set(auth(mom));
    expect(again.body.responses).toHaveLength(1);
    expect(again.body.responses[0]).toMatchObject({ kind: 'reached', isYou: true });

    await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya)).send({ pin: '1357' });
    expect((await respond(mom, 'on_my_way')).status).toBe(409);
  });

  it('lists trip activity for followers, newest first, and nothing for strangers', async () => {
    const { riya, mom, stranger, tripId, riyaId } = await setup();
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya)).send({ sosId: newUuid(), triggeredBy: 'button' });
    await request(app).post(`/family/people/${riyaId}/respond`).set(auth(mom)).send({ action: 'checking' });
    await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya)).send({ pin: '1357' });

    const feed = await request(app).get('/family/activity').set(auth(mom));
    expect(feed.status).toBe(200);
    expect(feed.body.trips).toHaveLength(1);
    const [item] = feed.body.trips;
    expect(item.person).toMatchObject({ name: 'Riya', via: ['circle'] });
    expect(item.trip.status).toBe('arrived');
    const types = item.events.map((e: { type: string }) => e.type);
    expect(types).toEqual(expect.arrayContaining(['trip_started', 'sos', 'response', 'arrived']));
    expect(item.events[0].type).toBe('arrived');
    expect(item.events.find((e: { type: string }) => e.type === 'response').text).toBe('You said you are checking on Riya.');

    expect((await request(app).get('/family/activity').set(auth(stranger))).body.trips).toEqual([]);
  });
});
