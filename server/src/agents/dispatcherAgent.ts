import type { AlertChannel, AlertReason } from '../alerts/alerts.model.js';
import { AlertModel } from '../alerts/alerts.model.js';
import { renderEmailContent, renderSmsBody } from '../alerts/templates.js';
import { env } from '../config/env.js';
import { logger } from '../lib/logger.js';
import { decryptToken } from '../lib/tokenCrypto.js';
import { UserModel } from '../modules/auth/auth.model.js';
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

  if (contacts.length === 0) return;

  const shareUrls = await loadShareUrls(String(trip._id));

  const lastLoc = await LocationModel.findOne({ tripId: trip._id }).sort({ ts: -1 });
  const locationLink = lastLoc
    ? `https://www.openstreetmap.org/?mlat=${lastLoc.lat.toFixed(5)}&mlon=${lastLoc.lng.toFixed(5)}#map=16/${lastLoc.lat.toFixed(5)}/${lastLoc.lng.toFixed(5)}`
    : env.WEB_BASE_URL;

  const timeStr = new Date().toISOString().slice(11, 16) + ' UTC';
  const summary =
    payload.summary ??
    (await writeAlertSummary({
      name: userName,
      reason: payload.reason,
      destinationLabel: trip.destination.label,
    }));

  const windowKey = payload.windowKey ?? 'default';

  const docs: Array<{
    tripId: unknown;
    reason: AlertReason;
    contactId: unknown;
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

  try {
    await AlertModel.insertMany(docs, { ordered: false });
  } catch (err) {
    // Ignore duplicate key errors from idempotencyKey
    const code = (err as { code?: number })?.code;
    if (code !== 11000) {
      logger.error({ err, tripId: payload.tripId }, 'Dispatcher failed to insert alerts');
    }
  }

  emitToTrip(String(trip._id), 'alert', {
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
