import http from 'node:http';
import type { AddressInfo } from 'node:net';
import mongoose from 'mongoose';
import { io as connect, type Socket } from 'socket.io-client';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { migrateTripsCircles } from '../scripts/migrate-trips-circles.mjs';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { ShareLinkModel } from '../src/modules/share/share.model.js';
import { tripRecipients } from '../src/modules/trips/followers.service.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { checkStaleTrip, STALE_AFTER_MS } from '../src/modules/trips/trips.service.js';
import { initSocket } from '../src/realtime/socket.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const server = http.createServer(app);
let baseUrl = '';

beforeAll(async () => {
  registerAgents();
  initSocket(server);
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});
afterAll(() => new Promise<void>((resolve) => server.close(() => resolve())));

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
type Person = { token: string; id: string; email: string };

async function person(name: string): Promise<Person> {
  const email = `${name.toLowerCase()}-${newUuid().slice(0, 8)}@example.com`;
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  const p = { token: res.body.accessToken as string, id: res.body.user.id as string, email };
  await request(app).put('/me').set(auth(p.token)).send({ safePin: '1357', duressPin: '2468' });
  return p;
}

async function circle(owner: Person, name: string, ...joiners: Person[]) {
  const c = (await request(app).post('/circles').set(auth(owner.token)).send({ name })).body.circle;
  for (const j of joiners) await request(app).post('/circles/join').set(auth(j.token)).send({ code: c.code });
  return c.id as string;
}

async function startTrip(traveller: Person, circleIds: string[]) {
  const res = await request(app).post('/trips').set(auth(traveller.token)).send({
    circleIds,
    destination: { lat: 12.97, lng: 77.59, label: 'Library' },
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  });
  expect(res.status).toBe(201);
  return {
    tripId: res.body.trip._id as string,
    links: res.body.shareLinks as Array<{ contactId: string; token: string }>,
  };
}

async function until(fn: () => Promise<boolean>, ms = 4000): Promise<void> {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (await fn()) return;
    await new Promise((r) => setTimeout(r, 30));
  }
  throw new Error('Timed out waiting');
}

const emailsTo = (tripId: string, reason: string, to: string) =>
  AlertModel.countDocuments({ tripId, reason, channel: 'email', to });
const notices = (p: Person, tripId: string) => NotificationModel.countDocuments({ userId: p.id, tripId });

/** Riya is in circle A with Mom and in circle B with Bhai; Dad is in both. */
async function world() {
  const [riya, mom, bhai, dad] = [await person('Riya'), await person('Mom'), await person('Bhai'), await person('Dad')];
  const a = await circle(riya, 'A', mom, dad);
  const b = await circle(riya, 'B', bhai, dad);
  return { riya, mom, bhai, dad, a, b };
}

describe('a trip is shared with the circles the traveller picks', () => {
  it('shared with A only: a member of B alone cannot see it and is not told', async () => {
    const { riya, mom, bhai, a } = await world();
    const { tripId } = await startTrip(riya, [a]);
    await until(async () => (await emailsTo(tripId, 'trip_started', mom.email)) === 1);
    expect(await notices(mom, tripId)).toBe(1);

    expect(await emailsTo(tripId, 'trip_started', bhai.email)).toBe(0);
    expect(await notices(bhai, tripId)).toBe(0);
    const status = (await request(app).get('/family/status').set(auth(bhai.token))).body.people;
    expect(status.find((p: { name: string }) => p.name === 'Riya').trip).toBeNull();
    expect(await ShareLinkModel.countDocuments({ tripId, recipientUserId: bhai.id })).toBe(0);
  });

  it('shared with A and B: someone in both gets exactly one email', async () => {
    const { riya, dad, a, b } = await world();
    const { tripId, links } = await startTrip(riya, [a, b]);
    expect(links.filter((l) => l.contactId === dad.id)).toHaveLength(1);
    await until(async () => (await AlertModel.countDocuments({ tripId, reason: 'trip_started', channel: 'email' })) === 3);
    expect(await emailsTo(tripId, 'trip_started', dad.email)).toBe(1);
  });

  it("only the owner's email-only people hear about a trip, never another member's", async () => {
    const { riya, mom, a } = await world();
    await request(app).post(`/circles/${a}/contacts`).set(auth(riya.token)).send({ name: 'Aunt', email: 'aunt@example.com', phone: '+911' });
    const circleA = (await CircleModel.findById(a))!;
    const ids = (t: { userId: string }) => tripRecipients({ userId: new mongoose.Types.ObjectId(t.userId), circleIds: [circleA._id as mongoose.Types.ObjectId] });
    expect((await ids({ userId: riya.id })).map((r) => r.name)).toContain('Aunt');
    expect((await ids({ userId: mom.id })).map((r) => r.name)).not.toContain('Aunt');

    // End to end: Mom's trip on circle A sends Aunt nothing.
    const { tripId } = await startTrip(mom, [a]);
    await until(async () => (await AlertModel.countDocuments({ tripId, reason: 'trip_started', channel: 'email' })) >= 2);
    expect(await emailsTo(tripId, 'trip_started', 'aunt@example.com')).toBe(0);
  });

  it('lists the phones an SOS reaches for the offline SMS fallback, to the traveller only', async () => {
    const { riya } = await world();
    const res = await request(app).get('/me/sos-recipients').set(auth(riya.token));
    expect(res.status).toBe(200);
    expect(res.body.phones).toEqual(['+919876543210']);
    expect((await request(app).get('/me/sos-recipients')).status).toBe(401);
  });
});

