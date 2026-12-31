import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { env } from '../../config/env.js';
import { AppError } from '../../lib/errors.js';
import { isDemoEmail } from '../../lib/demo.js';
import { emitToOwner, emitToTrip, emitToWatchers } from '../../realtime/socket.js';
import { cancelTimersForTrip, scheduleTimer } from '../../timers/timerService.js';
import { TimerModel } from '../../timers/timers.model.js';
import { AlertModel } from '../../alerts/alerts.model.js';
import { UserModel } from '../auth/auth.model.js';
import { CheckinModel } from '../checkins/checkins.model.js';
import { RiskEventModel } from '../checkins/riskEvents.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { LocationModel } from '../locations/locations.model.js';
import { isUnusualHourForRoute, UNUSUAL_HOUR_CHECKIN_MS } from '../routes/routes.service.js';
import { ResponderAckModel } from '../share/responderAck.model.js';
import { LINK_TTL_MS, ShareLinkModel } from '../share/share.model.js';
import { SosEventModel } from '../sos/sosEvents.model.js';
import { type CreatedShareLinkInfo, ensureShareLinks, tripRecipients } from './followers.service.js';
import {
  isShownOpen,
  type ITrip,
  OPEN_STATUSES,
  SHOWN_OPEN,
  shownStatus,
  type TravelMode,
  type TripDuress,
  TripModel,
  type TripStatus,
} from './trips.model.js';

const HOURS_12_MS = 12 * 60 * 60 * 1000;
const HOURS_24_MS = 24 * 60 * 60 * 1000;
/** An open trip with no location, check-in or status change for this long is stale. */
export const STALE_AFTER_MS = HOURS_24_MS;

export type { CreatedShareLinkInfo };

/** True when a status change lost a race (another path already moved the trip). */
export function isTransitionConflict(err: unknown): boolean {
  return err instanceof AppError && err.code === 'INVALID_TRIP_TRANSITION';
}

export function getStatusLabel(status: TripStatus): string {
  const labels: Record<TripStatus, string> = {
    active: 'On trip',
    checkin_due: 'Check-in due',
    alert: 'Check-in missed',
    sos: 'SOS active',
    arrived: 'Arrived safe',
    cancelled: 'Cancelled',
    expired: 'Expired',
  };
  return labels[status];
}

function assertObjectId(id: string, label: string): void {
  if (!mongoose.Types.ObjectId.isValid(id)) {
    throw new AppError(400, 'INVALID_ID', `Invalid ${label} id.`);
  }
}

/** Staying in one place this long during a trip asks "Are you safe?". */
export const STALL_AFTER_MS = 20 * 60 * 1000;

/** Sets the one pending stall check of a trip. */
export async function scheduleStallCheck(tripId: string, dueAt: Date): Promise<void> {
  await cancelTimersForTrip(tripId, ['stall_check']);
  await scheduleTimer('stall_check', tripId, dueAt);
}

/**
 * Runs whenever a trip becomes active. Arms the check-in at the arrival time, or at once if that
 * has passed. A trip without one is asked once a day instead, so a forgotten trip never shares a
 * location without end. Every trip is also watched for a stall.
 */
export async function scheduleSafetyChecks(
  trip: Pick<ITrip, '_id' | 'expectedArrival'>,
): Promise<void> {
  await scheduleStallCheck(String(trip._id), new Date(Date.now() + STALL_AFTER_MS));
  const eta = trip.expectedArrival?.getTime() ?? null;
  const dueAt = eta === null ? Date.now() + HOURS_24_MS : Math.max(eta, Date.now());
  await scheduleTimer('eta_due', String(trip._id), new Date(dueAt), { eta });
}

