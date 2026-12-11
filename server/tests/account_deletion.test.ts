import mongoose from 'mongoose';
import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { CheckinModel } from '../src/modules/checkins/checkins.model.js';
import { CircleInviteModel } from '../src/modules/circles/circleInvites.model.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { RouteProfileModel } from '../src/modules/routes/routes.model.js';
import { ResponderAckModel } from '../src/modules/share/responderAck.model.js';
import { ShareLinkModel } from '../src/modules/share/share.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { TimerModel } from '../src/timers/timers.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

setupTestDb();

const app = withEmailOnlyFixture(createApp());
beforeAll(() => registerAgents());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
type Person = { token: string; id: string; email: string };

async function person(name: string): Promise<Person> {
  const email = `${name.toLowerCase()}-${newUuid().slice(0, 8)}@example.com`;
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  const p = { token: res.body.accessToken as string, id: res.body.user.id as string, email };
  await request(app).put('/me').set(auth(p.token)).send({ safePin: '1357', duressPin: '2468' });
  return p;
}

async function circle(owner: Person, name: string, ...joiners: Person[]): Promise<string> {
  const c = (await request(app).post('/circles').set(auth(owner.token)).send({ name })).body.circle;
  for (const j of joiners) await request(app).post('/circles/join').set(auth(j.token)).send({ code: c.code });
  return c.id as string;
}