describe('SOS reaches everyone', () => {
  it('on an A-only trip, B members get the SOS email, an in-app notice and a working link', async () => {
    const { riya, bhai, a, b } = await world();
    const { tripId } = await startTrip(riya, [a]);
    const sosId = newUuid();
    const res = await request(app).post(`/trips/${tripId}/sos`).set(auth(riya.token)).send({ sosId, triggeredBy: 'button' });
    expect(res.status).toBe(201);
    expect(res.body.trip.circleIds.sort()).toEqual([a, b].sort());

    await until(async () => (await emailsTo(tripId, 'sos', bhai.email)) === 1);
    await until(async () => (await NotificationModel.countDocuments({ userId: bhai.id, tripId, kind: 'sos' })) === 1);
    const email = await AlertModel.findOne({ tripId, reason: 'sos', channel: 'email', to: bhai.email });
    const token = email!.body.match(/\/t\/([\w-]+)/)![1];
    const view = await request(app).get(`/share/${token}`);
    expect(view.status).toBe(200);
    expect(view.body.trip.status).toBe('sos');

    // A retried SOS adds no links and no alerts.
    const links = await ShareLinkModel.countDocuments({ tripId });
    const alerts = await AlertModel.countDocuments({ tripId });
    expect((await request(app).post(`/trips/${tripId}/sos`).set(auth(riya.token)).send({ sosId, triggeredBy: 'button' })).status).toBe(200);
    await new Promise((r) => setTimeout(r, 200));
    expect(await ShareLinkModel.countDocuments({ tripId })).toBe(links);
    expect(await AlertModel.countDocuments({ tripId })).toBe(alerts);
  });

  it('under duress the traveller still sees the trip as she left it', async () => {
    const { riya, bhai, a } = await world();
    const { tripId } = await startTrip(riya, [a]);
    const before = (await request(app).get(`/trips/${tripId}`).set(auth(riya.token))).body.trip;
    expect((await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya.token)).send({ pin: '2468' })).status).toBe(200);

    const after = (await request(app).get(`/trips/${tripId}`).set(auth(riya.token))).body.trip;
    expect(after.status).toBe('arrived');
    expect(after.circleIds).toEqual(before.circleIds);
    // Everyone else got the silent SOS, Bhai too.
    expect((await TripModel.findById(tripId))!.circleIds).toHaveLength(2);
    await until(async () => (await emailsTo(tripId, 'sos', bhai.email)) === 1);
  });

  it('an SOS on a trip that already ended opens an emergency trip', async () => {
    const { riya, a } = await world();
    const { tripId } = await startTrip(riya, [a]);
    await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya.token)).send({ pin: '1357' });
    const sosId = newUuid();
    const res = await request(app).post(`/trips/${tripId}/sos`).set(auth(riya.token)).send({ sosId, triggeredBy: 'button' });
    expect(res.status).toBe(201);
    expect(res.body.trip._id).not.toBe(tripId);
    expect(res.body.trip).toMatchObject({ status: 'sos', emergencySosId: sosId });
    expect((await TripModel.findById(tripId))!.status).toBe('arrived');
    expect(await AlertModel.countDocuments({ tripId, reason: 'sos' })).toBe(0);
  });
});