export async function startTrip(
  userId: string,
  input: {
    circleIds?: string[];
    /** Sent by apps from before trips could be shared with several circles. */
    circleId?: string | null;
    buddyContactId?: string | null;
    buddyUserId?: string | null;
    origin?: { lat: number; lng: number };
    destination?: { lat: number; lng: number; label: string } | null;
    expectedArrival?: string | null;
    note?: string;
    travelMode?: TravelMode;
    pin?: string;
  },
  opts: { emergencySosId?: string; duress?: TripDuress } = {},
): Promise<{ trip: ITrip; shareLinks: CreatedShareLinkInfo[] }> {
  // An old app would lose its buddy here, so it is told to reload instead of starting a half trip.
  if (input.circleIds === undefined && (input.circleId !== undefined || input.buddyContactId !== undefined)) {
    throw new AppError(409, 'UPDATE_REQUIRED', 'Refresh the page to start a trip.');
  }
  // SOS must always work, so only a normal trip needs a safe PIN.
  // Demo accounts are exempt only while demo mode is on, which it never is in production.
  if (!opts.emergencySosId) {
    const owner = await UserModel.findById(userId).select('email safePinHash');
    if (owner && !owner.safePinHash && !(env.DEMO_ENABLED && isDemoEmail(owner.email))) {
      throw new AppError(409, 'PIN_REQUIRED', 'Set a safe PIN before starting a trip.');
    }
  }

  const requested = [...new Set(input.circleIds ?? [])];
  for (const id of requested) assertObjectId(id, 'circle');
  // Every circle must have the traveller in it.
  const circles = requested.length
    ? await CircleModel.find({ _id: { $in: requested }, 'members.userId': userId })
    : [];
  if (circles.length !== requested.length) {
    throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  }
  const circleIds = circles.map((c) => c._id as mongoose.Types.ObjectId);
  const recipients = await tripRecipients({ userId: new mongoose.Types.ObjectId(userId), circleIds });
  if (recipients.length === 0) {
    throw opts.emergencySosId
      ? new AppError(
          400,
          'NO_CONTACTS',
          'Nobody is in your circle or family yet, so SOS cannot reach anyone. Add a contact, or call 112 now.',
        )
      : new AppError(400, 'NO_FOLLOWERS', 'Pick a circle with at least one other person in it.');
  }

  if (input.buddyUserId) {
    assertObjectId(input.buddyUserId, 'buddy');
    if (!recipients.some((r) => r.kind === 'user' && r.id === input.buddyUserId)) {
      throw new AppError(400, 'INVALID_BUDDY', 'Your buddy must be in one of the circles you picked.');
    }
  }

  const expectedArrival = input.expectedArrival ? new Date(input.expectedArrival) : null;
  const now = new Date();
  let checkinWindowMs: number | null = null;
  if (input.origin && input.destination) {
    const unusual = await isUnusualHourForRoute(
      userId,
      input.origin,
      input.destination,
      now,
    );
    if (unusual) {
      checkinWindowMs = UNUSUAL_HOUR_CHECKIN_MS;
    }
  }

  const conflict = () => new AppError(409, 'TRIP_ALREADY_OPEN', 'End your current trip or SOS before starting another trip.');
  // Include trips created before the unique index was introduced.
  if (!opts.emergencySosId && await TripModel.exists({ userId, ...SHOWN_OPEN })) throw conflict();
  const trip = await TripModel.create({
    enforceSingleTrip: true,
    userId,
    circleIds,
    buddyUserId: input.buddyUserId || null,
    origin: input.origin ?? null,
    destination: input.destination ?? null,
    expectedArrival,
    note: input.note || null,
    travelMode: input.travelMode ?? null,
    status: 'active',
    startedAt: now,
    lastContactAt: now,
    lastActivityAt: now,
    checkinWindowMs,
    ...(opts.emergencySosId ? { emergencySosId: opts.emergencySosId } : {}),
    ...(opts.duress ? { duress: opts.duress } : {}),
  }).catch((err: unknown) => {
    if (!opts.emergencySosId && err instanceof mongoose.mongo.MongoServerError &&
        err.code === 11000 && err.keyPattern?.enforceSingleTrip) throw conflict();
    throw err;
  });

  const shareLinks = await ensureShareLinks(trip, { pin: input.pin });
  await Promise.all([
    scheduleSafetyChecks(trip),
    // Without an arrival time the daily check-in decides, so a long trip is not cut off.
    ...(expectedArrival
      ? [scheduleTimer('trip_expire', String(trip._id), new Date(expectedArrival.getTime() + HOURS_12_MS))]
      : []),
    scheduleTimer('trip_stale', String(trip._id), new Date(now.getTime() + STALE_AFTER_MS)),
  ]);

  // An emergency trip goes straight to SOS; a "started a trip" message would only confuse.
  if (!opts.emergencySosId) eventBus.emit('trip.started', { tripId: String(trip._id), userId });

  return { trip, shareLinks };
}

