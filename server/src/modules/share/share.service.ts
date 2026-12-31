import bcrypt from 'bcrypt';
import mongoose from 'mongoose';
import { env } from '../../config/env.js';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { sha256 } from '../../lib/ids.js';
import { decryptToken } from '../../lib/tokenCrypto.js';
import { disconnectShareLinks, emitToTrip } from '../../realtime/socket.js';
import { UserModel } from '../auth/auth.model.js';
import { requirePin } from '../auth/auth.service.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { lastKnownLocation, recentRoute } from '../locations/positions.service.js';
import { tripRecipients } from '../trips/followers.service.js';
import { isShownOpen, OPEN_STATUSES, TripModel } from '../trips/trips.model.js';
import { getStatusLabel } from '../trips/trips.service.js';
import { ResponderAckModel, type ResponseKind } from './responderAck.model.js';
import { type IShareLink, LINK_TTL_MS, recipientIdOf, ShareLinkModel } from './share.model.js';

const PIN_LOCK_MINUTES = 15;
const MAX_PIN_ATTEMPTS = 5;

/** Links made before circles were merged name a legacy Contact. */
async function legacyContacts(ids: mongoose.Types.ObjectId[]) {
  if (ids.length === 0) return new Map<string, { name: string; role: string }>();
  const contacts = await ContactModel.find({ _id: { $in: ids } });
  return new Map(contacts.map((c) => [String(c._id), { name: c.name, role: c.role }]));
}

/**
 * The owner's live share links for an open trip, with each recipient's URL.
 * Revoked and expired links are left out, and an ended trip returns none, so tokens
 * are never handed out for a trip that is over.
 */
export async function listTripShareLinks(userId: string, tripId: string) {
  if (!mongoose.Types.ObjectId.isValid(tripId)) {
    throw new AppError(400, 'INVALID_ID', 'Invalid trip id.');
  }
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  if (!isShownOpen(trip)) return [];

  let links = await ShareLinkModel.find({
    tripId: trip._id,
    revokedAt: null,
    expiresAt: { $gt: new Date() },
  });
  // Under duress the people an SOS added must not show: they would give the SOS away.
  const shownCircleIds = trip.duress?.shownCircleIds;
  if (shownCircleIds) {
    const shown = new Set(
      (await tripRecipients({ userId: trip.userId, circleIds: shownCircleIds })).map((r) => r.id),
    );
    links = links.filter((l) => shown.has(recipientIdOf(l)));
  }
  const legacy = await legacyContacts(links.filter((l) => !l.recipientName).map((l) => l.contactId).filter((id) => id != null));

  return links.flatMap((l) => {
    // Links made before tokens were stored encrypted cannot be rebuilt; skip them.
    const token = l.tokenEnc ? decryptToken(l.tokenEnc) : null;
    if (!token) return [];
    const contact = legacy.get(String(l.contactId));
    const lastView = l.views.length > 0 ? l.views[l.views.length - 1].at : null;
    return [
      {
        contactId: recipientIdOf(l),
        contactName: l.recipientName ?? contact?.name ?? 'Contact',
        role: contact?.role ?? 'watcher',
        url: `${env.WEB_BASE_URL}/t/${token}`,
        status: 'active' as const,
        lastOpenedAt: lastView,
        viewCount: l.views.length,
      },
    ];
  });
}

export async function revokeShareLink(
  userId: string,
  tripId: string,
  contactId: string,
  pin?: string,
): Promise<void> {
  if (!mongoose.Types.ObjectId.isValid(tripId) || !mongoose.Types.ObjectId.isValid(contactId)) {
    throw new AppError(400, 'INVALID_ID', 'Invalid id.');
  }
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  if (isShownOpen(trip) && (await UserModel.exists({ _id: userId, safePinHash: { $ne: null } }))) {
    // The duress PIN answers like success and cuts nobody off.
    if ((await requirePin(userId, pin)) === 'duress') return;
  }

  const link = await ShareLinkModel.findOneAndUpdate(
    {
      tripId: trip._id,
      revokedAt: null,
      $or: [{ recipientUserId: contactId }, { emailOnlyId: contactId }, { contactId }],
    },
    { $set: { revokedAt: new Date() } },
    { new: true },
  );
  if (!link) {
    throw new AppError(404, 'SHARE_LINK_NOT_FOUND', 'Share link not found.');
  }
  disconnectShareLinks([String(link._id)]);
}

