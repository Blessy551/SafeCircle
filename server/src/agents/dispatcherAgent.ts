import type { AlertChannel, AlertReason } from '../alerts/alerts.model.js';
import { AlertModel } from '../alerts/alerts.model.js';
import { renderEmailContent, renderSmsBody } from '../alerts/templates.js';
import mongoose from 'mongoose';
import { env } from '../config/env.js';
import { logger } from '../lib/logger.js';
import { formatIst } from '../lib/time.js';
import { decryptToken } from '../lib/tokenCrypto.js';
import { UserModel } from '../modules/auth/auth.model.js';
import { lastKnownLocation } from '../modules/locations/positions.service.js';
import { recipientIdOf, ShareLinkModel } from '../modules/share/share.model.js';
import { tripRecipients } from '../modules/trips/followers.service.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { emitToTrip } from '../realtime/socket.js';
import { eventBus } from './eventBus.js';
import { writeAlertSummary } from './messageWriter.js';

const SMS_REASONS = new Set<AlertReason>([
  'sos',
  'trip_started',
  'sos_reminder',
  'sos_stopped',
]);

/** Where an account opens the app, used only if their personal link is missing. */
function appLink(): string {
  return `${new URL(env.WEB_BASE_URL).origin}/`;
}

/** Each recipient's personal link for this trip, rebuilt from the encrypted token. */
async function loadShareUrls(tripId: string): Promise<Map<string, string>> {
  const links = await ShareLinkModel.find({ tripId, revokedAt: null });
  const urls = new Map<string, string>();
  for (const link of links) {
    const token = link.tokenEnc ? decryptToken(link.tokenEnc) : null;
    if (token) urls.set(recipientIdOf(link), `${env.WEB_BASE_URL}/t/${token}`);
  }
  return urls;
}

export async function handleAlertRequested(payload: {
  tripId: string;
  reason: AlertReason;
  contactId?: string;
  summary?: string;
  windowKey?: string;
  emailOnlyPeople?: boolean;
  /** Who to tell, when that is not the trip's circles of this moment. */
  circleIds?: string[];
}): Promise<void> {
  const trip = await TripModel.findById(payload.tripId);
  if (!trip) return;

  const user = await UserModel.findById(trip.userId).select('name phone');
  const userName = user?.name ?? 'Your friend';

  // The trip's circles, once per person (after an SOS that is every circle of the traveller).
  let recipients = await tripRecipients(
    payload.circleIds
      ? { userId: trip.userId, circleIds: payload.circleIds.map((id) => new mongoose.Types.ObjectId(id)) }
      : trip,
  );
  if (payload.contactId) recipients = recipients.filter((r) => r.id === payload.contactId);
  if (payload.emailOnlyPeople) recipients = recipients.filter((r) => r.kind === 'emailOnly');
  if (recipients.length === 0) return;

  const shareUrls = await loadShareUrls(String(trip._id));

  // Newest of the tracked points and the SOS position, same as the in-app view.
  const last = await lastKnownLocation(trip);
  const location = last ? { lat: last.lat, lng: last.lng } : null;
  const phone = user?.phone ?? null;
  const endReason: 'arrived' | 'cancelled' = trip.status === 'cancelled' ? 'cancelled' : 'arrived';

  const timeStr = formatIst(new Date());
  const summary =
    payload.summary ??
    (await writeAlertSummary({
      name: userName,
      reason: payload.reason,
      destinationLabel: trip.destination?.label ?? null,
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
    html?: string;
    status: 'pending';
    attempts: number;
    nextAttemptAt: Date;
    idempotencyKey: string;
  }> = [];

  for (const r of recipients) {
    const ctx = {
      name: userName,
      time: timeStr,
      link: shareUrls.get(r.id) ?? appLink(),
      location,
      phone,
      summary,
      silent,
      endReason,
      arrival: trip.expectedArrival ? formatIst(trip.expectedArrival) : null,
    };
    const id = new mongoose.Types.ObjectId(r.id);
    const base = {
      tripId: trip._id,
      reason: payload.reason,
      ...(r.kind === 'user' ? { userId: id } : { contactId: id }),
      status: 'pending' as const,
      attempts: 0,
      nextAttemptAt: new Date(),
    };
    const key = `${trip._id}:${payload.reason}:${r.kind === 'user' ? 'user' : 'eo'}-${r.id}:${windowKey}`;

    const email = renderEmailContent(payload.reason, ctx);
    docs.push({
      ...base,
      channel: 'email',
      to: r.email,
      subject: email.subject,
      body: email.text,
      html: email.html,
      idempotencyKey: `${key}:email`,
    });
    if (SMS_REASONS.has(payload.reason) && r.phone) {
      docs.push({ ...base, channel: 'sms', to: r.phone, body: renderSmsBody(payload.reason, ctx), idempotencyKey: `${key}:sms` });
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

  // Everyone in the trip's circles hears that it started, with their own live link.
  eventBus.on('trip.started', (payload) =>
    handleAlertRequested({ tripId: payload.tripId, reason: 'trip_started', windowKey: 'start' }),
  );

  // Everyone who got the SOS hears it was stopped, once per stop.
  eventBus.on('sos.stopped', (payload) =>
    handleAlertRequested({
      tripId: payload.tripId,
      reason: 'sos_stopped',
      windowKey: `sos-stopped-${payload.stopId}`,
      circleIds: payload.circleIds,
    }),
  );

  eventBus.on('trip.arrived', async (payload) => {
    if (payload.previousStatus === 'alert' || payload.previousStatus === 'sos') {
      await handleAlertRequested({
        tripId: payload.tripId,
        reason: 'all_clear',
        windowKey: 'all-clear',
        // The same people who were emailed about the missed check-in.
        emailOnlyPeople: payload.previousStatus === 'alert',
      });
    }
  });
}
