import bcrypt from 'bcrypt';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { newUuid, randomToken } from '../../lib/ids.js';
import { decryptToken } from '../../lib/tokenCrypto.js';
import { env } from '../../config/env.js';
import { TimerModel } from '../../timers/timers.model.js';
import { processDueTimers } from '../../timers/worker.js';
import { UserModel } from '../auth/auth.model.js';
import { issueSession } from '../auth/auth.service.js';
import { CircleModel } from '../circles/circles.model.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { FamilyGroupModel } from '../family/family.model.js';
import { recordLocations } from '../locations/locations.service.js';
import { startDemoMover, stopDemoMover } from './demo.mover.js';
import { ShareLinkModel } from '../share/share.model.js';
import { triggerSos } from '../sos/sos.service.js';
import { type ITrip, TripModel, type TripStatus } from '../trips/trips.model.js';
import { arriveTrip, deleteTrip, getStatusLabel, startTrip } from '../trips/trips.service.js';

import { DEMO_DOMAIN } from '../../lib/demo.js';

export { DEMO_DOMAIN };

export type PersonaId = 'student' | 'parent' | 'brother' | 'friend';

export const PERSONAS: Array<{
  id: PersonaId;
  name: string;
  title: string;
  description: string;
  opens: 'app' | 'link';
}> = [
  {
    id: 'student',
    name: 'Ananya Rao',
    title: 'Student',
    description: 'Starts trips, answers check-ins and can send SOS.',
    opens: 'app',
  },
  {
    id: 'parent',
    name: 'Meera Rao',
    title: 'Parent',
    description: "In Ananya's circle. Sees her trips in the app and gets notifications.",
    opens: 'app',
  },
  {
    id: 'brother',
    name: 'Rohan Rao',
    title: 'Brother',
    description: 'In the Rao family group. Sees everyone in the family in the app.',
    opens: 'app',
  },
  {
    id: 'friend',
    name: 'Kiran Shah',
    title: 'Friend (responder)',
    description: 'Same link as a watcher, plus an "I am on my way" button.',
    opens: 'link',
  },
];

const STUDENT = { name: 'Ananya Rao', email: `student@${DEMO_DOMAIN}`, phone: '+919800000100' };
const APP_USERS: Record<'student' | 'parent' | 'brother', { name: string; email: string; phone: string }> = {
  student: STUDENT,
  parent: { name: 'Meera Rao', email: `parent@${DEMO_DOMAIN}`, phone: '+919800000101' },
  brother: { name: 'Rohan Rao', email: `brother@${DEMO_DOMAIN}`, phone: '+919800000103' },
};
const FAMILY_NAME = 'Rao family';
export const DEMO_FAMILY_CODE = 'RAOFAM';
const CONTACTS = [
  {
    persona: 'parent' as const,
    name: 'Meera Rao',
    relationship: 'Mother',
    email: `parent@${DEMO_DOMAIN}`,
    phone: '+919800000101',
    role: 'watcher' as const,
  },
  {
    persona: 'friend' as const,
    name: 'Kiran Shah',
    relationship: 'Friend',
    email: `friend@${DEMO_DOMAIN}`,
    phone: '+919800000102',
    role: 'responder' as const,
  },
];

// Koramangala to MG Road, Bengaluru.
const ORIGIN = { lat: 12.9352, lng: 77.6245 };
const DESTINATION = { lat: 12.9716, lng: 77.5946, label: 'College library' };
const OPEN_STATUSES: TripStatus[] = ['active', 'checkin_due', 'alert', 'sos'];
const CHECKIN_TIMERS = ['eta_due', 'checkin_reprompt', 'checkin_buddy', 'checkin_alert'] as const;

export const SCENARIOS: Array<{ id: string; title: string; description: string }> = [
  { id: 'normal_trip', title: 'Normal trip', description: 'A fresh trip with live location shared to the circle.' },
  { id: 'checkin_due', title: 'Check-in due', description: 'The arrival time passes and the app asks "Are you safe?".' },
  { id: 'missed_checkin', title: 'Missed check-in', description: 'Nobody answers. The buddy is nudged, then the circle is alerted.' },
  { id: 'off_route', title: 'Off route', description: 'The trip drifts away from the usual path and a check-in is asked.' },
  { id: 'sos', title: 'SOS', description: 'The SOS button is pressed. Every contact is alerted.' },
  { id: 'duress', title: 'Duress PIN', description: 'The duress PIN is entered. A silent SOS goes out.' },
  { id: 'arrived_safe', title: 'Arrived safe', description: 'The trip ends safely and the circle is told.' },
  { id: 'reset', title: 'Reset demo', description: 'Deletes all demo trips and starts clean.' },
];

