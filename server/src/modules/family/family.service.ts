import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { emitToTrip } from '../../realtime/socket.js';
import { UserModel } from '../auth/auth.model.js';
import { CheckinModel } from '../checkins/checkins.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { coMemberIds, memberIds } from '../circles/circles.service.js';
import { circleIdsOf, sosPeopleFor, tripRecipients, tripViewerIds } from '../trips/followers.service.js';
import { type KnownLocation, lastKnownLocation, recentRoute } from '../locations/positions.service.js';
import { SosEventModel } from '../sos/sosEvents.model.js';
import { type ITrip, OPEN_STATUSES, TripModel } from '../trips/trips.model.js';
import { getStatusLabel, isStallCheckin } from '../trips/trips.service.js';
import { ResponderAckModel, type ResponseKind } from '../share/responderAck.model.js';
import { NotificationModel, type NotificationKind, noticeStillTrue, type TripNotificationKind } from './family.model.js';
import { pushNotices } from './noticePush.service.js';

const CONTACT_GAP_MS = 120_000;
const RECENT_MS = 12 * 60 * 60 * 1000;

const VIA = ['circle'] as const;

/** Everyone the viewer shares a circle with, and anyone whose open SOS they still follow. */
async function followedPeople(viewerId: string): Promise<string[]> {
  return [...new Set([...(await coMemberIds(viewerId)), ...(await sosPeopleFor(viewerId))])];
}

/** Nobody else is in the viewer's directory at all. */
async function assertInDirectory(viewerId: string, personId: string): Promise<void> {
  if (!(await followedPeople(viewerId)).includes(personId)) {
    throw new AppError(404, 'PERSON_NOT_FOUND', 'This person does not share their trips with you.');
  }
}

/**
 * A viewer sees a trip only when they are in one of its circles (after an SOS, that is every
 * circle of the traveller). Each query below filters on this, so the database enforces it.
 */
const sharedWith = (circleIds: (mongoose.Types.ObjectId | string)[]) => ({ circleIds: { $in: circleIds } });

/** A trip under duress comes first: the traveller may have been made to start a new one. */
async function openTripFor(personId: string, viewerCircles: (mongoose.Types.ObjectId | string)[]) {
  const open = { userId: personId, status: { $in: OPEN_STATUSES }, ...sharedWith(viewerCircles) };
  return (
    (await TripModel.findOne({ ...open, duress: { $ne: null } }).sort({ startedAt: -1 })) ??
    (await TripModel.findOne(open).sort({ startedAt: -1 }))
  );
}

/**
 * The person's current trip as far as the viewer may see it. A trip shared only with circles the
 * viewer is not in does not exist for them: they get null, never its destination or location.
 */
async function currentTripFor(personId: string, viewerCircles: (mongoose.Types.ObjectId | string)[]) {
  const open = await openTripFor(personId, viewerCircles);
  if (open) return open;
  return TripModel.findOne({
    userId: personId,
    endedAt: { $gte: new Date(Date.now() - RECENT_MS) },
    ...sharedWith(viewerCircles),
  }).sort({ endedAt: -1 });
}

function tripSummary(trip: ITrip, last: KnownLocation | null) {
  return {
    id: String(trip._id),
    status: trip.status,
    statusLabel: getStatusLabel(trip.status),
    open: OPEN_STATUSES.includes(trip.status),
    connectionLost: Boolean(trip.lastContactAt && !trip.duress &&
      (trip.status === 'active' || trip.status === 'checkin_due') &&
      Date.now() - trip.lastContactAt.getTime() >= CONTACT_GAP_MS),
    locationOff: Boolean(trip.locationOffAt) && OPEN_STATUSES.includes(trip.status),
    silent: Boolean(trip.duress),
    emergency: Boolean(trip.emergencySosId),
    // Installed apps from before trips could have no destination read this without a check, so
    // they get a stand-in. Newer apps go by `hasDestination`.
    destination: trip.destination ?? {
      lat: last?.lat ?? trip.origin?.lat ?? 0,
      lng: last?.lng ?? trip.origin?.lng ?? 0,
      label: 'No destination set',
    },
    hasDestination: Boolean(trip.destination),
    expectedArrival: trip.expectedArrival ?? null,
    startedAt: trip.startedAt,
    endedAt: trip.endedAt ?? null,
    lastLocation: last ? { lat: last.lat, lng: last.lng, ts: last.ts } : null,
  };
}

