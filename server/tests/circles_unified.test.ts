import mongoose from 'mongoose';
import request from 'supertest';
import { beforeAll, describe, expect, it } from 'vitest';
import { migrateCircles } from '../scripts/migrate-circles.mjs';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { CircleInviteModel } from '../src/modules/circles/circleInvites.model.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();
beforeAll(() => registerAgents());

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });
type Person = { token: string; id: string };

async function person(name: string, opts: { pin?: boolean } = {}): Promise<Person> {
  const res = await registerUser(app, {
    name,
    email: `${name.toLowerCase()}@example.com`,
    phone: '+919876543210',
    password: 'password123',
  });
  const p = { token: res.body.accessToken as string, id: res.body.user.id as string };
  if (opts.pin) await request(app).put('/me').set(auth(p.token)).send({ safePin: '1357', duressPin: '2468' });
  return p;
}

const create = async (p: Person, name = 'Family') =>
  (await request(app).post('/circles').set(auth(p.token)).send({ name })).body.circle as {
    id: string;
    code: string;
    isOwner: boolean;
  };
const join = (p: Person, code: string) => request(app).post('/circles/join').set(auth(p.token)).send({ code });
const list = async (p: Person) => (await request(app).get('/circles').set(auth(p.token))).body.circles;
const memberNames = async (circleId: string) => {
  const c = await CircleModel.findById(circleId);
  const users = await UserModel.find({ _id: { $in: c?.members.map((m) => m.userId) ?? [] } });
  return users.map((u) => u.name).sort();
};

