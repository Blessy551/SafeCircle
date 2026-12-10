import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { emitToTrip } from '../../realtime/socket.js';
import { UserModel } from '../auth/auth.model.js';
import { CheckinModel } from '../checkins/checkins.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { LocationModel } from '../locations/locations.model.js';
import { SosEventModel } from '../sos/sosEvents.model.js';
import { OPEN_STATUSES, TripModel } from '../trips/trips.model.js';
import { getStatusLabel } from '../trips/trips.service.js';
import { ResponderAckModel, type ResponseKind } from '../share/responderAck.model.js';
import { FamilyGroupModel, NotificationModel, type NotificationKind, type TripNotificationKind } from './family.model.js';

const RECENT_MS = 12 * 60 * 60 * 1000;
// No 0/O or 1/I, so codes are easy to read out loud.
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

type Via = 'circle' | 'family';

function newCode(): string {
  const bytes = crypto.randomBytes(6);
  return Array.from(bytes, (b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');
}

async function groupsFor(userId: string) {
  return FamilyGroupModel.find({ memberIds: userId });
}

export async function listGroups(userId: string) {
  const groups = await groupsFor(userId);
  const ids = [...new Set(groups.flatMap((g) => g.memberIds.map(String)))];
  const users = await UserModel.find({ _id: { $in: ids } }).select('name');
  const names = new Map(users.map((u) => [String(u._id), u.name]));
  return groups.map((g) => ({
    id: String(g._id),
    name: g.name,
    code: g.code,
    members: g.memberIds.map((m) => ({
      userId: String(m),
      name: names.get(String(m)) ?? 'Member',
      isYou: String(m) === userId,
    })),
  }));
}

export async function createGroup(userId: string, name: string) {
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      const group = await FamilyGroupModel.create({ name, code: newCode(), memberIds: [userId] });
      return (await listGroups(userId)).find((g) => g.id === String(group._id))!;
    } catch (err) {
      if ((err as { code?: number })?.code !== 11000) throw err;
    }
  }
  throw new AppError(500, 'CODE_FAILED', 'Could not create a family code. Please try again.');
}

export async function joinGroup(userId: string, code: string) {
  const group = await FamilyGroupModel.findOneAndUpdate(
    { code: code.trim().toUpperCase() },
    { $addToSet: { memberIds: userId } },
    { new: true },
  );
  if (!group) throw new AppError(404, 'FAMILY_NOT_FOUND', 'No family matches that code. Check it and try again.');
  return (await listGroups(userId)).find((g) => g.id === String(group._id))!;
}

export async function leaveGroup(userId: string, groupId: string): Promise<void> {
  if (!mongoose.Types.ObjectId.isValid(groupId)) throw new AppError(400, 'INVALID_ID', 'Invalid family id.');
  const group = await FamilyGroupModel.findOneAndUpdate(
    { _id: groupId, memberIds: userId },
    { $pull: { memberIds: userId } },
    { new: true },
  );
  if (!group) throw new AppError(404, 'FAMILY_NOT_FOUND', 'Family not found.');
  if (group.memberIds.length === 0) await group.deleteOne();
}

/** Users who may follow `userId`: people whose email is in one of their circles, plus family group members. */
/** Accounts whose email matches a contact in any of `userId`'s circles. */
async function circleContactUserIds(userId: string): Promise<string[]> {
  const circles = await CircleModel.find({ ownerId: userId }).select('_id');
  const contacts = await ContactModel.find({ circleId: { $in: circles.map((c) => c._id) } }).select('email');
  const byEmail = await UserModel.find({ email: { $in: contacts.map((c) => c.email) } }).select('_id');
  return byEmail.map((u) => String(u._id));
}

/**
 * People who share a circle with `userId` after accepting its invite: the owner and the other
 * members of every circle the user belongs to, and the members of every circle they own.
 * Unlike a one-way contact link, this goes both ways, like a family group.
 */
async function circleMateIds(userId: string): Promise<string[]> {
  const circles = await CircleModel.find({ $or: [{ ownerId: userId }, { memberIds: userId }] }).select('ownerId memberIds');
  return circles.flatMap((c) => [String(c.ownerId), ...c.memberIds.map(String)]).filter((id) => id !== userId);
}

