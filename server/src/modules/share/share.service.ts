import bcrypt from 'bcrypt';
import mongoose from 'mongoose';
import { AppError } from '../../lib/errors.js';
import { sha256 } from '../../lib/ids.js';
import { emitToTrip } from '../../realtime/socket.js';
import { UserModel } from '../auth/auth.model.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { LocationModel } from '../locations/locations.model.js';
import { TripModel } from '../trips/trips.model.js';
import { getStatusLabel } from '../trips/trips.service.js';
import { ResponderAckModel } from './responderAck.model.js';
import { type IShareLink, ShareLinkModel } from './share.model.js';

const PIN_LOCK_MINUTES = 15;
const MAX_PIN_ATTEMPTS = 5;

export async function listTripShareLinks(userId: string, tripId: string) {
  if (!mongoose.Types.ObjectId.isValid(tripId)) {
    throw new AppError(400, 'INVALID_ID', 'Invalid trip id.');
  }
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  const links = await ShareLinkModel.find({ tripId: trip._id });
  const contactIds = links.map((l) => l.contactId);
  const contacts = await ContactModel.find({ _id: { $in: contactIds } });
  const contactMap = new Map(contacts.map((c) => [String(c._id), c]));
  const now = new Date();

  return links.map((l) => {
    const contact = contactMap.get(String(l.contactId));
    let status: 'active' | 'revoked' | 'expired' = 'active';
    if (l.revokedAt) status = 'revoked';
    else if (l.expiresAt <= now) status = 'expired';

    const lastView = l.views.length > 0 ? l.views[l.views.length - 1].at : null;
    return {
      contactId: String(l.contactId),
      contactName: contact?.name ?? 'Contact',
      role: contact?.role ?? 'watcher',
      status,
      lastOpenedAt: lastView,
      viewCount: l.views.length,
    };
  });
}

export async function revokeShareLink(
  userId: string,
  tripId: string,
  contactId: string,
): Promise<void> {
  if (!mongoose.Types.ObjectId.isValid(tripId) || !mongoose.Types.ObjectId.isValid(contactId)) {
    throw new AppError(400, 'INVALID_ID', 'Invalid id.');
  }
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  const link = await ShareLinkModel.findOneAndUpdate(
    { tripId: trip._id, contactId, revokedAt: null },
    { $set: { revokedAt: new Date() } },
    { new: true },
  );
  if (!link) {
    throw new AppError(404, 'SHARE_LINK_NOT_FOUND', 'Share link not found.');
  }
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
  if (link.expiresAt <= now) {
    throw new AppError(
      410,
      'LINK_EXPIRED',
      'This trip has ended. Thank you for following along.',
    );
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

    const match = await bcrypt.compare(pinHeader, link.pinHash);
    if (!match) {
      // Count atomically. A read-then-write count lets parallel guesses all see the
      // same old value, so the lockout could be bypassed by firing guesses at once.
      const updated = await ShareLinkModel.findOneAndUpdate(
        { _id: link._id },
        { $inc: { failedPinAttempts: 1 } },
        { new: true },
      );
      if (updated && updated.failedPinAttempts >= MAX_PIN_ATTEMPTS) {
        await ShareLinkModel.updateOne(
          { _id: link._id, $or: [{ lockedUntil: null }, { lockedUntil: { $lte: now } }] },
          { $set: { lockedUntil: new Date(now.getTime() + PIN_LOCK_MINUTES * 60 * 1000) } },
        );
        throw new AppError(
          429,
          'PIN_LOCKED',
          'Too many wrong PIN attempts. Please wait 15 minutes before trying again.',
        );
      }
      throw new AppError(401, 'INVALID_PIN', 'Incorrect PIN. Please try again.');
    }

    if (link.failedPinAttempts > 0 || link.lockedUntil) {
      await ShareLinkModel.updateOne(
        { _id: link._id },
        { $set: { failedPinAttempts: 0, lockedUntil: null } },
      );
    }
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

  const [user, contact, points, acks] = await Promise.all([
    UserModel.findById(trip.userId).select('name'),
    ContactModel.findById(link.contactId),
    LocationModel.find({ tripId: trip._id }).sort({ ts: 1 }).limit(500),
    ResponderAckModel.find({ tripId: trip._id }).sort({ at: -1 }),
  ]);

  const lastLocation =
    points.length > 0
      ? {
          lat: points[points.length - 1].lat,
          lng: points[points.length - 1].lng,
          accuracy: points[points.length - 1].accuracy,
          ts: points[points.length - 1].ts.toISOString(),
        }
      : null;

  return {
    trip: {
      id: String(trip._id),
      userName: user?.name ?? 'Your friend',
      status: trip.status,
      statusLabel: getStatusLabel(trip.status),
      destination: trip.destination,
      expectedArrival: trip.expectedArrival.toISOString(),
      startedAt: trip.startedAt.toISOString(),
      updatedAt: trip.updatedAt.toISOString(),
    },
    lastLocation,
    route: points.map((p) => ({
      lat: p.lat,
      lng: p.lng,
      ts: p.ts.toISOString(),
    })),
    acks: acks.map((a) => ({
      contactId: String(a.contactId),
      contactName: a.contactName,
      at: a.at.toISOString(),
    })),
    role: contact?.role ?? 'watcher',
    contactName: contact?.name ?? 'Circle member',
    lastOpenedAt: now.toISOString(),
  };
}

export async function acknowledgeShare(rawToken: string, pinHeader: string | undefined) {
  const link = await resolveAndValidateShareLink(rawToken, pinHeader);
  const contact = await ContactModel.findById(link.contactId);
  if (!contact || contact.role !== 'responder') {
    throw new AppError(403, 'RESPONDER_ONLY', 'Only responders can confirm they are on the way.');
  }

  const now = new Date();
  const ack = await ResponderAckModel.findOneAndUpdate(
    { tripId: link.tripId, contactId: contact._id },
    { $set: { contactName: contact.name, at: now } },
    { upsert: true, new: true },
  );

  emitToTrip(String(link.tripId), 'ack', {
    contactName: ack.contactName,
    at: ack.at.toISOString(),
  });

  return {
    ack: {
      contactId: String(ack.contactId),
      contactName: ack.contactName,
      at: ack.at.toISOString(),
    },
  };
}