describe('circles', () => {
  it('creates a circle with the creator as owner and member, and a readable code', async () => {
    const riya = await person('Riya');
    const circle = await create(riya);
    expect(circle.isOwner).toBe(true);
    expect(circle.code).toMatch(/^[A-HJ-NP-Z2-9]{6}$/);
    expect(await memberNames(circle.id)).toEqual(['Riya']);
    expect((await request(app).post('/circles').set(auth(riya.token)).send({ name: '' })).status).toBe(400);
    expect((await request(app).post('/circles').set(auth(riya.token)).send({ name: 'x'.repeat(61) })).status).toBe(400);
  });

  it('joins instantly by code, and joining again changes nothing', async () => {
    const riya = await person('Riya');
    const mom = await person('Mom');
    const circle = await create(riya);
    const first = await join(mom, circle.code.toLowerCase());
    expect(first.status).toBe(200);
    expect(first.body.circle.members).toHaveLength(2);
    const again = await join(mom, circle.code);
    expect(again.status).toBe(200);
    expect(await memberNames(circle.id)).toEqual(['Mom', 'Riya']);
    expect((await join(mom, 'ZZZZZZ')).status).toBe(404);
    // Riya hears that Mom joined, once.
    await expect.poll(() => NotificationModel.countDocuments({ kind: 'circle_joined' })).toBe(1);
  });

  it('rotates the code: the old one stops working, only the owner can rotate', async () => {
    const riya = await person('Riya');
    const mom = await person('Mom');
    const bhai = await person('Bhai');
    const circle = await create(riya);
    await join(mom, circle.code);
    expect((await request(app).post(`/circles/${circle.id}/code/rotate`).set(auth(mom.token))).status).toBe(403);
    const rotated = await request(app).post(`/circles/${circle.id}/code/rotate`).set(auth(riya.token));
    expect(rotated.status).toBe(200);
    expect(rotated.body.code).not.toBe(circle.code);
    expect((await join(bhai, circle.code)).status).toBe(404);
    expect((await join(bhai, rotated.body.code)).status).toBe(200);
  });

  it('invites by account: the invitee accepts; unverified accounts, self and members are refused', async () => {
    const riya = await person('Riya');
    const mom = await person('Mom');
    const circle = await create(riya);
    const invite = (userId: string, by = riya) =>
      request(app).post(`/circles/${circle.id}/invites`).set(auth(by.token)).send({ userId });

    expect((await invite(riya.id)).status).toBe(400);
    const typo = await UserModel.create({ name: 'Typo', email: 'typo@example.com', phone: '+911', passwordHash: 'x', emailVerified: false });
    expect((await invite(String(typo._id))).status).toBe(404);

    expect((await invite(mom.id)).status).toBe(201);
    // Nothing is shared before she accepts.
    expect(await memberNames(circle.id)).toEqual(['Riya']);
    const invites = (await request(app).get('/circles/invites').set(auth(mom.token))).body.invites;
    expect(invites).toEqual([expect.objectContaining({ circleName: 'Family', inviterName: 'Riya' })]);
    const accepted = await request(app).post(`/circles/invites/${invites[0].id}/accept`).set(auth(mom.token));
    expect(accepted.status).toBe(200);
    expect(await memberNames(circle.id)).toEqual(['Mom', 'Riya']);
    expect((await invite(mom.id)).status).toBe(409);

    // Any member may invite.
    const bhai = await person('Bhai');
    expect((await invite(bhai.id, mom)).status).toBe(201);
    const owners = (await list(riya))[0];
    expect(owners.pendingInvites).toBe(1);
  });

  it('removes a member only with the safe PIN; the duress PIN fakes success', async () => {
    const riya = await person('Riya', { pin: true });
    const mom = await person('Mom');
    const circle = await create(riya);
    await join(mom, circle.code);
    const remove = (pin?: string) =>
      request(app).delete(`/circles/${circle.id}/members/${mom.id}`).set(auth(riya.token)).send(pin ? { pin } : {});

    expect((await remove('0000')).status).toBe(403);
    expect(await memberNames(circle.id)).toEqual(['Mom', 'Riya']);
    expect((await remove('2468')).status).toBe(204);
    expect(await memberNames(circle.id)).toEqual(['Mom', 'Riya']);
    // Mom cannot remove Riya: she is not the owner.
    expect(
      (await request(app).delete(`/circles/${circle.id}/members/${riya.id}`).set(auth(mom.token)).send({ pin: '1357' })).status,
    ).toBe(403);
    // The owner cannot remove themself.
    expect(
      (await request(app).delete(`/circles/${circle.id}/members/${riya.id}`).set(auth(riya.token)).send({ pin: '1357' })).status,
    ).toBe(400);

    expect((await remove('1357')).status).toBe(204);
    expect(await memberNames(circle.id)).toEqual(['Riya']);
    await expect.poll(() => NotificationModel.countDocuments({ kind: 'circle_member_removed', userId: mom.id })).toBe(1);
  });

  it('hands the circle to the longest-standing member when the owner leaves, and deletes it when the last one leaves', async () => {
    const riya = await person('Riya');
    const mom = await person('Mom');
    const bhai = await person('Bhai');
    const circle = await create(riya);
    await join(mom, circle.code);
    await join(bhai, circle.code);

    expect((await request(app).post(`/circles/${circle.id}/leave`).set(auth(riya.token))).status).toBe(204);
    const after = await CircleModel.findById(circle.id);
    expect(String(after!.ownerId)).toBe(mom.id);
    expect((await list(mom))[0].isOwner).toBe(true);

    await request(app).post(`/circles/${circle.id}/leave`).set(auth(mom.token));
    await request(app).post(`/circles/${circle.id}/leave`).set(auth(bhai.token));
    expect(await CircleModel.findById(circle.id)).toBeNull();
  });

  it('deletes a circle only for the owner with the safe PIN', async () => {
    const riya = await person('Riya', { pin: true });
    const circle = await create(riya);
    const del = (pin: string) => request(app).delete(`/circles/${circle.id}`).set(auth(riya.token)).send({ pin });
    expect((await del('2468')).status).toBe(204);
    expect(await CircleModel.findById(circle.id)).not.toBeNull();
    expect((await del('1357')).status).toBe(204);
    expect(await CircleModel.findById(circle.id)).toBeNull();
  });

  it('lists each person in the contacts directory once, with every circle we share', async () => {
    const riya = await person('Riya');
    const mom = await person('Mom');
    const bhai = await person('Bhai');
    const family = await create(riya, 'Family');
    const home = await create(riya, 'Home');
    await join(mom, family.code);
    await join(mom, home.code);
    await join(bhai, home.code);

    const res = await request(app).get('/contacts').set(auth(riya.token));
    expect(res.status).toBe(200);
    expect(res.body.contacts.map((c: { name: string }) => c.name)).toEqual(['Bhai', 'Mom']);
    const momEntry = res.body.contacts.find((c: { name: string }) => c.name === 'Mom');
    expect(momEntry.circles.map((c: { name: string }) => c.name).sort()).toEqual(['Family', 'Home']);
    expect(momEntry.phone).toBe('+919876543210');
    expect((await request(app).get('/contacts').set(auth((await person('Stranger')).token))).body.contacts).toEqual([]);
  });
});