async function ensureUser(info: { name: string; email: string; phone: string }): Promise<string> {
  let user = await UserModel.findOne({ email: info.email });
  if (!user) {
    user = await UserModel.create({
      ...info,
      emailVerified: true,
      // Demo accounts sign in through /demo/login only; this password is never shown.
      passwordHash: await bcrypt.hash(randomToken(24), 10),
    });
  }
  return String(user._id);
}

async function ensureDemoData(): Promise<{ userId: string; circleId: string; ids: Record<string, string> }> {
  const ids: Record<string, string> = {};
  for (const [key, info] of Object.entries(APP_USERS)) ids[key] = await ensureUser(info);
  const userId = ids.student;

  // Ananya and Rohan share a family group. Meera follows Ananya through Ananya's circle.
  const group = await FamilyGroupModel.findOne({ code: DEMO_FAMILY_CODE, memberIds: { $all: [userId, ids.brother] } });
  if (!group) {
    await FamilyGroupModel.updateOne(
      { code: DEMO_FAMILY_CODE },
      { $set: { name: FAMILY_NAME }, $addToSet: { memberIds: { $each: [userId, ids.brother] } } },
      { upsert: true },
    );
  }

  let circle = await CircleModel.findOne({ ownerId: userId, name: 'Family' });
  if (!circle) circle = await CircleModel.create({ ownerId: userId, name: 'Family' });

  for (const c of CONTACTS) {
    await ContactModel.updateOne(
      { circleId: circle._id, email: c.email },
      {
        $setOnInsert: {
          circleId: circle._id,
          name: c.name,
          relationship: c.relationship,
          email: c.email,
          phone: c.phone,
          role: c.role,
        },
      },
      { upsert: true },
    );
  }
  return { userId, circleId: String(circle._id), ids };
}

export async function linksForTrip(trip: ITrip) {
  const links = await ShareLinkModel.find({ tripId: trip._id, revokedAt: null });
  const contacts = await ContactModel.find({ _id: { $in: links.map((l) => l.contactId) } });
  return links.flatMap((l) => {
    const contact = contacts.find((c) => String(c._id) === String(l.contactId));
    const persona = CONTACTS.find((c) => c.email === contact?.email)?.persona;
    const token = l.tokenEnc ? decryptToken(l.tokenEnc) : null;
    if (!contact || !persona || !token) return [];
    return [{ persona, name: contact.name, role: contact.role, url: `${env.WEB_BASE_URL}/t/${token}` }];
  });
}

async function deleteDemoTrips(userId: string, onlyOpen: boolean): Promise<void> {
  const trips = await TripModel.find({
    userId,
    ...(onlyOpen ? { status: { $in: OPEN_STATUSES } } : {}),
  });
  for (const t of trips) {
    stopDemoMover(String(t._id));
    await deleteTrip(userId, String(t._id), { evenIfOpen: true });
  }
}

async function freshTrip(userId: string, circleId: string): Promise<ITrip> {
  await deleteDemoTrips(userId, true);
  const buddy = await ContactModel.findOne({ circleId, role: 'responder' });
  const { trip } = await startTrip(userId, {
    circleId,
    buddyContactId: buddy ? String(buddy._id) : null,
    origin: ORIGIN,
    destination: DESTINATION,
    expectedArrival: new Date(Date.now() + 30 * 60 * 1000).toISOString(),
  });
  await addPoints(userId, trip, [
    [12.9352, 77.6245],
    [12.9421, 77.6189],
    [12.9493, 77.6127],
  ]);
  // From here the trip keeps travelling toward the destination on its own.
  await startDemoMover(String(trip._id), { fromPoint: { lat: 12.9493, lng: 77.6127 } });
  return trip;
}

async function addPoints(userId: string, trip: ITrip, coords: Array<[number, number]>) {
  const start = Date.now() - coords.length * 30_000;
  await recordLocations(
    userId,
    String(trip._id),
    coords.map(([lat, lng], i) => ({
      pointId: newUuid(),
      lat,
      lng,
      accuracy: 12,
      ts: new Date(start + i * 30_000).toISOString(),
    })),
  );
}