describe('losing access', () => {
  it("a removed member's link returns 410 and their live socket is dropped", async () => {
    const { riya, mom, a } = await world();
    const { tripId, links } = await startTrip(riya, [a]);
    const momLink = links.find((l) => l.contactId === mom.id)!;

    const socket: Socket = connect(baseUrl, { transports: ['websocket'], forceNew: true });
    const ack = await socket.timeout(3000).emitWithAck('join_trip', { shareToken: momLink.token });
    expect(ack).toEqual({ ok: true });
    const dropped = new Promise<void>((resolve) => socket.on('disconnect', () => resolve()));

    expect((await request(app).delete(`/circles/${a}/members/${mom.id}`).set(auth(riya.token)).send({ pin: '1357' })).status).toBe(204);
    await dropped;
    expect(socket.connected).toBe(false);
    expect((await request(app).get(`/share/${momLink.token}`)).status).toBe(410);
    expect((await ShareLinkModel.findOne({ tripId, recipientUserId: mom.id }))!.revokedAt).toBeTruthy();
    socket.close();
  });

  it('leaving a circle revokes the link, unless another circle of the trip still has them', async () => {
    const { riya, dad, mom, a, b } = await world();
    const { links } = await startTrip(riya, [a, b]);
    await request(app).post(`/circles/${a}/leave`).set(auth(dad.token)).send({ pin: '1357' });
    await request(app).post(`/circles/${a}/leave`).set(auth(mom.token)).send({ pin: '1357' });
    await until(async () => (await request(app).get(`/share/${links.find((l) => l.contactId === mom.id)!.token}`)).status === 410);
    // Dad is still in B, which the trip is shared with.
    expect((await request(app).get(`/share/${links.find((l) => l.contactId === dad.id)!.token}`)).status).toBe(200);
  });

  it('deleting an email-only person revokes their link', async () => {
    const { riya, a } = await world();
    const aunt = (await request(app).post(`/circles/${a}/contacts`).set(auth(riya.token)).send({ name: 'Aunt', email: 'aunt@example.com', phone: '+911' })).body.contact;
    const { links } = await startTrip(riya, [a]);
    const token = links.find((l) => l.contactId === aunt._id)!.token;
    expect((await request(app).get(`/share/${token}`)).status).toBe(200);
    await request(app).delete(`/circles/${a}/email-only/${aunt._id}`).set(auth(riya.token)).send({ pin: '1357' });
    await until(async () => (await request(app).get(`/share/${token}`)).status === 410);
  });
});

describe('open trips keep their links; quiet ones go stale', () => {
  it('pushes link expiry forward while the trip is open', async () => {
    const { riya, mom, a } = await world();
    const { tripId, links } = await startTrip(riya, [a]);
    await ShareLinkModel.updateMany({ tripId }, { $set: { expiresAt: new Date(Date.now() + 60 * 60 * 1000) } });
    await request(app)
      .post(`/trips/${tripId}/locations`)
      .set(auth(riya.token))
      .send({ points: [{ pointId: 'p1', lat: 12.95, lng: 77.6, accuracy: 10, ts: new Date().toISOString() }] });
    const link = await ShareLinkModel.findOne({ tripId, recipientUserId: mom.id });
    expect(link!.expiresAt.getTime()).toBeGreaterThan(Date.now() + 11 * 60 * 60 * 1000);

    // Even a link whose time ran out works while the trip is open.
    await ShareLinkModel.updateMany({ tripId }, { $set: { expiresAt: new Date(Date.now() - 1000) } });
    expect((await request(app).get(`/share/${links[0].token}`)).status).toBe(200);
    await request(app).post(`/trips/${tripId}/arrive`).set(auth(riya.token)).send({ pin: '1357' });
    expect((await request(app).get(`/share/${links[0].token}`)).status).toBe(410);
  });

  it('ends a check-in trip quiet for 24 h as stale, but only checks again if something happened', async () => {
    const { riya, a } = await world();
    const { tripId } = await startTrip(riya, [a]);
    expect(await TimerModel.countDocuments({ tripId, type: 'trip_stale', status: 'pending' })).toBe(1);

    await TripModel.updateOne({ _id: tripId }, { $set: { status: 'checkin_due', lastActivityAt: new Date(Date.now() - 60 * 60 * 1000) } });
    await checkStaleTrip(tripId);
    expect((await TripModel.findById(tripId))!.status).toBe('checkin_due');
    expect(await TimerModel.countDocuments({ tripId, type: 'trip_stale', status: 'pending' })).toBe(2);

    await TripModel.updateOne({ _id: tripId }, { $set: { lastActivityAt: new Date(Date.now() - STALE_AFTER_MS - 1000) } });
    await checkStaleTrip(tripId);
    expect(await TripModel.findById(tripId)).toMatchObject({ status: 'expired', endedReason: 'stale' });
  });

  it('never ends an SOS: it sends one "still open" reminder instead', async () => {
    const { riya, mom, a } = await world();
    const { tripId } = await startTrip(riya, [a]);
    await request(app).post(`/trips/${tripId}/sos`).set(auth(riya.token)).send({ sosId: newUuid(), triggeredBy: 'button' });
    await TripModel.updateOne({ _id: tripId }, { $set: { lastActivityAt: new Date(Date.now() - STALE_AFTER_MS - 1000) } });

    await checkStaleTrip(tripId);
    await checkStaleTrip(tripId);
    expect((await TripModel.findById(tripId))!.status).toBe('sos');
    await until(async () => (await emailsTo(tripId, 'sos_reminder', mom.email)) === 1);
    await until(async () => (await NotificationModel.countDocuments({ userId: riya.id, kind: 'sos_still_open' })) === 1);
    await new Promise((r) => setTimeout(r, 200));
    expect(await emailsTo(tripId, 'sos_reminder', mom.email)).toBe(1);
  });
});