describe('migrate-circles', () => {
  it('migrates family groups and old circles, keeps ids, and does nothing on a second run', async () => {
    const db = mongoose.connection.db!;
    const riya = await person('Riya');
    const mom = await person('Mom');
    const bhai = await person('Bhai');
    const oid = (id: string) => new mongoose.Types.ObjectId(id);

    // Old shape: a circle owned by Riya with Bhai accepted, and three hand-typed contacts.
    const oldCircleId = new mongoose.Types.ObjectId();
    await db.collection('circles').insertOne({ _id: oldCircleId, ownerId: oid(riya.id), name: 'Riya circle', memberIds: [oid(bhai.id)], createdAt: new Date() });
    const parentContactId = new mongoose.Types.ObjectId();
    await db.collection('contacts').insertMany([
      { circleId: oldCircleId, name: 'Bhai', relationship: 'Brother', email: 'bhai@example.com', phone: '+911', role: 'watcher' },
      { circleId: oldCircleId, name: 'Mom', relationship: 'Mother', email: 'mom@example.com', phone: '+912', role: 'watcher' },
      { _id: parentContactId, circleId: oldCircleId, name: 'Dad', relationship: 'Father', email: 'Dad@Example.com', phone: '+913', role: 'watcher' },
      { circleId: oldCircleId, name: 'Dad again', relationship: 'Father', email: 'dad@example.com', phone: '+913', role: 'watcher' },
    ]);
    // A family group with Mom and Riya, and an empty one.
    const familyId = (await db.collection('familygroups').insertOne({ name: 'Home', code: 'HOME23', memberIds: [oid(mom.id), oid(riya.id)], createdAt: new Date() })).insertedId;
    await db.collection('familygroups').insertOne({ name: 'Empty', code: 'EMPT23', memberIds: [] });

    const preview: string[] = [];
    const dry = await migrateCircles(db, { dryRun: true, log: (l: string) => preview.push(l) });
    expect(dry).toMatchObject({ familiesMigrated: 1, circlesConverted: 1, invitesCreated: 1, emailOnly: 1 });
    expect(await CircleModel.countDocuments({ code: { $exists: true } })).toBe(0);

    const stats = await migrateCircles(db, { dryRun: false, log: () => {} });
    expect(stats).toEqual(dry);

    // The old circle keeps its _id, so trips still point at it.
    const converted = await CircleModel.findById(oldCircleId);
    expect(converted!.members.map((m) => [String(m.userId), m.via])).toEqual([
      [riya.id, 'owner'],
      [bhai.id, 'invite'],
    ]);
    expect(converted!.code).toMatch(/^[A-HJ-NP-Z2-9]{6}$/);
    // Dad has no account: email-only, keeping his contact id (share links match), once.
    expect(converted!.emailOnly.map((e) => [String(e._id), e.email])).toEqual([[String(parentContactId), 'dad@example.com']]);
    // Mom has a verified account but never accepted: she gets a pending invite, not membership.
    expect(await CircleInviteModel.countDocuments({ circleId: oldCircleId, inviteeId: mom.id, status: 'pending' })).toBe(1);

    const fromFamily = await CircleModel.findOne({ 'migratedFrom.id': familyId });
    expect(fromFamily!.code).toBe('HOME23');
    expect(String(fromFamily!.ownerId)).toBe(mom.id);
    expect(fromFamily!.members.map((m) => m.via)).toEqual(['owner', 'code']);

    // The new endpoints see the result.
    expect((await list(riya)).map((c: { name: string }) => c.name).sort()).toEqual(['Home', 'Riya circle']);

    const before = JSON.stringify(await CircleModel.find().sort({ _id: 1 }).lean());
    const second = await migrateCircles(db, { dryRun: false, log: () => {} });
    expect(second).toMatchObject({ familiesMigrated: 0, circlesConverted: 0, invitesCreated: 0, emailOnly: 0 });
    expect(JSON.stringify(await CircleModel.find().sort({ _id: 1 }).lean())).toBe(before);
    expect(await CircleInviteModel.countDocuments({})).toBe(1);
  });

  it('invites an account from before email verification (no emailVerified field), even before the server ever started', async () => {
    const db = mongoose.connection.db!;
    const riya = await person('Riya');
    const oid = (id: string) => new mongoose.Types.ObjectId(id);
    // As in production backups: old accounts have no emailVerified at all, and the server has not
    // yet run markExistingUsersVerified. A sign-up that never confirmed has emailVerified: false.
    const oldAccount = (await db.collection('users').insertOne({ name: 'Meera', email: 'meera@example.com', phone: '+914', passwordHash: 'x' })).insertedId;
    const unconfirmed = (await db.collection('users').insertOne({ name: 'Typo', email: 'typo@example.com', phone: '+915', passwordHash: 'x', emailVerified: false })).insertedId;

    const circleId = new mongoose.Types.ObjectId();
    await db.collection('circles').insertOne({ _id: circleId, ownerId: oid(riya.id), name: 'Family', memberIds: [], createdAt: new Date() });
    await db.collection('contacts').insertMany([
      { circleId, name: 'Meera', relationship: 'Mother', email: 'Meera@Example.com', phone: '+914', role: 'watcher' },
      { circleId, name: 'Typo', relationship: 'Friend', email: 'typo@example.com', phone: '+915', role: 'watcher' },
    ]);

    const stats = await migrateCircles(db, { dryRun: false, log: () => {} });
    expect(stats).toMatchObject({ invitesCreated: 1, emailOnly: 1 });

    expect(await CircleInviteModel.countDocuments({ circleId, inviteeId: oldAccount, status: 'pending' })).toBe(1);
    expect(await CircleInviteModel.countDocuments({ inviteeId: unconfirmed })).toBe(0);
    const circle = await CircleModel.findById(circleId);
    expect(circle!.emailOnly.map((e) => e.email)).toEqual(['typo@example.com']);
  });
});