async function currentStatus(tripId: string): Promise<TripStatus | null> {
  const trip = await TripModel.findById(tripId);
  return trip?.status ?? null;
}

/** Moves the trip's pending check-in timers to now and runs them, until the trip reaches `target`. */
async function fastForward(tripId: string, target: TripStatus): Promise<void> {
  for (let i = 0; i < 6; i++) {
    if ((await currentStatus(tripId)) === target) return;
    await TimerModel.updateMany(
      { tripId, status: 'pending', type: { $in: CHECKIN_TIMERS } },
      { $set: { dueAt: new Date(0) } },
    );
    await processDueTimers();
  }
}

async function waitForStatus(tripId: string, target: TripStatus, timeoutMs = 3000): Promise<void> {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if ((await currentStatus(tripId)) === target) return;
    await new Promise((r) => setTimeout(r, 50));
  }
}

export async function demoLogin(persona: PersonaId) {
  const { userId, circleId, ids } = await ensureDemoData();
  if (persona !== 'friend') {
    return { opens: 'app' as const, ...(await issueSession(ids[persona])) };
  }

  const open = await TripModel.findOne({ userId, status: { $in: OPEN_STATUSES } }).sort({ startedAt: -1 });
  const trip: ITrip = open ?? (await freshTrip(userId, circleId));
  const link = (await linksForTrip(trip)).find((l) => l.persona === persona);
  if (!link) {
    throw new AppError(500, 'DEMO_LINK_MISSING', 'Could not find the demo link. Try the reset scenario.');
  }
  return { opens: 'link' as const, url: link.url, tripId: String(trip._id) };
}

/** Any demo account may run scenarios; they always act on the demo student's trips. */
async function assertDemoUser(callerId: string): Promise<{ userId: string; circleId: string }> {
  const user = await UserModel.findById(callerId);
  if (!user || !user.email.endsWith(`@${DEMO_DOMAIN}`)) {
    throw new AppError(403, 'NOT_DEMO_USER', 'Test scenarios only run on demo accounts.');
  }
  const { userId, circleId } = await ensureDemoData();
  return { userId, circleId };
}

export async function runScenario(callerId: string, scenarioId: string) {
  const scenario = SCENARIOS.find((s) => s.id === scenarioId);
  if (!scenario) throw new AppError(404, 'SCENARIO_NOT_FOUND', 'Unknown test scenario.');
  const { userId, circleId } = await assertDemoUser(callerId);

  if (scenarioId === 'reset') {
    await deleteDemoTrips(userId, false);
    return { scenario: scenario.id, message: 'Demo trips deleted.', isOwnTrip: callerId === userId, trip: null, links: [] };
  }

  const trip = await freshTrip(userId, circleId);
  const tripId = String(trip._id);

  switch (scenarioId) {
    case 'checkin_due':
      await fastForward(tripId, 'checkin_due');
      break;
    case 'missed_checkin':
      await fastForward(tripId, 'alert');
      break;
    case 'off_route':
      await addPoints(userId, trip, [
        [12.9555, 77.6402],
        [12.9601, 77.6488],
      ]);
      // Keep drifting away from the line instead of snapping back onto it.
      await startDemoMover(tripId, { mode: 'off_route', fromPoint: { lat: 12.9601, lng: 77.6488 } });
      eventBus.emit('risk.detected', {
        tripId,
        type: 'deviation',
        details: { source: 'demo', distanceM: 1800 },
        detectedAt: new Date(),
      });
      await waitForStatus(tripId, 'checkin_due');
      break;
    case 'sos':
      await triggerSos(userId, tripId, { sosId: `demo-${newUuid()}`, triggeredBy: 'button', location: ORIGIN });
      break;
    case 'duress':
      await triggerSos(userId, tripId, { sosId: `demo-${newUuid()}`, triggeredBy: 'quiet', location: ORIGIN });
      break;
    case 'arrived_safe':
      stopDemoMover(tripId);
      await arriveTrip(userId, tripId);
      break;
    default:
      break;
  }

  const latest = (await TripModel.findById(tripId)) ?? trip;
  return {
    scenario: scenario.id,
    message: `${scenario.title}: Ananya's trip is now "${getStatusLabel(latest.status)}".`,
    isOwnTrip: callerId === userId,
    trip: { ...latest.toJSON(), isDemo: true },
    links: await linksForTrip(latest),
  };
}