describe('migrate-trips-circles', () => {
  it('moves trips to circleIds and links to named recipients, and changes nothing on a second run', async () => {
    const db = mongoose.connection.db!;
    const { riya, mom, a, b } = await world();
    const oid = (id: string) => new mongoose.Types.ObjectId(id);
    const old = { userId: oid(riya.id), destination: { lat: 1, lng: 1, label: 'X' }, expectedArrival: new Date(), startedAt: new Date(), updatedAt: new Date(), extensions: 0 };
    const withCircle = (await db.collection('trips').insertOne({ ...old, status: 'active', circleId: oid(a), buddyContactId: oid(mom.id) })).insertedId;
    const familyOnly = (await db.collection('trips').insertOne({ ...old, status: 'sos', circleId: null })).insertedId;
    const endedFamilyOnly = (await db.collection('trips').insertOne({ ...old, status: 'arrived', circleId: null })).insertedId;
    await db.collection('sharelinks').insertOne({ tripId: withCircle, contactId: oid(mom.id), tokenHash: 'h1', expiresAt: new Date(Date.now() + 1e6), views: [] });

    const dry = await migrateTripsCircles(db, { dryRun: true, log: () => {} });
    expect(dry).toMatchObject({ tripsWithCircle: 1, openTripsWidened: 1, endedTripsNoCircle: 1, buddies: 1, linksToUser: 1, staleChecks: 2 });
    expect((await db.collection('trips').findOne({ _id: withCircle }))!.circleIds).toBeUndefined();

    await migrateTripsCircles(db, { dryRun: false, log: () => {} });
    const t1 = await TripModel.findById(withCircle);
    expect(t1!.circleIds.map(String)).toEqual([a]);
    expect(String(t1!.buddyUserId)).toBe(mom.id);
    expect((await TripModel.findById(familyOnly))!.circleIds.map(String).sort()).toEqual([a, b].sort());
    expect((await TripModel.findById(endedFamilyOnly))!.circleIds).toEqual([]);
    expect(String((await ShareLinkModel.findOne({ tokenHash: 'h1' }))!.recipientUserId)).toBe(mom.id);
    expect(await TimerModel.countDocuments({ tripId: { $in: [withCircle, familyOnly] }, type: 'trip_stale' })).toBe(2);

    const again = await migrateTripsCircles(db, { dryRun: false, log: () => {} });
    expect(again).toMatchObject({ tripsWithCircle: 0, openTripsWidened: 0, buddies: 0, linksToUser: 0, linksToEmailOnly: 0, staleChecks: 0 });
    expect(await TimerModel.countDocuments({ tripId: { $in: [withCircle, familyOnly] }, type: 'trip_stale' })).toBe(2);
  });
});
