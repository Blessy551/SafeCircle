import bcrypt from 'bcrypt';
import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { env } from '../../config/env.js';
import { AppError } from '../../lib/errors.js';
import { isDemoEmail } from '../../lib/demo.js';
import { randomToken, sha256 } from '../../lib/ids.js';
import { encryptToken } from '../../lib/tokenCrypto.js';
import { emitToOwner, emitToTrip, emitToWatchers } from '../../realtime/socket.js';
import { scheduleTimer } from '../../timers/timerService.js';
import { TimerModel } from '../../timers/timers.model.js';
import { AlertModel } from '../../alerts/alerts.model.js';
import { UserModel } from '../auth/auth.model.js';
import { CheckinModel } from '../checkins/checkins.model.js';
import { RiskEventModel } from '../checkins/riskEvents.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { type CircleRecipient, circleRecipients } from '../circles/circles.service.js';
import { followersOf } from '../family/family.service.js';
import { LocationModel } from '../locations/locations.model.js';
import { isUnusualHourForRoute, UNUSUAL_HOUR_CHECKIN_MS } from '../routes/routes.service.js';
import { ResponderAckModel } from '../share/responderAck.model.js';
import { ShareLinkModel } from '../share/share.model.js';
import { SosEventModel } from '../sos/sosEvents.model.js';
import {
  isShownOpen,
  type ITrip,
  OPEN_STATUSES,
  shownStatus,
  type TravelMode,
  type TripDuress,
  TripModel,
  type TripStatus,
} from './trips.model.js';

const HOURS_12_MS = 12 * 60 * 60 * 1000;
const HOURS_24_MS = 24 * 60 * 60 * 1000;

/** True when a status change lost a race (another path already moved the trip). */
export function isTransitionConflict(err: unknown): boolean {
  return err instanceof AppError && err.code === 'INVALID_TRIP_TRANSITION';
}

export function getStatusLabel(status: TripStatus): string {
  const labels: Record<TripStatus, string> = {
    active: 'On trip',
    checkin_due: 'Check-in due',
    alert: 'Alert sent',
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

export interface CreatedShareLinkInfo {
  contactId: string;
  contactName: string;
  role: string;
  token: string;
  url: string;
}

export async function startTrip(
  userId: string,
  input: {
    circleId?: string | null;
    buddyContactId?: string | null;
    origin?: { lat: number; lng: number };
    destination: { lat: number; lng: number; label: string };
    expectedArrival: string;
    note?: string;
    travelMode?: TravelMode;
    pin?: string;
  },
  opts: { emergencySosId?: string; duress?: TripDuress } = {},
): Promise<{ trip: ITrip; shareLinks: CreatedShareLinkInfo[] }> {
  // SOS must always work, so only a normal trip needs a safe PIN.
  // Demo accounts are exempt only while demo mode is on, which it never is in production.
  if (!opts.emergencySosId) {
    const owner = await UserModel.findById(userId).select('email safePinHash');
    if (owner && !owner.safePinHash && !(env.DEMO_ENABLED && isDemoEmail(owner.email))) {
      throw new AppError(409, 'PIN_REQUIRED', 'Set a safe PIN before starting a trip.');
    }
  }
  let circleId: mongoose.Types.ObjectId | null = null;
  // Everyone who gets a personal link: the circle's other members, and its email-only people
  // when the traveller owns it.
  let contacts: CircleRecipient[] = [];
  if (input.circleId) {
    assertObjectId(input.circleId, 'circle');
    const circle = await CircleModel.findOne({ _id: input.circleId, 'members.userId': userId });
    if (!circle) {
      throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
    }
    circleId = circle._id as mongoose.Types.ObjectId;
    contacts = await circleRecipients(circle, userId);
  }

  // Everyone in the traveller's circles follows every trip, so they count too.
  if (contacts.length === 0 && (await followersOf(userId)).length === 0) {
    throw new AppError(
      400,
      'NO_CONTACTS',
      'Add someone to your circle before starting a trip.',
    );
  }

  if (input.buddyContactId) {
    assertObjectId(input.buddyContactId, 'buddy contact');
    const isMember = contacts.some((c) => c.id === input.buddyContactId);
    if (!isMember) {
      throw new AppError(400, 'INVALID_BUDDY', 'Buddy must belong to the selected circle.');
    }
  }

  const expectedArrival = new Date(input.expectedArrival);
  const now = new Date();
  let checkinWindowMs: number | null = null;
  if (input.origin) {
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

  const trip = await TripModel.create({
    userId,
    circleId,
    buddyContactId: input.buddyContactId || null,
    origin: input.origin ?? null,
    destination: input.destination,
    expectedArrival,
    note: input.note || null,
    travelMode: input.travelMode ?? null,
    status: 'active',
    startedAt: now,
    checkinWindowMs,
    ...(opts.emergencySosId ? { emergencySosId: opts.emergencySosId } : {}),
    ...(opts.duress ? { duress: opts.duress } : {}),
  });

  const pinHash = input.pin ? await bcrypt.hash(input.pin, 10) : null;
  const expiresAt = new Date(expectedArrival.getTime() + HOURS_12_MS);

  const shareLinks: CreatedShareLinkInfo[] = [];
  const linkDocs = contacts.map((contact) => {
    const token = randomToken(24);
    const url = `${env.WEB_BASE_URL}/t/${token}`;
    shareLinks.push({
      contactId: contact.id,
      contactName: contact.name,
      role: contact.role,
      token,
      url,
    });
    return {
      tripId: trip._id,
      contactId: new mongoose.Types.ObjectId(contact.id),
      recipientName: contact.name,
      tokenHash: sha256(token),
      tokenEnc: encryptToken(token),
      pinHash,
      expiresAt,
    };
  });

  await ShareLinkModel.insertMany(linkDocs);
  await Promise.all([
    scheduleTimer('eta_due', String(trip._id), expectedArrival),
    scheduleTimer('trip_expire', String(trip._id), expiresAt),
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

  return { trip: updated, previousStatus };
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

export async function arriveTrip(userId: string, tripId: string): Promise<ITrip> {
  const endedAt = new Date();
  const { trip, previousStatus } = await transitionTripStatus({
    tripId,
    userId,
    from: ['active', 'checkin_due', 'alert', 'sos'],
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

export async function expireTrip(tripId: string): Promise<ITrip> {
  const endedAt = new Date();
  const { trip } = await transitionTripStatus({
    tripId,
    from: ['active'],
    to: 'expired',
    set: { endedAt, endedReason: 'expired' },
  });

  await finalizeTripRetention(tripId, endedAt);

  eventBus.emit('trip.ended', {
    tripId: String(trip._id),
    reason: 'expired',
  });

  return trip;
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