async function lockLink(linkId: string, now: Date): Promise<AppError> {
  await ShareLinkModel.updateOne(
    { _id: linkId, $or: [{ lockedUntil: null }, { lockedUntil: { $lte: now } }] },
    { $set: { lockedUntil: new Date(now.getTime() + PIN_LOCK_MINUTES * 60 * 1000) } },
  );
  return new AppError(429, 'PIN_LOCKED', 'Too many wrong PIN attempts. Please wait 15 minutes before trying again.');
}

export async function resolveAndValidateShareLink(
  rawToken: string,
  pinHeader?: string,
): Promise<IShareLink> {
  const link = await ShareLinkModel.findOne({ tokenHash: sha256(rawToken) });
  if (!link) {
    throw new AppError(404, 'LINK_NOT_FOUND', 'This trip link does not exist.');
  }

  if (link.revokedAt) {
    throw new AppError(410, 'LINK_REVOKED', 'This link has been revoked.');
  }

  const now = new Date();
  // HTTP views, acknowledgements and socket joins must all respect closure,
  // even when a delayed write left the link with a future expiry.
  const open = await TripModel.exists({ _id: link.tripId, status: { $in: OPEN_STATUSES } });
  if (!open) {
    throw new AppError(410, 'LINK_EXPIRED', 'This trip has ended. Thank you for following along.');
  }
  if (link.expiresAt <= now) {
    // An open trip's links never expire, even if nothing has moved it along for 12 hours.
    link.expiresAt = new Date(now.getTime() + LINK_TTL_MS);
    await ShareLinkModel.updateOne({ _id: link._id, revokedAt: null }, { $set: { expiresAt: link.expiresAt } });
  }

  if (link.pinHash) {
    if (link.lockedUntil && link.lockedUntil <= now) {
      await ShareLinkModel.updateOne(
        { _id: link._id, lockedUntil: { $lte: now } },
        { $set: { failedPinAttempts: 0, lockedUntil: null } },
      );
      link.failedPinAttempts = 0;
      link.lockedUntil = null;
    }

    if (link.lockedUntil && link.lockedUntil > now) {
      throw new AppError(
        429,
        'PIN_LOCKED',
        'Too many wrong PIN attempts. Please wait 15 minutes before trying again.',
      );
    }

    if (!pinHeader) {
      throw new AppError(401, 'PIN_REQUIRED', 'Enter the PIN to view this trip.');
    }

    // Claimed before the compare, so guesses sent in parallel cannot all be checked before
    // the lock is set.
    const claimed = await ShareLinkModel.findOneAndUpdate(
      { _id: link._id, lockedUntil: null, failedPinAttempts: { $not: { $gte: MAX_PIN_ATTEMPTS } } },
      { $inc: { failedPinAttempts: 1 } },
      { new: true },
    );
    if (!claimed) throw await lockLink(String(link._id), now);

    if (!(await bcrypt.compare(pinHeader, link.pinHash))) {
      if (claimed.failedPinAttempts >= MAX_PIN_ATTEMPTS) throw await lockLink(String(link._id), now);
      throw new AppError(401, 'INVALID_PIN', 'Incorrect PIN. Please try again.');
    }
    await ShareLinkModel.updateOne({ _id: link._id }, { $set: { failedPinAttempts: 0, lockedUntil: null } });
  }

  return link;
}

