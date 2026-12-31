import { env } from '../config/env.js';
import { DEMO_DOMAIN } from '../lib/demo.js';
import { logger } from '../lib/logger.js';
import { UserModel } from '../modules/auth/auth.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { AlertModel, type AlertReason } from './alerts.model.js';
import { ConsoleAlertProvider } from './console.provider.js';
import type { AlertProvider } from './provider.js';
import { SesAlertProvider } from './ses.provider.js';
import { SmtpAlertProvider } from './smtp.provider.js';
import { SnsAlertProvider } from './sns.provider.js';

/**
 * How long one send may take before another poll picks the alert up. Must be longer than the mail
 * timeouts in smtp.provider.ts, or a slow server gets the same message twice.
 */
export const CLAIM_MS = 120_000;
const BACKOFF_MS = [5000, 15000, 45000, 45000, 45000];
const MAX_ATTEMPTS = 5;
/** Safety news keeps trying through a longer outage: five quick tries, then every 5 minutes. */
const LATE_BACKOFF_MS = 5 * 60 * 1000;
const MAX_SAFETY_ATTEMPTS = 80; // a little over 6 hours

/**
 * Whether an alert that did not go out at once is still true. The trip may have moved on by the
 * next try, and old news could contradict newer news.
 */
export function stillTrue(reason: AlertReason, status: string): boolean {
  if (reason === 'sos' || reason === 'sos_reminder') return status === 'sos';
  if (reason === 'sos_stopped') return status !== 'sos';
  if (reason === 'all_clear' || reason === 'trip_started') return true;
  return status === 'checkin_due' || status === 'alert' || status === 'sos';
}

export interface AlertProviders {
  email: AlertProvider;
  sms: AlertProvider;
}

export function createDefaultProviders(): AlertProviders {
  const consoleProvider = new ConsoleAlertProvider();
  const sms = env.SMS_PROVIDER ?? (env.ALERT_PROVIDER === 'aws' ? 'sns' : 'console');
  return {
    email: env.ALERT_PROVIDER === 'aws' ? new SesAlertProvider()
      : env.ALERT_PROVIDER === 'smtp' ? new SmtpAlertProvider() : consoleProvider,
    sms: sms === 'sns' ? new SnsAlertProvider() : consoleProvider,
  };
}

let activeProviders: AlertProviders = createDefaultProviders();
let intervalHandle: NodeJS.Timeout | null = null;

export function setAlertProviders(providers: AlertProviders): void {
  activeProviders = providers;
}

/** Sends one email right away, outside the queue: no retries, and nothing is stored. */
export async function sendEmail(email: { to: string; subject: string; text: string; html?: string }): Promise<void> {
  await activeProviders.email.send({ channel: 'email', to: email.to, subject: email.subject, body: email.text, html: email.html });
}

const demoProvider = new ConsoleAlertProvider();

async function isDemoTrip(tripId: string): Promise<boolean> {
  const trip = await TripModel.findById(tripId).select('userId');
  if (!trip) return false;
  const owner = await UserModel.findById(trip.userId).select('email');
  return owner?.email.endsWith(`@${DEMO_DOMAIN}`) ?? false;
}

export async function processDueAlerts(now = new Date()): Promise<number> {
  let processed = 0;

  while (true) {
    // Atomically claim a due alert by pushing nextAttemptAt into the future temporarily
    const claimUntil = new Date(Math.max(now.getTime(), Date.now()) + CLAIM_MS);
    const alert = await AlertModel.findOneAndUpdate(
      {
        status: { $in: ['pending', 'retry'] },
        nextAttemptAt: { $lte: now },
      },
      {
        $set: { nextAttemptAt: claimUntil },
      },
      { sort: { nextAttemptAt: 1 }, new: true },
    );

    if (!alert) break;
    processed++;

    // If the provider was down and this alert sat in retry while the trip was
    // resolved, do not send a scary "missed check-in" after the person is safe.
    if (
      alert.reason === 'missed_checkin' ||
      alert.reason === 'buddy_nudge' ||
      alert.reason === 'still_unconfirmed'
    ) {
      const trip = await TripModel.findById(alert.tripId).select('status');
      if (!trip || ['arrived', 'cancelled', 'expired'].includes(trip.status)) {
        await AlertModel.updateOne(
          { _id: alert._id },
          { $set: { status: 'skipped', lastError: 'trip_resolved' } },
        );
        continue;
      }
    }

    if (alert.attempts > 0) {
      const trip = await TripModel.findById(alert.tripId).select('status');
      if (!trip || !stillTrue(alert.reason, trip.status)) {
        await AlertModel.updateOne({ _id: alert._id }, { $set: { status: 'skipped', lastError: 'out_of_date' } });
        continue;
      }
    }

    // Demo trips are shared by every visitor: their alerts are only logged, never really
    // sent, so nobody can use a demo account to text or email real people.
    const provider = (await isDemoTrip(String(alert.tripId)))
      ? demoProvider
      : alert.channel === 'email'
        ? activeProviders.email
        : activeProviders.sms;
    const nextAttemptNumber = alert.attempts + 1;

    try {
      const result = await provider.send({
        channel: alert.channel,
        to: alert.to,
        subject: alert.subject,
        body: alert.body,
        html: alert.html,
      });

      await AlertModel.updateOne(
        { _id: alert._id },
        {
          $set: {
            status: 'sent',
            attempts: nextAttemptNumber,
            providerMessageId: result.id,
            lastError: null,
          },
        },
      );
    } catch (err) {
      const message = err instanceof Error ? err.message : 'Unknown provider error';
      const limit = alert.reason === 'trip_started' ? MAX_ATTEMPTS : MAX_SAFETY_ATTEMPTS;
      if (nextAttemptNumber >= limit) {
        await AlertModel.updateOne(
          { _id: alert._id },
          {
            $set: {
              status: 'failed',
              attempts: nextAttemptNumber,
              lastError: message,
            },
          },
        );
        logger.error({ alertId: alert._id, err: message }, 'Alert permanently failed');
      } else {
        const delayMs = nextAttemptNumber >= MAX_ATTEMPTS ? LATE_BACKOFF_MS : BACKOFF_MS[nextAttemptNumber - 1];
        await AlertModel.updateOne(
          { _id: alert._id },
          {
            $set: {
              status: 'retry',
              attempts: nextAttemptNumber,
              nextAttemptAt: new Date(now.getTime() + delayMs),
              lastError: message,
            },
          },
        );
      }
    }
  }

  return processed;
}

export function startAlertWorker(pollIntervalMs = 2000): void {
  if (intervalHandle) return;
  intervalHandle = setInterval(() => {
    void processDueAlerts();
  }, pollIntervalMs);
}

export function stopAlertWorker(): void {
  if (intervalHandle) {
    clearInterval(intervalHandle);
    intervalHandle = null;
  }
}
