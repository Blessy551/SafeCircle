import { keepLinksAlive } from '../src/modules/trips/trips.service.js';
import { resolveAndValidateShareLink } from '../src/modules/share/share.service.js';
import { ShareLinkModel } from '../src/modules/share/share.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import request from 'supertest';
import { beforeAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { registerAgents } from '../src/agents/index.js';
import { createApp } from '../src/app.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { emitToTrip } from '../src/realtime/socket.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';
import { registerUser, setupTestDb, withEmailOnlyFixture } from './setup.js';

vi.mock('../src/realtime/socket.js', async (original) => ({
  ...(await original<typeof import('../src/realtime/socket.js')>()),
  emitToTrip: vi.fn(),
}));

setupTestDb();

const app = withEmailOnlyFixture(createApp());
const t0 = Date.now() - 60 * 60_000;
let auth: { Authorization: string };
let tripId: string;
let shareToken: string;

beforeAll(() => registerAgents());

beforeEach(async () => {
  const reg = await registerUser(app, {
    name: 'Riya',
    email: 'riya@example.com',
    phone: '+919876543210',
    password: 'password123',
  });
  auth = { Authorization: `Bearer ${reg.body.accessToken}` };
  await request(app).put('/me').set(auth).send({ safePin: '1357' });
  const circleId = (await request(app).post('/circles').set(auth).send({ name: 'Family' })).body.circle.id;
  await request(app)
    .post(`/circles/${circleId}/contacts`)
    .set(auth)
    .send({ name: 'Mom', relationship: 'Mother', email: 'mom@example.com', phone: '+919811112222', role: 'watcher' });
  const trip = await request(app)
    .post('/trips')
    .set(auth)
    .send({
      circleIds: [circleId],
      destination: { lat: 12.97, lng: 77.59, label: 'Library' },
      expectedArrival: new Date(Date.now() + 30 * 60_000).toISOString(),
    });
  expect(trip.status).toBe(201);
  tripId = trip.body.trip._id;
  shareToken = trip.body.shareLinks[0].token;
  vi.mocked(emitToTrip).mockClear();
});

/** A point `second` seconds into the trip; its latitude tells the points apart. */
const point = (second: number, accuracy = 10) => ({
  pointId: `p${second}`,
  lat: 12 + second / 10_000,
  lng: 77.5,
  accuracy,
  ts: new Date(t0 + second * 1000).toISOString(),
});
type Point = ReturnType<typeof point>;

const send = async (...points: Point[]) => {
  expect((await request(app).post(`/trips/${tripId}/locations`).set(auth).send({ points })).status).toBe(201);
};
const view = async () => (await request(app).get(`/share/${shareToken}`)).body;
const live = () =>
  vi.mocked(emitToTrip).mock.calls.filter(([, event]) => event === 'location').map(([, , data]) => (data as Point).ts);

/** Mom as an app user, who follows Riya because she joined Riya's circle. */
async function followerView() {
  const mom = await registerUser(app, {
    name: 'Mom',
    email: 'mom@example.com',
    phone: '+919811112222',
    password: 'password123',
  });
  await CircleModel.updateMany({}, { $push: { members: { userId: mom.body.user.id, joinedAt: new Date(), via: 'invite' } } });
  const me = await request(app).get('/me').set(auth);
  const userId = me.body.user.id ?? me.body.user._id;
  return (await request(app).get(`/family/people/${userId}/trip`).set({ Authorization: `Bearer ${mom.body.accessToken}` })).body;
}

describe('last seen position', () => {
  it('reconciles a location write that finishes after trip closure', async () => {
    const endedAt = new Date();
    await TripModel.updateOne({ _id: tripId }, { status: 'arrived', endedAt });
    await expect(resolveAndValidateShareLink(shareToken)).rejects.toMatchObject({ code: 'LINK_EXPIRED' });
    await ShareLinkModel.updateMany({ tripId }, { expiresAt: endedAt });
    await LocationModel.create({ ...point(1), tripId });
    expect(await keepLinksAlive(tripId)).toBeNull();
    expect(await ShareLinkModel.countDocuments({ tripId, expiresAt: { $gt: endedAt } })).toBe(0);
    const late = await LocationModel.findOne({ tripId }).orFail();
    expect(late.deleteAt?.getTime()).toBe(endedAt.getTime() + 86_400_000);
  });

  it('shows a shared SOS location before the GPS stream starts without inventing an accuracy', async () => {
    const location = { lat: 12.91, lng: 77.58 };
    const response = await request(app).post(`/trips/${tripId}/sos`).set(auth).send({ sosId: 'first', location });
    expect(response.status).toBeLessThan(300);
    const data = await view();
    expect(data.lastLocation).toMatchObject(location);
    expect(data.lastLocation.accuracy).toBeUndefined();
    expect(data.route).toEqual([]);
  });

  it('shows the newest points of a long trip, not the first 500', async () => {
    const points = Array.from({ length: 620 }, (_, i) => point(i));
    await LocationModel.insertMany(points.map((p) => ({ ...p, tripId })));

    const { lastLocation, route } = await view();
    expect(lastLocation.ts).toBe(points[619].ts);
    expect(route).toHaveLength(500);
    expect(route[0].ts).toBe(points[120].ts);
    expect(route[499].ts).toBe(points[619].ts);

    const follower = await followerView();
    expect(follower.trip.lastLocation.ts).toBe(points[619].ts);
    expect(follower.path.at(-1).lat).toBe(points[619].lat);
  });

  it('does not move back when an offline batch arrives late', async () => {
    await send(point(300));
    await send(point(100), point(110));
    expect(live()).toEqual([point(300).ts]);
    const { lastLocation, route } = await view();
    expect(lastLocation.ts).toBe(point(300).ts);
    expect(route.map((p: Point) => p.ts)).toEqual([point(100).ts, point(110).ts, point(300).ts]);
  });
});

describe('a phone clock that runs ahead', () => {
  it('keeps moving the position instead of freezing on a point from the future', async () => {
    const ahead = (ms: number, lat: number) => ({ ...point(1), pointId: `p-${lat}`, lat, ts: new Date(Date.now() + 3_600_000 + ms).toISOString() });
    await send(ahead(0, 12.1), ahead(1000, 12.2));
    await new Promise((r) => setTimeout(r, 5));
    await send({ ...point(1), pointId: 'right-clock', lat: 12.3, ts: new Date().toISOString() });
    const { lastLocation, route } = await view();
    expect(lastLocation.lat).toBe(12.3);
    expect(route.map((p: Point) => p.lat)).toEqual([12.1, 12.2, 12.3]);
  });
});

describe('rough fixes', () => {
  it('leaves out fixes rougher than 100 m', async () => {
    await send(point(10, 100));
    await send(point(20, 101));
    expect(live()).toEqual([point(10).ts]);
    const { lastLocation, route } = await view();
    expect(lastLocation.ts).toBe(point(10).ts);
    expect(route).toHaveLength(1);
  });

  it('shows a rough fix when there is no good one from the last 5 minutes', async () => {
    await send(point(0, 2000));
    expect((await view()).lastLocation).toMatchObject({ ts: point(0).ts, accuracy: 2000 });
    await send(point(10));
    await send(point(300, 400));
    expect((await view()).lastLocation.ts).toBe(point(10).ts);
    await send(point(311, 400));
    expect((await view()).lastLocation.ts).toBe(point(311).ts);
  });

  it('shows every fix in an SOS, including rough ones that arrived before it', async () => {
    await send(point(10));
    await send(point(20, 900));
    expect((await view()).lastLocation.ts).toBe(point(10).ts);

    expect((await request(app).post(`/trips/${tripId}/sos`).set(auth).send({ sosId: 's1' })).status).toBeLessThan(300);
    // Followers with the page open get the newest fix at once.
    await vi.waitFor(() => expect(live().at(-1)).toBe(point(20).ts));
    await send(point(30, 1500));
    expect(live().at(-1)).toBe(point(30).ts);
    const { lastLocation, route } = await view();
    expect(lastLocation.ts).toBe(point(30).ts);
    expect(route).toHaveLength(3);
  });
});