export async function followersOf(userId: string): Promise<string[]> {
  const groups = await groupsFor(userId);
  const ids = new Set([
    ...(await circleContactUserIds(userId)),
    ...(await circleMateIds(userId)),
    ...groups.flatMap((g) => g.memberIds.map(String)),
  ]);
  ids.delete(userId);
  return [...ids];
}

/** People `userId` may follow, with how they are linked. The inverse of followersOf. */
export async function followedBy(userId: string): Promise<Map<string, Set<Via>>> {
  const out = new Map<string, Set<Via>>();
  const add = (id: string, via: Via) => {
    if (id === userId) return;
    if (!out.has(id)) out.set(id, new Set());
    out.get(id)!.add(via);
  };

  const me = await UserModel.findById(userId).select('email');
  if (me) {
    const contacts = await ContactModel.find({ email: me.email }).select('circleId');
    const circles = await CircleModel.find({ _id: { $in: contacts.map((c) => c.circleId) } }).select('ownerId');
    circles.forEach((c) => add(String(c.ownerId), 'circle'));
  }
  (await circleMateIds(userId)).forEach((id) => add(id, 'circle'));
  (await groupsFor(userId)).forEach((g) => g.memberIds.forEach((m) => add(String(m), 'family')));
  return out;
}

async function assertCanFollow(viewerId: string, personId: string): Promise<void> {
  if (!(await followedBy(viewerId)).has(personId)) {
    throw new AppError(404, 'PERSON_NOT_FOUND', 'This person does not share their trips with you.');
  }
}

/** A trip under duress comes first: the traveller may have been made to start a new one. */
async function openTripFor(personId: string) {
  const open = { userId: personId, status: { $in: OPEN_STATUSES } };
  return (
    (await TripModel.findOne({ ...open, duress: { $ne: null } }).sort({ startedAt: -1 })) ??
    (await TripModel.findOne(open).sort({ startedAt: -1 }))
  );
}

async function currentTripFor(personId: string) {
  const open = await openTripFor(personId);
  if (open) return open;
  return TripModel.findOne({ userId: personId, endedAt: { $gte: new Date(Date.now() - RECENT_MS) } }).sort({
    endedAt: -1,
  });
}

interface KnownLocation {
  lat: number;
  lng: number;
  ts: Date;
}

/**
 * Where the person was last seen: the newest tracked point, or the position sent with an SOS if
 * that is newer (or if tracking has not produced a point yet). Without this, a viewer of an SOS
 * saw "waiting for the first location" even though the SOS itself carried coordinates.
 */
async function lastKnownLocation(tripId: unknown): Promise<KnownLocation | null> {
  const [point, sos] = await Promise.all([
    LocationModel.findOne({ tripId }).sort({ ts: -1 }),
    SosEventModel.findOne({ tripId, location: { $ne: null } }).sort({ ts: -1 }),
  ]);
  const fromPoint = point ? { lat: point.lat, lng: point.lng, ts: point.ts } : null;
  const fromSos = sos?.location ? { lat: sos.location.lat, lng: sos.location.lng, ts: sos.ts } : null;
  if (fromPoint && fromSos) return fromSos.ts > fromPoint.ts ? fromSos : fromPoint;
  return fromPoint ?? fromSos;
}

function tripSummary(trip: NonNullable<Awaited<ReturnType<typeof currentTripFor>>>, last: KnownLocation | null) {
  return {
    id: String(trip._id),
    status: trip.status,
    statusLabel: getStatusLabel(trip.status),
    open: OPEN_STATUSES.includes(trip.status),
    silent: Boolean(trip.duress),
    destination: trip.destination,
    expectedArrival: trip.expectedArrival,
    startedAt: trip.startedAt,
    endedAt: trip.endedAt ?? null,
    lastLocation: last ? { lat: last.lat, lng: last.lng, ts: last.ts } : null,
  };
}

