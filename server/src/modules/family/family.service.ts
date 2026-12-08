import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { AppError } from '../../lib/errors.js';
import { UserModel } from '../auth/auth.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { LocationModel } from '../locations/locations.model.js';
import { TripModel, type TripStatus } from '../trips/trips.model.js';
import { getStatusLabel } from '../trips/trips.service.js';
import type { ResponseKind } from '../share/responderAck.model.js';
import { FamilyGroupModel, NotificationModel, type NotificationKind, type TripNotificationKind } from './family.model.js';

const OPEN_STATUSES: TripStatus[] = ['active', 'checkin_due', 'alert', 'sos'];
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

export async function followersOf(userId: string): Promise<string[]> {
  const groups = await groupsFor(userId);
  const ids = new Set([...(await circleContactUserIds(userId)), ...groups.flatMap((g) => g.memberIds.map(String))]);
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
  (await groupsFor(userId)).forEach((g) => g.memberIds.forEach((m) => add(String(m), 'family')));
  return out;
}

async function assertCanFollow(viewerId: string, personId: string): Promise<void> {
  if (!(await followedBy(viewerId)).has(personId)) {
    throw new AppError(404, 'PERSON_NOT_FOUND', 'This person does not share their trips with you.');
  }
}

async function currentTripFor(personId: string) {
  const open = await TripModel.findOne({ userId: personId, status: { $in: OPEN_STATUSES } }).sort({ startedAt: -1 });
  if (open) return open;
  return TripModel.findOne({ userId: personId, endedAt: { $gte: new Date(Date.now() - RECENT_MS) } }).sort({
    endedAt: -1,
  });
}

function tripSummary(trip: NonNullable<Awaited<ReturnType<typeof currentTripFor>>>, last: { lat: number; lng: number; ts: Date } | null) {
  return {
    id: String(trip._id),
    status: trip.status,
    statusLabel: getStatusLabel(trip.status),
    open: OPEN_STATUSES.includes(trip.status),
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
      const last = trip ? await LocationModel.findOne({ tripId: trip._id }).sort({ ts: -1 }) : null;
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
  if (!user || !trip) return { name: user?.name ?? 'Member', phone: user?.phone ?? null, trip: null, path: [] };
  const points = await LocationModel.find({ tripId: trip._id }).sort({ ts: 1 }).limit(500);
  const last = points.length > 0 ? points[points.length - 1] : null;
  return {
    name: user.name,
    phone: user.phone,
    trip: tripSummary(trip, last),
    path: points.map((p) => ({ lat: p.lat, lng: p.lng })),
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
  const text = NOTICE_TEXT[kind](owner?.name ?? 'Someone in your family', trip.destination.label);
  await NotificationModel.bulkWrite(
    followers.map((id) => new mongoose.Types.ObjectId(id)).map((uid) => ({
      updateOne: {
        filter: { userId: uid, kind, tripId: trip._id },
        update: { $setOnInsert: { userId: uid, kind, tripId: trip._id, fromUserId: trip.userId, text, readAt: null, createdAt: new Date() } },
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
  const trip = await TripModel.findById(tripId).select('userId');
  if (!trip) return;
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