export async function getShareView(
  rawToken: string,
  pinHeader: string | undefined,
  userAgent: string,
) {
  const link = await resolveAndValidateShareLink(rawToken, pinHeader);
  const trip = await TripModel.findById(link.tripId);
  if (!trip) {
    throw new AppError(410, 'LINK_EXPIRED', 'This trip has ended. Thank you for following along.');
  }
  if (trip.status === 'arrived' || trip.status === 'cancelled' || trip.status === 'expired') {
    throw new AppError(410, 'LINK_EXPIRED', 'This trip has ended. Thank you for following along.');
  }

  const now = new Date();
  await ShareLinkModel.updateOne(
    { _id: link._id },
    {
      $push: {
        views: {
          $each: [{ at: now, ua: userAgent.slice(0, 200) }],
          $slice: -50,
        },
      },
    },
  );

  const [user, contact, points, last, acks] = await Promise.all([
    UserModel.findById(trip.userId).select('name'),
    link.recipientName ? null : ContactModel.findById(link.contactId),
    recentRoute(trip),
    lastKnownLocation(trip),
    ResponderAckModel.find({ tripId: trip._id }).sort({ at: -1 }),
  ]);

  const lastLocation = last
    ? { lat: last.lat, lng: last.lng, accuracy: last.accuracy, ts: last.ts.toISOString() }
    : null;

  return {
    trip: {
      id: String(trip._id),
      userName: user?.name ?? 'Your friend',
      status: trip.status,
      statusLabel: getStatusLabel(trip.status),
      silent: Boolean(trip.duress),
      emergency: Boolean(trip.emergencySosId),
      destination: trip.destination ?? null,
      travelMode: trip.travelMode ?? null,
      expectedArrival: trip.expectedArrival?.toISOString() ?? null,
      startedAt: trip.startedAt.toISOString(),
      updatedAt: trip.updatedAt.toISOString(),
    },
    lastLocation,
    route: points.map((p) => ({
      lat: p.lat,
      lng: p.lng,
      accuracy: p.accuracy,
      ts: p.ts.toISOString(),
    })),
    acks: acks.map((a) => ({
      contactId: String(a.contactId),
      contactName: a.contactName,
      kind: a.kind ?? 'on_my_way',
      at: a.at.toISOString(),
    })),
    role: contact?.role ?? 'watcher',
    contactName: link.recipientName ?? contact?.name ?? 'Circle member',
    /** The person this link is for, so the page can tell which response is theirs. */
    viewerId: recipientIdOf(link),
    lastOpenedAt: now.toISOString(),
  };
}

export async function acknowledgeShare(rawToken: string, pinHeader: string | undefined) {
  return recordResponse(rawToken, pinHeader, 'on_my_way');
}

/** "I am checking on them" or "I reached them", from any contact on the trip. */
export async function respondToShare(
  rawToken: string,
  pinHeader: string | undefined,
  action: 'checking' | 'reached',
) {
  return recordResponse(rawToken, pinHeader, action);
}

/**
 * Stores a contact's latest response (one per trip and contact), tells the trip room and
 * the owner. Same link and PIN checks as viewing the trip.
 */
async function recordResponse(rawToken: string, pinHeader: string | undefined, kind: ResponseKind) {
  const link = await resolveAndValidateShareLink(rawToken, pinHeader);
  // Watchers and responders alike may say they are on the way.
  const name = link.recipientName ?? (await ContactModel.findById(link.contactId))?.name;
  if (!name) {
    throw new AppError(404, 'CONTACT_NOT_FOUND', 'This contact is no longer in the circle.');
  }
  // An account answering from its link and from the app is one responder.
  const responderId = recipientIdOf(link);

  const now = new Date();
  const ack = await ResponderAckModel.findOneAndUpdate(
    { tripId: link.tripId, contactId: responderId },
    { $set: { contactName: name, kind, at: now } },
    { upsert: true, new: true },
  );

  const trip = await TripModel.findById(link.tripId).select('duress');
  if (trip) {
    emitToTrip(trip, 'ack', {
      contactId: responderId,
      contactName: ack.contactName,
      kind: ack.kind,
      at: ack.at.toISOString(),
    });
  }
  eventBus.emit('share.acknowledged', {
    tripId: String(link.tripId),
    contactId: responderId,
    contactName: name,
    kind,
  });

  return {
    ack: {
      contactId: String(ack.contactId),
      contactName: ack.contactName,
      kind: ack.kind,
      at: ack.at.toISOString(),
    },
  };
}