/** Status card data for everyone the user follows. */
export async function familyStatus(userId: string) {
  const people = await followedBy(userId);
  const users = await UserModel.find({ _id: { $in: [...people.keys()] } }).select('name');
  const result = await Promise.all(
    users.map(async (u) => {
      const trip = await currentTripFor(String(u._id));
      const last = trip ? await lastKnownLocation(trip._id) : null;
      return {
        userId: String(u._id),
        name: u.name,
        via: [...(people.get(String(u._id)) ?? [])],
        trip: trip ? tripSummary(trip, last) : null,
      };
    }),
  );
  // Anyone who needs help first, then people on a trip, then the rest by name.
  const rank = (p: (typeof result)[number]) =>
    !p.trip ? 3 : p.trip.status === 'sos' || p.trip.status === 'alert' ? 0 : p.trip.open ? 1 : 2;
  return result.sort((a, b) => rank(a) - rank(b) || a.name.localeCompare(b.name));
}

/** One person's current trip with the route so far, for the in-app map. */
export async function personTrip(viewerId: string, personId: string) {
  if (!mongoose.Types.ObjectId.isValid(personId)) throw new AppError(400, 'INVALID_ID', 'Invalid person id.');
  await assertCanFollow(viewerId, personId);
  const user = await UserModel.findById(personId).select('name phone');
  const trip = await currentTripFor(personId);
  if (!user || !trip) return { name: user?.name ?? 'Member', phone: user?.phone ?? null, trip: null, path: [], responses: [] };
  const [points, last, acks] = await Promise.all([
    LocationModel.find({ tripId: trip._id }).sort({ ts: 1 }).limit(500),
    lastKnownLocation(trip._id),
    ResponderAckModel.find({ tripId: trip._id }).sort({ at: -1 }),
  ]);
  return {
    name: user.name,
    phone: user.phone,
    trip: tripSummary(trip, last),
    path: points.map((p) => ({ lat: p.lat, lng: p.lng })),
    responses: acks.map((a) => responseJson(a, viewerId)),
  };
}

function responseJson(a: { contactId: unknown; contactName: string; kind: ResponseKind; at: Date }, viewerId: string) {
  return {
    name: a.contactName,
    kind: a.kind,
    at: a.at,
    // In-app responders are stored under their user id (see respondToPerson).
    isYou: String(a.contactId) === viewerId,
  };
}

const NOTICE_TEXT: Record<TripNotificationKind, (name: string, dest: string) => string> = {
  trip_started: (n, d) => `${n} started a trip to ${d}.`,
  sos: (n) => `${n} pressed SOS. Call them now.`,
  missed_checkin: (n, d) => `${n} has not confirmed arrival at ${d}.`,
  arrived: (n, d) => `${n} arrived safely at ${d}.`,
};

/** Creates one in-app notice per follower. Safe to call twice for the same event. */
export async function notifyFollowers(tripId: string, kind: TripNotificationKind): Promise<void> {
  const trip = await TripModel.findById(tripId);
  if (!trip) return;
  const owner = await UserModel.findById(trip.userId).select('name');
  const followers = await followersOf(String(trip.userId));
  if (followers.length === 0) return;
  const name = owner?.name ?? 'Someone in your family';
  const silent = kind === 'sos' && Boolean(trip.duress);
  const text =
    silent
      ? `Silent SOS: ${name} may be in danger. Do not call or text them.`
      : NOTICE_TEXT[kind](name, trip.destination.label);
  const news = { text, readAt: null, createdAt: new Date() };
  await NotificationModel.bulkWrite(
    followers.map((id) => new mongoose.Types.ObjectId(id)).map((uid) => ({
      updateOne: {
        filter: { userId: uid, kind, tripId: trip._id },
        // A silent SOS replaces an earlier "call them now" notice for the same trip.
        update: silent
          ? { $set: news, $setOnInsert: { fromUserId: trip.userId } }
          : { $setOnInsert: { fromUserId: trip.userId, ...news } },
        upsert: true,
      },
    })),
  );
}

/**
 * Tells the owner and the people still in the owner's circles that a contact was removed.
 * In-app only: alerts (email/SMS) are tied to a trip, so there is no trip-less alert path.
 */