/** The user's trips, each marked `isDemo` when the owner is a built-in demo account. */
export async function listTrips(userId: string): Promise<Array<ReturnType<ITrip['toJSON']> & { isDemo: boolean }>> {
  const [trips, owner] = await Promise.all([
    TripModel.find({ userId, 'duress.shownStatus': { $ne: 'hidden' } }).sort({ startedAt: -1 }).limit(50),
    UserModel.findById(userId).select('email'),
  ]);
  const isDemo = owner ? isDemoEmail(owner.email) : false;
  return trips.map((t) => ({ ...t.toJSON(), isDemo }));
}

/** True when the check-in now open was asked because of a stall. */
export async function isStallCheckin(trip: Pick<ITrip, '_id' | 'activeCheckinId'>): Promise<boolean> {
  if (!trip.activeCheckinId) return false;
  return Boolean(await CheckinModel.exists({ tripId: trip._id, checkinId: trip.activeCheckinId, reason: 'long_stop' }));
}

export async function recordContact(userId: string, tripId: string, locationOff?: boolean) {
  assertObjectId(tripId, 'trip');
  // Heartbeats never extend the ETA, reset stale-trip timers or reveal duress.
  const trip = await TripModel.findOneAndUpdate(
    { _id: tripId, userId, status: { $in: OPEN_STATUSES }, 'duress.shownStatus': { $ne: 'hidden' } },
    { $max: { lastContactAt: new Date() } },
    { returnDocument: 'after', timestamps: false },
  ).select('status duress locationOffAt activeCheckinId');
  const status = shownStatus(trip ?? await getTrip(userId, tripId));
  // Keeps the time it started. App versions that do not say change nothing.
  if (trip && locationOff && !trip.locationOffAt) {
    await TripModel.updateOne(
      { _id: trip._id, locationOffAt: null }, { $set: { locationOffAt: new Date() } }, { timestamps: false },
    );
  } else if (trip?.locationOffAt && locationOff === false) {
    await TripModel.updateOne({ _id: trip._id }, { $unset: { locationOffAt: 1 } }, { timestamps: false });
  }
  if (status !== 'checkin_due') return { status };
  // The step under way now, so the countdown on the phone matches the server. None under duress.
  const step = await TimerModel.findOne({
    tripId, type: { $in: ['checkin_reprompt', 'checkin_buddy', 'checkin_alert'] }, status: 'pending',
  }).sort({ dueAt: 1 });
  return {
    status,
    // So the app asks "Are you safe?" instead of "Did you reach safely?".
    checkinStalled: trip ? await isStallCheckin(trip) : false,
    ...(step ? { checkinEndsInMs: Math.max(0, step.dueAt.getTime() - Date.now()) } : {}),
  };
}

export async function getTrip(userId: string, tripId: string): Promise<ITrip> {
  assertObjectId(tripId, 'trip');
  const trip = await TripModel.findOne({ _id: tripId, userId, 'duress.shownStatus': { $ne: 'hidden' } });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }
  return trip;
}

/** Pushes the trip's status: the real one to followers, the shown one to the traveller. */
export function emitStatus(trip: ITrip): void {
  const updatedAt = new Date().toISOString();
  if (!trip.duress) {
    emitToTrip(trip, 'status', { state: trip.status, label: getStatusLabel(trip.status), updatedAt });
    return;
  }
  emitToWatchers(trip, 'status', {
    state: trip.status,
    label: getStatusLabel(trip.status),
    silent: true,
    updatedAt,
  });
  const shown = trip.duress.shownStatus;
  if (shown !== 'hidden') emitToOwner(trip, 'status', { state: shown, label: getStatusLabel(shown), updatedAt });
}

