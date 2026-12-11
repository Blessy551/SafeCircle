import type { AlertChannel, AlertReason } from '../alerts/alerts.model.js';
import { AlertModel } from '../alerts/alerts.model.js';
import { renderEmailContent, renderSmsBody } from '../alerts/templates.js';
import mongoose from 'mongoose';
import { env } from '../config/env.js';
import { logger } from '../lib/logger.js';
import { formatIst } from '../lib/time.js';
import { decryptToken } from '../lib/tokenCrypto.js';
import { UserModel } from '../modules/auth/auth.model.js';
import { followerAlertRecipients } from '../modules/family/family.service.js';
import { ContactModel, type IContact } from '../modules/contacts/contacts.model.js';
import { LocationModel } from '../modules/locations/locations.model.js';
import { ShareLinkModel } from '../modules/share/share.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { emitToTrip } from '../realtime/socket.js';
import { eventBus } from './eventBus.js';
import { writeAlertSummary } from './messageWriter.js';

const SMS_REASONS = new Set<AlertReason>([
  'sos',
  'missed_checkin',
  'buddy_nudge',
  'trip_started',
  'still_unconfirmed',
]);

/**
 * Reasons that also go to the traveller's family group and circle-mates. Trip starts are left out: family
 * members already get an in-app notice, and an SMS for every trip would be noise. The same set
 * covers the all-clear, so nobody is told about an emergency and never that it ended.
 */
const FAMILY_REASONS = new Set<AlertReason>(['sos', 'missed_checkin', 'still_unconfirmed', 'all_clear']);

/** Where family members open the app. Their live view needs an account, not a share link. */
function appLink(): string {
  return `${new URL(env.WEB_BASE_URL).origin}/`;
}

/** Each contact's personal link for this trip, rebuilt from the encrypted token. */
async function loadShareUrls(tripId: string): Promise<Map<string, string>> {
  const links = await ShareLinkModel.find({ tripId });
  const urls = new Map<string, string>();
  for (const link of links) {
    const token = link.tokenEnc ? decryptToken(link.tokenEnc) : null;
    if (token) urls.set(String(link.contactId), `${env.WEB_BASE_URL}/t/${token}`);
  }
  return urls;
}

export async function handleAlertRequested(payload: {
  tripId: string;
  reason: AlertReason;
  contactId?: string;
  summary?: string;
  windowKey?: string;
}): Promise<void> {
  const trip = await TripModel.findById(payload.tripId);
  if (!trip) return;

  const user = await UserModel.findById(trip.userId).select('name');
  const userName = user?.name ?? 'Your friend';

  let contacts: IContact[] = [];
  if (payload.contactId) {
    const c = await ContactModel.findById(payload.contactId);
    if (c) contacts = [c];
  } else {
    contacts = await ContactModel.find({ circleId: trip.circleId });
  }

  // A family member who is also a circle contact already gets that contact's alert.
  const familyMembers =
    FAMILY_REASONS.has(payload.reason) && !payload.contactId
      ? await followerAlertRecipients(String(trip.userId), new Set(contacts.map((c) => c.email)))
      : [];

  if (contacts.length === 0 && familyMembers.length === 0) return;

  const shareUrls = await loadShareUrls(String(trip._id));

  const lastLoc = await LocationModel.findOne({ tripId: trip._id }).sort({ ts: -1 });
  const locationLink = lastLoc
    ? `https://www.openstreetmap.org/?mlat=${lastLoc.lat.toFixed(5)}&mlon=${lastLoc.lng.toFixed(5)}#map=16/${lastLoc.lat.toFixed(5)}/${lastLoc.lng.toFixed(5)}`
    : env.WEB_BASE_URL;

  const timeStr = formatIst(new Date());
  const summary =
    payload.summary ??
    (await writeAlertSummary({
      name: userName,
      reason: payload.reason,
      destinationLabel: trip.destination.label,
    }));

  const windowKey = payload.windowKey ?? 'default';
  const silent = Boolean(trip.duress);

  const docs: Array<{
    tripId: unknown;
    reason: AlertReason;
    contactId?: unknown;
    userId?: unknown;
    channel: AlertChannel;
    to: string;
    subject?: string;
    body: string;
    status: 'pending';
    attempts: number;
    nextAttemptAt: Date;
    idempotencyKey: string;
  }> = [];

  for (const contact of contacts) {
    const link = shareUrls.get(String(contact._id)) ?? env.WEB_BASE_URL;
    const ctx = {
      name: userName,
      time: timeStr,
      link,
      locationLink,
      summary,
      silent,
    };

    const email = renderEmailContent(payload.reason, ctx);
    docs.push({
      tripId: trip._id,
      reason: payload.reason,
      contactId: contact._id,
      channel: 'email',
      to: contact.email,
      subject: email.subject,
      body: email.body,
      status: 'pending',
      attempts: 0,
      nextAttemptAt: new Date(),
      idempotencyKey: `${trip._id}:${payload.reason}:${contact._id}:${windowKey}:email`,
    });

    if (SMS_REASONS.has(payload.reason)) {
      docs.push({
        tripId: trip._id,
        reason: payload.reason,
        contactId: contact._id,
        channel: 'sms',
        to: contact.phone,
        body: renderSmsBody(payload.reason, ctx),
        status: 'pending',
        attempts: 0,
        nextAttemptAt: new Date(),
        idempotencyKey: `${trip._id}:${payload.reason}:${contact._id}:${windowKey}:sms`,
      });
    }
  }

  for (const member of familyMembers) {
    const ctx = { name: userName, time: timeStr, link: appLink(), locationLink, summary, silent };
    const email = renderEmailContent(payload.reason, ctx);
    const base = {
      tripId: trip._id,
      reason: payload.reason,
      userId: new mongoose.Types.ObjectId(member.userId),
      status: 'pending' as const,
      attempts: 0,
      nextAttemptAt: new Date(),
    };
    docs.push({
      ...base,
      channel: 'email',
      to: member.email,
      subject: email.subject,
      body: email.body,
      idempotencyKey: `${trip._id}:${payload.reason}:user-${member.userId}:${windowKey}:email`,
    });
    if (SMS_REASONS.has(payload.reason)) {
      docs.push({
        ...base,
        channel: 'sms',
        to: member.phone,
        body: renderSmsBody(payload.reason, ctx),
        idempotencyKey: `${trip._id}:${payload.reason}:user-${member.userId}:${windowKey}:sms`,
      });
    }
  }

  try {
    await AlertModel.insertMany(docs, { ordered: false });
  } catch (err) {
    // Ignore duplicate key errors from idempotencyKey
    const code = (err as { code?: number })?.code;
    if (code !== 11000) {
      logger.error({ err, tripId: payload.tripId }, 'Dispatcher failed to insert alerts');
    }
  }

  emitToTrip(trip, 'alert', {
    reason: payload.reason,
    at: new Date().toISOString(),
  });
}

export function registerDispatcherAgent(): void {
  eventBus.on('alert.requested', (payload) => handleAlertRequested(payload));

  // Everyone in the circle hears that a trip started, with their own live link.
  eventBus.on('trip.started', (payload) =>
    handleAlertRequested({ tripId: payload.tripId, reason: 'trip_started', windowKey: 'start' }),
  );

  eventBus.on('trip.arrived', async (payload) => {
    if (payload.previousStatus === 'alert' || payload.previousStatus === 'sos') {
      await handleAlertRequested({
        tripId: payload.tripId,
        reason: 'all_clear',
        windowKey: 'all-clear',
      });
    }
  });
}