export async function notifyContactRemoved(ownerId: string, contactName: string): Promise<void> {
  const owner = await UserModel.findById(ownerId).select('name');
  if (!owner) return;
  const recipients = new Set([ownerId, ...(await circleContactUserIds(ownerId))]);
  const text = `${contactName} was removed from ${owner.name}'s circle.`;
  const createdAt = new Date();
  await NotificationModel.insertMany(
    [...recipients].map((id) => ({
      userId: new mongoose.Types.ObjectId(id),
      kind: 'contact_removed' as const,
      fromUserId: owner._id,
      tripId: null,
      text,
      readAt: null,
      createdAt,
    })),
  );
}

const RESPONSE_NOTICE: Record<ResponseKind, { kind: NotificationKind; text: (name: string) => string }> = {
  on_my_way: { kind: 'on_the_way', text: (n) => `${n} is on the way.` },
  checking: { kind: 'contact_checking', text: (n) => `${n} is checking on you.` },
  reached: { kind: 'contact_reached', text: (n) => `${n} has reached you.` },
};

/** Tells the trip owner in the app how a contact responded. Once per (trip, contact, response). */
export async function notifyContactResponse(
  tripId: string,
  contactId: string,
  contactName: string,
  response: ResponseKind,
): Promise<void> {
  const trip = await TripModel.findById(tripId).select('userId duress');
  // Under duress the traveller's phone must not show that anyone was alerted.
  if (!trip || trip.duress) return;
  const contact = new mongoose.Types.ObjectId(contactId);
  const { kind, text } = RESPONSE_NOTICE[response];
  await NotificationModel.updateOne(
    { userId: trip.userId, kind, tripId: trip._id, contactId: contact },
    {
      $setOnInsert: {
        userId: trip.userId,
        kind,
        tripId: trip._id,
        contactId: contact,
        // No account stands behind a contact, so the notice is "from" the owner's own trip.
        fromUserId: trip.userId,
        text: text(contactName),
        readAt: null,
        createdAt: new Date(),
      },
    },
    { upsert: true },
  );
}

export async function listNotifications(userId: string) {
  const items = await NotificationModel.find({ userId }).sort({ createdAt: -1 }).limit(30);
  return {
    unread: items.filter((n) => !n.readAt).length,
    notifications: items.map((n) => ({
      id: String(n._id),
      kind: n.kind,
      text: n.text,
      fromUserId: String(n.fromUserId),
      tripId: n.tripId ? String(n.tripId) : null,
      createdAt: n.createdAt,
      read: Boolean(n.readAt),
    })),
  };
}

export async function markAllRead(userId: string): Promise<void> {
  await NotificationModel.updateMany({ userId, readAt: null }, { $set: { readAt: new Date() } });
}

/**
 * Accounts that should get an email and SMS when `ownerId` needs help: their family-group members
 * and the people who share a circle with them. Anyone already reached as a circle contact (same
 * email) is left out so nobody gets it twice.
 */
export async function followerAlertRecipients(
  ownerId: string,
  alreadyReachedEmails: Set<string>,
): Promise<Array<{ userId: string; name: string; email: string; phone: string }>> {
  const groups = await groupsFor(ownerId);
  const ids = [
    ...new Set([...groups.flatMap((g) => g.memberIds.map(String)), ...(await circleMateIds(ownerId))]),
  ].filter((id) => id !== ownerId);
  if (ids.length === 0) return [];
  const users = await UserModel.find({ _id: { $in: ids } }).select('name email phone');
  return users
    .filter((u) => !alreadyReachedEmails.has(u.email))
    .map((u) => ({ userId: String(u._id), name: u.name, email: u.email, phone: u.phone }));
}

const FAN_OUT_TEXT: Record<ResponseKind, (responder: string, owner: string) => string> = {
  on_my_way: (r, o) => `${r} is on the way to ${o}.`,
  checking: (r, o) => `${r} is checking on ${o}.`,
  reached: (r, o) => `${r} has reached ${o}.`,
};

const YOU_TEXT: Record<ResponseKind, (owner: string) => string> = {
  on_my_way: (o) => `You said you are on the way to ${o}.`,
  checking: (o) => `You said you are checking on ${o}.`,
  reached: (o) => `You said you have reached ${o}.`,
};