/** Status card data for everyone the user shares a circle with. */
export async function familyStatus(userId: string) {
  const [people, viewerCircles] = await Promise.all([followedPeople(userId), circleIdsOf(userId)]);
  const users = await UserModel.find({ _id: { $in: people } }).select('name');
  const result = await Promise.all(
    users.map(async (u) => {
      const trip = await currentTripFor(String(u._id), viewerCircles);
      const last = trip ? await lastKnownLocation(trip) : null;
      return {
        userId: String(u._id),
        name: u.name,
        via: [...VIA],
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
  await assertInDirectory(viewerId, personId);
  const user = await UserModel.findById(personId).select('name phone');
  const trip = await currentTripFor(personId, await circleIdsOf(viewerId));
  if (!user || !trip) return { name: user?.name ?? 'Member', phone: user?.phone ?? null, trip: null, path: [], responses: [] };
  const [points, last, acks] = await Promise.all([
    recentRoute(trip),
    lastKnownLocation(trip),
    ResponderAckModel.find({ tripId: trip._id }).sort({ at: -1 }),
  ]);
  return {
    name: user.name,
    phone: user.phone,
    trip: tripSummary(trip, last),
    path: points.map((p) => ({ lat: p.lat, lng: p.lng, ts: p.ts, accuracy: p.accuracy })),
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

const NOTICE_TEXT: Record<TripNotificationKind, (name: string, dest?: string) => string> = {
  trip_started: (n, d) => `${n} started a trip${d ? ` to ${d}` : ' without a set destination'}.`,
  sos: (n) => `${n} pressed SOS. Call them now.`,
  buddy_nudge: (n) => `${n} missed a check-in. You are their buddy, so please check on them.`,
  missed_checkin: (n, d) => `${n} did not answer a check-in ${d ? `on the way to ${d}` : 'during their trip'}.`,
  arrived: (n, d) => (d ? `${n} arrived safely at ${d}.` : `${n} ended their trip safely.`),
  sos_stopped: (n, d) => `${n} stopped the SOS and is safe. ${d ? `The trip to ${d}` : 'Their trip'} goes on.`,
};

const REPEATABLE = new Set<TripNotificationKind>(['sos', 'sos_stopped', 'buddy_nudge', 'missed_checkin']);

/** Keeps one in-app notice per follower, trip and kind. A repeatable kind becomes unread news again. */
export async function notifyFollowers(
  tripId: string,
  kind: TripNotificationKind,
  onlyUserId?: string,
  circleIds?: string[],
): Promise<void> {
  const trip = await TripModel.findById(tripId);
  if (!trip) return;
  const owner = await UserModel.findById(trip.userId).select('name');
  const audience = circleIds
    ? { userId: trip.userId, circleIds: circleIds.map((id) => new mongoose.Types.ObjectId(id)) }
    : trip;
  const followers = (await tripViewerIds(audience)).filter((id) => !onlyUserId || id === onlyUserId);
  if (followers.length === 0) return;
  const name = owner?.name ?? 'Someone in your family';
  const silent = kind === 'sos' && Boolean(trip.duress);
  const text =
    silent
      ? `Silent SOS: ${name} may be in danger. Do not call or text them.`
      : kind === 'arrived' && trip.emergencySosId
        ? `${name} ended the SOS and is marked safe.`
        : NOTICE_TEXT[kind](name, trip.destination?.label);
  const news = { text, readAt: null, createdAt: new Date() };
  const followerIds = followers.map((id) => new mongoose.Types.ObjectId(id));
  const saved = await NotificationModel.bulkWrite(
    followerIds.map((uid) => ({
      updateOne: {
        filter: { userId: uid, kind, tripId: trip._id },
        // These can happen again on the same trip, and each time is news. This also lets a
        // silent SOS replace an earlier "call them now" notice.
        update: REPEATABLE.has(kind)
          ? { $set: news, $setOnInsert: { fromUserId: trip.userId } }
          : { $setOnInsert: { fromUserId: trip.userId, ...news } },
        upsert: true,
      },
    })),
  );
  pushNotices(
    REPEATABLE.has(kind)
      ? (await NotificationModel.find({ userId: { $in: followerIds }, kind, tripId: trip._id }).select('_id')).map((n) => n._id as mongoose.Types.ObjectId)
      : insertedIds(saved),
  );
}

/** The notices an upsert added. One that was already there is not news. */
function insertedIds(result: { upsertedIds: Record<number, unknown> }): mongoose.Types.ObjectId[] {
  return Object.values(result.upsertedIds) as mongoose.Types.ObjectId[];
}

/** Tells the traveller that their circle now knows they did not answer. */
export async function notifyMissedOwnCheckin(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId).select('userId duress');
  if (!trip || trip.duress) return;
  const saved = await NotificationModel.findOneAndUpdate(
    { userId: trip.userId, kind: 'missed_checkin', tripId: trip._id },
    {
      $set: {
        text: 'You missed a check-in, so your circle was told. No SOS was sent.',
        readAt: null,
        createdAt: new Date(),
      },
      $setOnInsert: { fromUserId: trip.userId },
    },
    { upsert: true, new: true },
  );
  pushNotices([saved._id as mongoose.Types.ObjectId]);
}

/** Asks the traveller "Did you reach safely?", or "Are you safe?" after a stall, with sound, also when the app is closed. */
export async function notifyCheckinDue(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId).select('userId duress destination activeCheckinId');
  if (!trip || trip.duress) return;
  const question = trip.destination && !(await isStallCheckin(trip)) ? 'Did you reach safely?' : 'Are you safe?';
  const saved = await NotificationModel.findOneAndUpdate(
    { userId: trip.userId, kind: 'checkin_due', tripId: trip._id },
    {
      $set: { text: `${question} Open Cove to answer.`, readAt: null, createdAt: new Date() },
      $setOnInsert: { fromUserId: trip.userId },
    },
    { upsert: true, new: true },
  );
  pushNotices([saved._id as mongoose.Types.ObjectId]);
}

/** Reminds the traveller that their SOS is still open. Never under duress: it would show the SOS. */
export async function notifySosStillOpen(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId).select('userId duress');
  if (!trip || trip.duress) return;
  const saved = await NotificationModel.updateOne(
    { userId: trip.userId, kind: 'sos_still_open', tripId: trip._id },
    {
      $setOnInsert: {
        fromUserId: trip.userId,
        text: 'Your SOS is still open. If you are safe, end it from the trip screen with your PIN.',
        readAt: null,
        createdAt: new Date(),
      },
    },
    { upsert: true },
  );
  if (saved.upsertedId) pushNotices([saved.upsertedId]);
}

/** Tells the removed person, and the people still in the circle, that someone was removed. */
export async function notifyMemberRemoved(circleId: string, userId: string): Promise<void> {
  const [circle, user] = await Promise.all([CircleModel.findById(circleId), UserModel.findById(userId).select('name')]);
  if (!circle || !user) return;
  const createdAt = new Date();
  const notice = (to: string, text: string) => ({
    userId: new mongoose.Types.ObjectId(to),
    kind: 'circle_member_removed' as const,
    fromUserId: circle.ownerId,
    tripId: null,
    text,
    readAt: null,
    createdAt,
  });
  const saved = await NotificationModel.insertMany([
    notice(userId, `You were removed from "${circle.name}".`),
    ...memberIds(circle).map((id) => notice(id, `${user.name} was removed from "${circle.name}".`)),
  ]);
  pushNotices(saved.map((n) => n._id as mongoose.Types.ObjectId));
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
  const saved = await NotificationModel.updateOne(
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
  if (saved.upsertedId) pushNotices([saved.upsertedId]);
}

// Derived on read so recovery, revocation and escalation immediately remove the notice.
// A stable id per gap prevents repeated banners. A missing update cannot prove why it stopped.
async function connectionNotices(userId: string) {
  const circles = await circleIdsOf(userId);
  if (!circles.length) return [];
  const gaps = await TripModel.find({
    ...sharedWith(circles), userId: { $ne: userId }, duress: null,
    status: { $in: ['active', 'checkin_due'] },
    $or: [{ lastContactAt: { $lte: new Date(Date.now() - CONTACT_GAP_MS) } }, { locationOffAt: { $ne: null } }],
  }).select('userId lastContactAt locationOffAt');
  if (!gaps.length) return [];
  const users = await UserModel.find({ _id: { $in: [userId, ...gaps.map(t => t.userId)] } })
    .select('name +connectionReadAt');
  const names = new Map(users.map(u => [String(u._id), u]));
  const readUntil = names.get(userId)?.connectionReadAt?.getTime() ?? 0;
  return gaps.map(trip => {
    const owner = String(trip.userId);
    const name = names.get(owner)?.name ?? 'your circle member';
    const lost = trip.lastContactAt ? trip.lastContactAt.getTime() + CONTACT_GAP_MS : Infinity;
    // Losing contact altogether is the bigger news.
    const at = lost <= Date.now() ? lost : trip.locationOffAt!.getTime();
    return {
      id: `connection-${trip._id}-${at}`, kind: 'connection_lost' as const,
      text: lost <= Date.now()
        ? `No updates from ${name} for at least 2 minutes. Their connection may be offline.`
        : `Location is off on ${name}'s phone. Their position on the map is not updating.`,
      fromUserId: owner, tripId: String(trip._id), createdAt: new Date(at), read: at <= readUntil,
    };
  });
}

export async function listNotifications(userId: string) {
  const recent = await NotificationModel.find({ userId }).sort({ createdAt: -1 }).limit(30);
  // Reconcile at read time too: a delayed handler may finish after the all-clear.
  const ids = recent.flatMap(n => n.tripId ? [n.tripId] : []);
  const trips = ids.length ? await TripModel.find({ _id: { $in: ids } }).select('status duress') : [];
  const byId = new Map(trips.map(t => [String(t._id), t]));
  const items = recent.filter(n => noticeStillTrue(n.kind, byId.get(String(n.tripId))));
  const notices = await connectionNotices(userId);
  const notifications = [...notices, ...items.map((n) => ({
      // Changes when the same notice becomes news again, so the app shows its banner again.
      id: `${n._id}-${n.createdAt.getTime()}`,
      kind: n.kind,
      text: n.text,
      fromUserId: String(n.fromUserId),
      tripId: n.tripId ? String(n.tripId) : null,
      createdAt: n.createdAt,
      read: Boolean(n.readAt),
    }))].sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
  return { unread: notifications.filter(n => !n.read).length, notifications };
}

export async function markAllRead(userId: string): Promise<void> {
  const now = new Date();
  await Promise.all([
    UserModel.updateOne({ _id: userId }, { $max: { connectionReadAt: now } }, { timestamps: false }),
    NotificationModel.updateMany({ userId, readAt: null, createdAt: { $lte: now } }, { $set: { readAt: now } }),
  ]);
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
  await assertInDirectory(viewerId, personId);
  const trip = await openTripFor(personId, await circleIdsOf(viewerId));
  if (!trip) throw new AppError(409, 'NO_OPEN_TRIP', 'This person has no trip in progress, so there is nothing to respond to.');
  const viewer = await UserModel.findById(viewerId).select('name');
  if (!viewer) throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');

  const ack = await ResponderAckModel.findOneAndUpdate(
    { tripId: trip._id, contactId: viewer._id },
    { $set: { contactName: viewer.name, kind, at: new Date() } },
    { upsert: true, new: true },
  );
  emitToTrip(trip, 'ack', { contactId: viewerId, contactName: ack.contactName, kind: ack.kind, at: ack.at.toISOString() });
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
  const recipients = (await tripViewerIds(trip)).filter((id) => id !== responderId);
  if (recipients.length === 0) return;
  const text = FAN_OUT_TEXT[kind](responderName, owner?.name ?? 'them');
  const { kind: noticeKind } = RESPONSE_NOTICE[kind];
  const responder = new mongoose.Types.ObjectId(responderId);
  const saved = await NotificationModel.bulkWrite(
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
  pushNotices(insertedIds(saved));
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
  const [ids, viewerCircles] = await Promise.all([followedPeople(userId), circleIdsOf(userId)]);
  if (ids.length === 0) return { trips: [] };

  const since = new Date(Date.now() - ACTIVITY_WINDOW_MS);
  const [users, trips] = await Promise.all([
    UserModel.find({ _id: { $in: ids } }).select('name'),
    TripModel.find({
      userId: { $in: ids },
      ...sharedWith(viewerCircles),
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
          : { type: 'trip_started', at: trip.startedAt, text: NOTICE_TEXT.trip_started(who, trip.destination?.label) },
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
          arrived: trip.emergencySosId
            ? `${who} ended the SOS and is marked safe.`
            : NOTICE_TEXT.arrived(who, trip.destination?.label),
          cancelled: `${who} cancelled the trip.`,
          expired: `The trip ended without ${who} confirming arrival.`,
        }[trip.status];
        events.push({ type: trip.status, at: trip.endedAt, text: ended });
      }
      events.sort((a, b) => b.at.getTime() - a.at.getTime());
      const last = await lastKnownLocation(trip);
      return {
        person: { userId: String(trip.userId), name: who, via: [...VIA] },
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
  const saved = await NotificationModel.create({
    userId: new mongoose.Types.ObjectId(inviteeId),
    kind: 'circle_invite',
    fromUserId: inviter._id,
    tripId: null,
    text: `${inviter.name} invited you to "${circle.name}". Accept to see the trips shared with it.`,
    readAt: null,
    createdAt: new Date(),
  });
  pushNotices([saved._id as mongoose.Types.ObjectId]);
}

/** Tells the owner and the other members that someone joined or left. */
export async function notifyCircleChange(circleId: string, userId: string, change: 'joined' | 'left'): Promise<void> {
  const [circle, user] = await Promise.all([CircleModel.findById(circleId), UserModel.findById(userId).select('name')]);
  if (!circle || !user) return;
  const recipients = memberIds(circle).filter((id) => id !== userId);
  if (recipients.length === 0) return;
  const text = change === 'joined' ? `${user.name} joined "${circle.name}".` : `${user.name} left "${circle.name}".`;
  const createdAt = new Date();
  const saved = await NotificationModel.insertMany(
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
  pushNotices(saved.map((n) => n._id as mongoose.Types.ObjectId));
}

/**
 * Tells travellers that a circle no longer follows their open trip. After their own change they
 * only hear it when nobody follows the trip any more.
 */
export async function notifyTripUnfollowed(trips: ITrip[], circleName: string, changedBy?: string): Promise<void> {
  const notices = await Promise.all(
    trips
      .filter((trip) => !trip.duress)
      .map(async (trip) => {
        const alone = (await tripRecipients(trip)).length === 0;
        if (!alone && (!changedBy || String(trip.userId) === changedBy)) return [];
        return [{
          userId: trip.userId,
          kind: 'circle_unfollowed' as const,
          fromUserId: trip.userId,
          tripId: null,
          text: `"${circleName}" no longer follows your trip.${alone ? ' Nobody follows it now.' : ''}`,
          readAt: null,
          createdAt: new Date(),
        }];
      }),
  );
  if (notices.flat().length === 0) return;
  const saved = await NotificationModel.insertMany(notices.flat());
  pushNotices(saved.map((n) => n._id as mongoose.Types.ObjectId));
}