export async function transitionTripStatus(params: {
  tripId: string;
  userId?: string;
  from: TripStatus[];
  /** Also allow a trip under duress, whatever its real status. */
  orDuress?: boolean;
  to: TripStatus;
  extraFilter?: Record<string, unknown>;
  set?: Record<string, unknown>;
  inc?: Record<string, number>;
}): Promise<{ trip: ITrip; previousStatus: TripStatus }> {
  assertObjectId(params.tripId, 'trip');
  const existing = await TripModel.findOne({
    _id: params.tripId,
    ...(params.userId ? { userId: params.userId } : {}),
  });
  if (!existing) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  const previousStatus = existing.status;
  const filter: Record<string, unknown> = {
    _id: params.tripId,
    ...(params.orDuress
      ? { $or: [{ status: { $in: params.from } }, { status: 'sos', duress: { $ne: null } }] }
      : { status: { $in: params.from } }),
    ...(params.userId ? { userId: params.userId } : {}),
    ...(params.extraFilter ?? {}),
  };

  const update: Record<string, unknown> = {
    $set: {
      status: params.to,
      lastActivityAt: new Date(),
      ...(params.set ?? {}),
    },
  };
  if (params.inc) {
    update.$inc = params.inc;
  }

  const updated = await TripModel.findOneAndUpdate(filter, update, { new: true });
  if (!updated) {
    throw new AppError(
      409,
      'INVALID_TRIP_TRANSITION',
      `Cannot move trip from ${shownStatus(existing)} to ${params.to}.`,
    );
  }

  emitStatus(updated);
  if (OPEN_STATUSES.includes(updated.status)) await keepLinksAlive(String(updated._id));

  return { trip: updated, previousStatus };
}

/**
 * While a trip is open its links must not expire: each location batch and status change pushes
 * expiresAt to now + 12 h. Only links within an hour of that are touched, so most calls write nothing.
 */
export async function keepLinksAlive(tripId: string): Promise<ITrip | null> {
  const now = Date.now();
  await ShareLinkModel.updateMany(
    { tripId, revokedAt: null, expiresAt: { $lt: new Date(now + LINK_TTL_MS - 60 * 60 * 1000) } },
    { $set: { expiresAt: new Date(now + LINK_TTL_MS) } },
  );
  // An upload may have passed the open-trip check before the final cleanup ran.
  // Read after both writes so either this pass or normal closure covers them.
  const current = await TripModel.findById(tripId);
  if (current && OPEN_STATUSES.includes(current.status)) return current;
  if (current?.endedAt) {
    await finalizeTripRetention(tripId, current.endedAt);
  } else if (!current) {
    await LocationModel.deleteMany({ tripId });
  }
  return null;
}

async function finalizeTripRetention(tripId: string, endedAt: Date): Promise<void> {
  const deleteAt = new Date(endedAt.getTime() + HOURS_24_MS);
  await Promise.all([
    LocationModel.updateMany({ tripId }, { $set: { deleteAt } }),
    ShareLinkModel.updateMany(
      { tripId, expiresAt: { $gt: endedAt } },
      { $set: { expiresAt: endedAt } },
    ),
  ]);
}

export async function arriveTrip(userId: string, tripId: string, opts: { sosOnly?: boolean } = {}): Promise<ITrip> {
  const endedAt = new Date();
  const { trip, previousStatus } = await transitionTripStatus({
    tripId,
    userId,
    from: ['active', 'checkin_due', 'alert', 'sos'],
    ...(opts.sosOnly ? { extraFilter: { status: 'sos' } } : {}),
    to: 'arrived',
    set: { endedAt, endedReason: 'arrived', duress: null },
  });

  await finalizeTripRetention(tripId, endedAt);

  eventBus.emit('trip.arrived', {
    tripId: String(trip._id),
    userId: String(trip.userId),
    previousStatus,
  });
  eventBus.emit('trip.ended', {
    tripId: String(trip._id),
    reason: 'arrived',
  });

  return trip;
}