/**
 * A follower (family member or circle contact with an account) tells everyone they are helping.
 * The answer is stored with the trip's other responses, so the share-link page, the owner's live
 * trip screen and the other followers all see it. Only an open trip can be responded to.
 *
 * Responders are stored in `ResponderAck` under their user id in place of a contact id: the two
 * never collide, and it keeps one list of "who is helping" without a schema migration.
 */
export async function respondToPerson(viewerId: string, personId: string, kind: ResponseKind) {
  if (!mongoose.Types.ObjectId.isValid(personId)) throw new AppError(400, 'INVALID_ID', 'Invalid person id.');
  await assertCanFollow(viewerId, personId);
  const trip = await openTripFor(personId);
  if (!trip) throw new AppError(409, 'NO_OPEN_TRIP', 'This person has no trip in progress, so there is nothing to respond to.');
  const viewer = await UserModel.findById(viewerId).select('name');
  if (!viewer) throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');

  const ack = await ResponderAckModel.findOneAndUpdate(
    { tripId: trip._id, contactId: viewer._id },
    { $set: { contactName: viewer.name, kind, at: new Date() } },
    { upsert: true, new: true },
  );
  emitToTrip(trip, 'ack', { contactName: ack.contactName, kind: ack.kind, at: ack.at.toISOString() });
  eventBus.emit('follower.responded', {
    tripId: String(trip._id),
    responderId: viewerId,
    responderName: viewer.name,
    kind,
  });
  return { response: responseJson(ack, viewerId) };
}

/** Tells everyone else who follows the traveller that `responderId` is helping. */
export async function notifyFamilyOfResponse(
  tripId: string,
  responderId: string,
  responderName: string,
  kind: ResponseKind,
): Promise<void> {
  const trip = await TripModel.findById(tripId);
  if (!trip) return;
  const owner = await UserModel.findById(trip.userId).select('name');
  const recipients = (await followersOf(String(trip.userId))).filter((id) => id !== responderId);
  if (recipients.length === 0) return;
  const text = FAN_OUT_TEXT[kind](responderName, owner?.name ?? 'them');
  const { kind: noticeKind } = RESPONSE_NOTICE[kind];
  const responder = new mongoose.Types.ObjectId(responderId);
  await NotificationModel.bulkWrite(
    recipients.map((id) => ({
      updateOne: {
        filter: { userId: new mongoose.Types.ObjectId(id), kind: noticeKind, tripId: trip._id, contactId: responder },
        update: {
          $setOnInsert: {
            userId: new mongoose.Types.ObjectId(id),
            kind: noticeKind,
            tripId: trip._id,
            contactId: responder,
            fromUserId: trip.userId,
            text,
            readAt: null,
            createdAt: new Date(),
          },
        },
        upsert: true,
      },
    })),
  );
}

const ACTIVITY_WINDOW_MS = 48 * 60 * 60 * 1000;
const MAX_ACTIVITY_TRIPS = 30;

export interface ActivityEvent {
  type: 'trip_started' | 'sos' | 'missed_checkin' | 'response' | 'arrived' | 'cancelled' | 'expired';
  at: Date;
  text: string;
}

/**
 * Trip activity for everyone the user follows: each open trip and each trip from the last 48
 * hours, with what happened on it (started, SOS, missed check-in, who responded, how it ended).
 */