async function startTrip(traveller: Person, circleIds: string[], buddy?: Person): Promise<string> {
  const res = await request(app)
    .post('/trips')
    .set(auth(traveller.token))
    .send({
      circleIds,
      ...(buddy ? { buddyUserId: buddy.id } : {}),
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
  expect(res.status).toBe(201);
  return res.body.trip._id as string;
}

const del = (p: Person, body: object) => request(app).delete('/me').set(auth(p.token)).send(body);

async function settle(): Promise<void> {
  // Agents react to events after the response; give them a moment so nothing lands afterwards.
  await new Promise((r) => setTimeout(r, 300));
}

/**
 * Riya owns circle A with Mom and is in Bhai's circle B. She has an open trip with a location,
 * a check-in and an SOS; she follows Bhai's trip, responded to it, and is his buddy; she sent
 * and received invites and has a route profile.
 */
async function world() {
  const [riya, mom, bhai, dad] = [await person('Riya'), await person('Mom'), await person('Bhai'), await person('Dad')];
  const a = await circle(riya, 'A', mom);
  const b = await circle(bhai, 'B', riya);
  await request(app).post(`/circles/${a}/contacts`).set(auth(riya.token)).send({
    name: 'Amma',
    email: 'amma@example.com',
    phone: '+919800000000',
    relationship: 'Parent',
  });

  const riyaTrip = await startTrip(riya, [a]);
  const points = [{ pointId: newUuid(), lat: 12.9, lng: 77.5, accuracy: 10, ts: new Date().toISOString() }];
  const ok = (r: { status: number }) => expect(r.status).toBeLessThan(300);
  ok(await request(app).post(`/trips/${riyaTrip}/locations`).set(auth(riya.token)).send({ points }));
  await request(app).post(`/trips/${riyaTrip}/checkin`).set(auth(riya.token)).send({ checkinId: newUuid(), answer: 'not_yet' });
  ok(await request(app).post(`/trips/${riyaTrip}/sos`).set(auth(riya.token)).send({ sosId: newUuid(), triggeredBy: 'button' }));

  const bhaiTrip = await startTrip(bhai, [b], riya);
  ok(await request(app).post(`/family/people/${bhai.id}/respond`).set(auth(riya.token)).send({ action: 'on_my_way' }));

  ok(await request(app).post(`/circles/${a}/invites`).set(auth(riya.token)).send({ userId: dad.id }));
  const c = await circle(dad, 'C');
  ok(await request(app).post(`/circles/${c}/invites`).set(auth(dad.token)).send({ userId: riya.id }));
  await RouteProfileModel.create({ userId: riya.id, originCell: 'x', destCell: 'y' });
  await settle();
  return { riya, mom, bhai, dad, a, b, riyaTrip, bhaiTrip };
}

describe('DELETE /me', () => {
  it('a wrong password or PIN is refused, and a wrong PIN counts toward the lockout', async () => {
    const riya = await person('Riya');
    expect((await del(riya, { password: 'nope', pin: '1357' })).status).toBe(403);
    const wrongPin = await del(riya, { password: 'password123', pin: '9999' });
    expect(wrongPin.status).toBe(403);
    expect(wrongPin.body.error.code).toBe('INVALID_PIN');
    expect((await UserModel.findById(riya.id))?.pinFailedAttempts).toBe(1);
    expect((await del(riya, { password: 'password123' })).status).toBe(403);
    expect(await UserModel.countDocuments({ _id: riya.id })).toBe(1);
  });

  it('the duress PIN answers 204 and deletes nothing', async () => {
    const { riya, riyaTrip } = await world();
    const before = await TripModel.findById(riyaTrip);
    expect((await del(riya, { password: 'password123', pin: '2468' })).status).toBe(204);
    expect(await UserModel.countDocuments({ _id: riya.id })).toBe(1);
    expect((await TripModel.findById(riyaTrip))?.status).toBe(before?.status);
    expect(await CircleModel.countDocuments({ 'members.userId': riya.id })).toBe(2);
  });

  it('the safe PIN deletes the user and everything tied to them', async () => {
    const { riya, mom, bhai, a, b, riyaTrip, bhaiTrip } = await world();
    const uid = new mongoose.Types.ObjectId(riya.id);
    // The fixture really created what is checked below.
    expect(await LocationModel.countDocuments({ tripId: riyaTrip })).toBeGreaterThan(0);
    expect(await SosEventModel.countDocuments({ tripId: riyaTrip })).toBe(1);
    expect(await ShareLinkModel.countDocuments({ tripId: bhaiTrip, recipientUserId: uid })).toBe(1);
    expect(await ResponderAckModel.countDocuments({ contactId: uid })).toBe(1);
    expect(await NotificationModel.countDocuments({ $or: [{ userId: uid }, { fromUserId: uid }] })).toBeGreaterThan(0);
    expect(await CircleInviteModel.countDocuments({ $or: [{ inviterId: uid }, { inviteeId: uid }] })).toBe(2);

    expect((await del(riya, { password: 'password123', pin: '1357' })).status).toBe(204);
    await settle();

    expect(await UserModel.countDocuments({ _id: uid })).toBe(0);
    expect(await TripModel.countDocuments({ userId: uid })).toBe(0);
    for (const model of [LocationModel, CheckinModel, SosEventModel, AlertModel, TimerModel, ShareLinkModel, ResponderAckModel]) {
      expect(await (model as mongoose.Model<unknown>).countDocuments({ tripId: riyaTrip })).toBe(0);
    }
    expect(await ShareLinkModel.countDocuments({ $or: [{ recipientUserId: uid }, { contactId: uid }] })).toBe(0);
    expect(await ResponderAckModel.countDocuments({ contactId: uid })).toBe(0);
    expect(await NotificationModel.countDocuments({ $or: [{ userId: uid }, { fromUserId: uid }] })).toBe(0);
    expect(await AlertModel.countDocuments({ userId: uid })).toBe(0);
    expect(await RouteProfileModel.countDocuments({ userId: uid })).toBe(0);
    expect(await CircleInviteModel.countDocuments({ $or: [{ inviterId: uid }, { inviteeId: uid }] })).toBe(0);
    expect(await CircleModel.countDocuments({ 'members.userId': uid })).toBe(0);
    expect(await TripModel.countDocuments({ buddyUserId: uid })).toBe(0);

    // Circle A passes to Mom, without Riya's email-only people; Bhai keeps circle B and his trip.
    const circleA = await CircleModel.findById(a);
    expect(String(circleA?.ownerId)).toBe(mom.id);
    expect(circleA?.emailOnly).toHaveLength(0);
    expect(String((await CircleModel.findById(b))?.ownerId)).toBe(bhai.id);
    expect((await TripModel.findById(bhaiTrip))?.status).toBe('active');
  });

  it('the last member out deletes the circle', async () => {
    const riya = await person('Riya');
    const solo = await circle(riya, 'Solo');
    expect((await del(riya, { password: 'password123', pin: '1357' })).status).toBe(204);
    expect(await CircleModel.countDocuments({ _id: solo })).toBe(0);
  });
});

describe('GET /app/config', () => {
  it('tells the app the oldest Android build allowed, without signing in', async () => {
    const res = await request(app).get('/app/config');
    expect(res.status).toBe(200);
    expect(res.body).toEqual({ minAndroidVersionCode: 0 });
  });
});
