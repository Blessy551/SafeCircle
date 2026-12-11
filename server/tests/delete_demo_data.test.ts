import mongoose from 'mongoose';
import request from 'supertest';
import { afterAll, beforeAll, expect, it, vi } from 'vitest';
import { deleteDemoData } from '../scripts/delete-demo-data.mjs';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { ContactModel } from '../src/modules/contacts/contacts.model.js';
import { stopAllDemoMovers } from '../src/modules/demo/demo.mover.js';
import { NotificationModel } from '../src/modules/family/family.model.js';
import { RouteProfileModel } from '../src/modules/routes/routes.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { registerUser, setupTestDb } from './setup.js';

// Demo mode is off by default, so this file turns it on before the app is imported.
vi.hoisted(() => {
  process.env.DEMO_ENABLED = 'true';
});

setupTestDb();

const app = createApp();
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

beforeAll(() => registerAgents());
afterAll(() => stopAllDemoMovers());

async function counts(): Promise<Record<string, number>> {
  const out: Record<string, number> = {};
  for (const name of mongoose.modelNames()) out[name] = await mongoose.model(name).countDocuments({});
  return out;
}

it('previews, then deletes demo data and leaves real data alone', async () => {
  // A real user with a trip of their own, who also has a demo person in their circle and family.
  const reg = await registerUser(app, {
    name: 'Riya',
    email: 'riya@example.com',
    phone: '+919876543210',
    password: 'password123',
  });
  const riya = reg.body.accessToken as string;
  const riyaId = reg.body.user.id as string;
  await request(app).put('/me').set(auth(riya)).send({ safePin: '1357' });

  const login = await request(app).post('/demo/login').send({ persona: 'student' });
  const student = login.body.accessToken as string;
  const studentId = login.body.user.id as string;
  await request(app).post('/demo/scenarios/missed_checkin').set(auth(student)).expect(200);
  await request(app).post('/demo/scenarios/sos').set(auth(student)).expect(200);
  await vi.waitFor(async () => expect(await NotificationModel.countDocuments({ kind: 'sos' })).toBeGreaterThan(0), 3000);
  stopAllDemoMovers();

  // Riya's own circle, which the demo student joined.
  const circle = await CircleModel.create({
    ownerId: riyaId,
    name: 'Friends',
    code: 'FRN234',
    members: [
      { userId: riyaId, joinedAt: new Date(), via: 'owner' },
      { userId: studentId, joinedAt: new Date(), via: 'code' },
    ],
  });
  // Riya also joined the demo family circle, whose code was published.
  await CircleModel.updateOne({ code: 'RAOFAM' }, { $push: { members: { userId: riyaId, joinedAt: new Date(), via: 'code' } } });
  // Legacy data from before circles were merged is still cleaned up.
  for (const email of ['mom@example.com', 'student@demo.safecircle.local']) {
    await ContactModel.create({
      circleId: circle._id,
      name: 'Contact',
      relationship: 'Friend',
      email,
      phone: '+919811112222',
      role: 'watcher',
    });
  }
  const families = mongoose.connection.db!.collection('familygroups');
  const id = (x: string) => new mongoose.Types.ObjectId(x);
  const mixed = (await families.insertOne({ name: 'Mixed', code: 'MXD234', memberIds: [id(riyaId), id(studentId)] })).insertedId;
  await families.insertOne({ name: 'Only demo', code: 'DMY234', memberIds: [id(studentId)] });
  await families.insertOne({ name: 'Real', code: 'REA234', memberIds: [id(riyaId)] });
  for (const userId of [riyaId, studentId]) {
    await RouteProfileModel.collection.insertOne({
      userId: new mongoose.Types.ObjectId(userId),
      originCell: 'a',
      destCell: 'b',
    });
  }
  const trip = await request(app)
    .post('/trips')
    .set(auth(riya))
    .send({
      circleIds: [String(circle._id)],
      destination: { lat: 12.9716, lng: 77.5946, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
    });
  expect(trip.status).toBe(201);
  const tripId = trip.body.trip._id as string;
  // Let "trip started" reach the demo follower before counting.
  await vi.waitFor(async () => expect(await NotificationModel.countDocuments({ tripId })).toBeGreaterThan(0), 3000);

  const db = mongoose.connection.db!;
  const before = await counts();
  const preview: string[] = [];
  await deleteDemoData(db, { dryRun: true, log: (l: string) => preview.push(l) });
  expect(await counts()).toEqual(before);

  const done: string[] = [];
  await deleteDemoData(db, { dryRun: false, log: (l: string) => done.push(l) });
  // The preview promised exactly what the real run did.
  const asDone = (l: string) => l.replace('Would delete', 'Deleted').replace('Would remove', 'Removed');
  expect(preview.filter((l) => l.includes('familygroups')).length).toBe(2);
  expect(preview.map(asDone)).toEqual(done);

  expect((await UserModel.find()).map((u) => u.email)).toEqual(['riya@example.com']);
  expect((await TripModel.find()).map((t) => String(t._id))).toEqual([tripId]);
  expect((await CircleModel.find()).map((c) => [String(c._id), c.members.map((m) => String(m.userId))])).toEqual([
    [String(circle._id), [riyaId]],
  ]);
  expect(await ContactModel.countDocuments({ circleId: circle._id })).toBe(2);
  expect(await ContactModel.countDocuments({})).toBe(2);
  expect((await families.find().sort({ code: 1 }).toArray()).map((g) => g.code)).toEqual(['MXD234', 'REA234']);
  expect((await families.findOne({ _id: mixed }))!.memberIds.map(String)).toEqual([riyaId]);
  expect(await RouteProfileModel.countDocuments({})).toBe(1);
  expect(await NotificationModel.countDocuments({ $or: [{ userId: studentId }, { fromUserId: studentId }] })).toBe(0);

  // No collection that hangs off a trip still points at a deleted one.
  for (const name of mongoose.modelNames()) {
    const model = mongoose.model(name);
    if (!model.schema.path('tripId')) continue;
    expect(await model.countDocuments({ tripId: { $nin: [null, new mongoose.Types.ObjectId(tripId)] } }), name).toBe(0);
  }

  const again: string[] = [];
  await deleteDemoData(db, { dryRun: false, log: (l: string) => again.push(l) });
  expect(again[0]).toBe('Demo users: 0');
  expect(await UserModel.countDocuments({})).toBe(1);
});