export async function activityFeed(userId: string) {
  const people = await followedBy(userId);
  const ids = [...people.keys()];
  if (ids.length === 0) return { trips: [] };

  const since = new Date(Date.now() - ACTIVITY_WINDOW_MS);
  const [users, trips] = await Promise.all([
    UserModel.find({ _id: { $in: ids } }).select('name'),
    TripModel.find({
      userId: { $in: ids },
      $or: [{ status: { $in: OPEN_STATUSES } }, { startedAt: { $gte: since } }],
    })
      .sort({ startedAt: -1 })
      .limit(MAX_ACTIVITY_TRIPS),
  ]);
  const names = new Map(users.map((u) => [String(u._id), u.name]));
  const tripIds = trips.map((t) => t._id);
  const [sosEvents, checkins, acks] = await Promise.all([
    SosEventModel.find({ tripId: { $in: tripIds } }),
    CheckinModel.find({ tripId: { $in: tripIds }, result: 'missed' }),
    ResponderAckModel.find({ tripId: { $in: tripIds } }),
  ]);

  const result = await Promise.all(
    trips.map(async (trip) => {
      const who = names.get(String(trip.userId)) ?? 'Someone';
      const events: ActivityEvent[] = [];
      events.push(
        trip.emergencySosId
          ? { type: 'trip_started', at: trip.startedAt, text: `${who} pressed SOS with no trip running.` }
          : { type: 'trip_started', at: trip.startedAt, text: `${who} started a trip to ${trip.destination.label}.` },
      );
      for (const e of sosEvents.filter((x) => String(x.tripId) === String(trip._id))) {
        events.push({ type: 'sos', at: e.ts, text: trip.duress && e.triggeredBy === 'quiet' ? `${who} sent a silent SOS.` : `${who} pressed SOS.` });
      }
      for (const c of checkins.filter((x) => String(x.tripId) === String(trip._id))) {
        events.push({ type: 'missed_checkin', at: c.promptedAt, text: `${who} did not answer a check-in.` });
      }
      for (const a of acks.filter((x) => String(x.tripId) === String(trip._id))) {
        const text = String(a.contactId) === userId ? YOU_TEXT[a.kind](who) : FAN_OUT_TEXT[a.kind](a.contactName, who);
        events.push({ type: 'response', at: a.at, text });
      }
      if (trip.endedAt && (trip.status === 'arrived' || trip.status === 'cancelled' || trip.status === 'expired')) {
        const ended = {
          arrived: `${who} arrived safely at ${trip.destination.label}.`,
          cancelled: `${who} cancelled the trip.`,
          expired: `The trip ended without ${who} confirming arrival.`,
        }[trip.status];
        events.push({ type: trip.status, at: trip.endedAt, text: ended });
      }
      events.sort((a, b) => b.at.getTime() - a.at.getTime());
      const last = await lastKnownLocation(trip._id);
      return {
        person: { userId: String(trip.userId), name: who, via: [...(people.get(String(trip.userId)) ?? [])] },
        trip: tripSummary(trip, last),
        events,
      };
    }),
  );

  // People who need help first, then trips in progress, then finished ones, newest first.
  const rank = (t: (typeof result)[number]) =>
    t.trip.status === 'sos' || t.trip.status === 'alert' ? 0 : t.trip.open ? 1 : 2;
  return {
    trips: result.sort((a, b) => rank(a) - rank(b) || new Date(b.trip.startedAt).getTime() - new Date(a.trip.startedAt).getTime()),
  };
}

/** Tells someone they were added to a circle and can accept. */
export async function notifyCircleInvite(circleId: string, inviteeId: string, inviterId: string): Promise<void> {
  const [circle, inviter] = await Promise.all([CircleModel.findById(circleId).select('name'), UserModel.findById(inviterId).select('name')]);
  if (!circle || !inviter) return;
  await NotificationModel.create({
    userId: new mongoose.Types.ObjectId(inviteeId),
    kind: 'circle_invite',
    fromUserId: inviter._id,
    tripId: null,
    text: `${inviter.name} added you to their circle "${circle.name}". Accept to see each other's trips.`,
    readAt: null,
    createdAt: new Date(),
  });
}

/** Tells the owner and the other members that someone joined or left. */
export async function notifyCircleChange(circleId: string, userId: string, change: 'joined' | 'left'): Promise<void> {
  const [circle, user] = await Promise.all([CircleModel.findById(circleId), UserModel.findById(userId).select('name')]);
  if (!circle || !user) return;
  const recipients = [String(circle.ownerId), ...circle.memberIds.map(String)].filter((id) => id !== userId);
  if (recipients.length === 0) return;
  const text = change === 'joined' ? `${user.name} joined "${circle.name}".` : `${user.name} left "${circle.name}".`;
  const createdAt = new Date();
  await NotificationModel.insertMany(
    recipients.map((id) => ({
      userId: new mongoose.Types.ObjectId(id),
      kind: change === 'joined' ? ('circle_joined' as const) : ('circle_left' as const),
      fromUserId: user._id,
      tripId: null,
      text,
      readAt: null,
      createdAt,
    })),
  );
}
