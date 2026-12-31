import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { newUuid } from '../src/lib/ids.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();
const app = createApp();
beforeAll(() => registerAgents());

type Person = { token: string; id: string };
let riya: Person;
let mom: Person;
let circle: { id: string; code: string };

const as = (p: Person, method: 'get' | 'post' | 'delete' | 'put', path: string, body?: object) =>
  request(app)[method](path).set('Authorization', `Bearer ${p.token}`).send(body);
async function person(name: string): Promise<Person> {
  const { body } = await registerUser(app, { name, email: `${name}@example.com`, phone: '+919876543210', password: 'password123' });
  return { token: body.accessToken, id: body.user.id };
}
async function startTrip(circleIds: string[]): Promise<{ id: string; link: string }> {
  const { body } = await as(riya, 'post', '/trips', {
    circleIds,
    destination: { lat: 12.97, lng: 77.59, label: 'Library' },
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  }).expect(201);
  return { id: body.trip._id, link: body.shareLinks[0].token };
}
const notices = async (p: Person, kind: string) =>
  ((await as(p, 'get', '/notifications')).body.notifications as Array<{ kind: string; text: string }>).filter((n) => n.kind === kind);

beforeEach(async () => {
  [riya, mom] = [await person('Riya'), await person('Mom')];
  await as(riya, 'put', '/me', { safePin: '1357', duressPin: '2468' }).expect(200);
  circle = (await as(mom, 'post', '/circles', { name: 'Family' })).body.circle;
  await as(riya, 'post', '/circles/join', { code: circle.code }).expect(200);
});

describe('leaving a circle', () => {
  it('needs the safe PIN, and the duress PIN only looks like it worked', async () => {
    const member = async () => (await CircleModel.findById(circle.id))!.members.some((m) => String(m.userId) === riya.id);
    expect((await as(riya, 'post', `/circles/${circle.id}/leave`)).status).toBeGreaterThanOrEqual(400);
    await as(riya, 'post', `/circles/${circle.id}/leave`, { pin: '2468' }).expect(204);
    expect(await member()).toBe(true);
    await as(riya, 'post', `/circles/${circle.id}/leave`, { pin: '1357' }).expect(204);
    expect(await member()).toBe(false);
  });

  it('stops sharing the open trip with it, and says when nobody follows any more', async () => {
    const trip = await startTrip([circle.id]);
    await as(riya, 'post', `/circles/${circle.id}/leave`, { pin: '1357' }).expect(204);
    await vi.waitFor(async () => expect((await notices(riya, 'circle_unfollowed')).map((n) => n.text)).toEqual([
      '"Family" no longer follows your trip. Nobody follows it now.',
    ]));
    expect((await TripModel.findById(trip.id))!.circleIds).toHaveLength(0);
    await request(app).get(`/share/${trip.link}`).expect(410);
  });

  it('cuts nobody off during an SOS, and stops sharing once the SOS is stopped', async () => {
    const trip = await startTrip([circle.id]);
    await as(riya, 'post', `/trips/${trip.id}/sos`, { sosId: newUuid(), triggeredBy: 'button' }).expect(201);
    await as(riya, 'post', `/circles/${circle.id}/leave`, { pin: '1357' }).expect(204);
    await vi.waitFor(async () => expect((await TripModel.findById(trip.id))!.pickedCircleIds).toHaveLength(0));

    const seen = await as(mom, 'get', `/family/people/${riya.id}/trip`).expect(200);
    expect(seen.body.trip.status).toBe('sos');
    expect((await as(mom, 'get', '/family/status')).body.people.map((p: { userId: string }) => p.userId)).toEqual([riya.id]);

    await as(riya, 'post', `/trips/${trip.id}/sos/stop`, { stopId: newUuid(), pin: '1357' }).expect(200);
    await as(mom, 'get', `/family/people/${riya.id}/trip`).expect(404);
    await request(app).get(`/share/${trip.link}`).expect(410);
  });
});

it('tells the traveller when someone deletes a circle their trip is shared with', async () => {
  await as(mom, 'put', '/me', { safePin: '1111' }).expect(200);
  const own = (await as(riya, 'post', '/circles', { name: 'Flat' })).body.circle;
  const bhai = await person('Bhai');
  await as(bhai, 'post', '/circles/join', { code: own.code }).expect(200);
  const trip = await startTrip([circle.id, own.id]);
  await as(mom, 'delete', `/circles/${circle.id}`, { pin: '1111' }).expect(204);
  await vi.waitFor(async () => expect((await notices(riya, 'circle_unfollowed')).map((n) => n.text)).toEqual([
    '"Family" no longer follows your trip.',
  ]));
  expect((await TripModel.findById(trip.id))!.circleIds.map(String)).toEqual([own.id]);
});

it('a removed member cannot come back with the old code', async () => {
  await as(mom, 'put', '/me', { safePin: '1111' }).expect(200);
  await as(mom, 'delete', `/circles/${circle.id}/members/${riya.id}`, { pin: '1111' }).expect(204);
  await as(riya, 'post', '/circles/join', { code: circle.code }).expect(404);
});

it('inviting someone again while they have not answered sends no second notice', async () => {
  const bhai = await person('Bhai');
  for (let i = 0; i < 3; i++) await as(mom, 'post', `/circles/${circle.id}/invites`, { userId: bhai.id }).expect(201);
  await new Promise((r) => setTimeout(r, 200));
  expect(await notices(bhai, 'circle_invite')).toHaveLength(1);
});