export async function cancelTrip(userId: string, tripId: string): Promise<ITrip> {
  const endedAt = new Date();
  const { trip, previousStatus } = await transitionTripStatus({
    tripId,
    userId,
    from: ['active', 'checkin_due'],
    // After a fake SOS cancel the trip looks cancellable but is really in SOS.
    orDuress: true,
    to: 'cancelled',
    set: { endedAt, endedReason: 'cancelled', duress: null },
  });

  await finalizeTripRetention(tripId, endedAt);

  eventBus.emit('trip.ended', {
    tripId: String(trip._id),
    reason: 'cancelled',
  });
  if (previousStatus === 'sos') {
    eventBus.emit('alert.requested', { tripId: String(trip._id), reason: 'all_clear', windowKey: 'all-clear' });
  }

  return trip;
}

export async function expireTrip(tripId: string, opts: { stale?: boolean } = {}): Promise<ITrip> {
  const endedAt = new Date();
  const reason = opts.stale ? 'stale' : 'expired';
  const { trip } = await transitionTripStatus({
    tripId,
    // A trip in SOS is never ended by a timer.
    from: opts.stale ? ['checkin_due', 'alert'] : ['active'],
    to: 'expired',
    ...(opts.stale ? { extraFilter: { lastActivityAt: { $lte: new Date(endedAt.getTime() - STALE_AFTER_MS) } } } : {}),
    set: { endedAt, endedReason: reason },
  });

  await finalizeTripRetention(tripId, endedAt);

  eventBus.emit('trip.ended', {
    tripId: String(trip._id),
    reason,
  });

  return trip;
}

/**
 * Runs when a trip may have gone quiet. A trip in check-in or alert with no location, check-in
 * or status change for 24 h ends as 'stale'. A trip in SOS is never ended by the server: it gets
 * one "SOS still open" reminder instead. Otherwise the check runs again 24 h after the newest activity.
 */
export async function checkStaleTrip(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId);
  if (!trip || !OPEN_STATUSES.includes(trip.status)) return;
  const now = Date.now();
  const quietUntil = (trip.lastActivityAt ?? trip.updatedAt).getTime() + STALE_AFTER_MS;
  if (quietUntil > now) {
    await scheduleTimer('trip_stale', tripId, new Date(quietUntil));
    return;
  }
  if (trip.status === 'active') {
    // An active trip is moved on by its ETA timer; keep watching it.
    await scheduleTimer('trip_stale', tripId, new Date(now + STALE_AFTER_MS));
    return;
  }
  if (trip.status === 'sos') {
    const marked = await TripModel.findOneAndUpdate(
      { _id: trip._id, status: 'sos', sosReminderAt: null },
      { $set: { sosReminderAt: new Date(now) } },
    );
    if (!marked) return;
    eventBus.emit('alert.requested', { tripId, reason: 'sos_reminder', windowKey: 'sos-reminder' });
    eventBus.emit('sos.still_open', { tripId });
    return;
  }
  try {
    await expireTrip(tripId, { stale: true });
  } catch (err) {
    // Something happened on the trip just now, so it is not stale after all.
    if (!isTransitionConflict(err)) throw err;
    await scheduleTimer('trip_stale', tripId, new Date(now + STALE_AFTER_MS));
  }
}

export async function deleteTrip(
  userId: string,
  tripId: string,
  opts: { evenIfOpen?: boolean } = {},
): Promise<void> {
  const existing = await getTrip(userId, tripId);
  // Deleting a running trip would end it without the PIN.
  if (isShownOpen(existing) && !opts.evenIfOpen) {
    throw new AppError(409, 'TRIP_OPEN', 'End this trip before deleting it.');
  }
  // It only looks ended. Keep it, and answer as if it were gone.
  if (existing.duress && !opts.evenIfOpen) return;
  const trip = await TripModel.findOneAndDelete({
    _id: tripId,
    userId,
    ...(opts.evenIfOpen ? {} : { status: { $nin: OPEN_STATUSES } }),
  });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  await Promise.all([
    LocationModel.deleteMany({ tripId: trip._id }),
    ShareLinkModel.deleteMany({ tripId: trip._id }),
    ResponderAckModel.deleteMany({ tripId: trip._id }),
    CheckinModel.deleteMany({ tripId: trip._id }),
    RiskEventModel.deleteMany({ tripId: trip._id }),
    SosEventModel.deleteMany({ tripId: trip._id }),
    AlertModel.deleteMany({ tripId: trip._id }),
    TimerModel.deleteMany({ tripId: trip._id }),
  ]);
}
