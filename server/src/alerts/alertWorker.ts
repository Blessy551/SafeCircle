import { env } from '../config/env.js';
import { DEMO_DOMAIN } from '../lib/demo.js';
import { logger } from '../lib/logger.js';
import { UserModel } from '../modules/auth/auth.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { AlertModel, type IAlert } from './alerts.model.js';
import { ConsoleAlertProvider } from './console.provider.js';
import type { AlertProvider } from './provider.js';
import { SesAlertProvider } from './ses.provider.js';
import { SmtpAlertProvider } from './smtp.provider.js';
import { SnsAlertProvider } from './sns.provider.js';

const BACKOFF_MS = [5000, 15000, 45000, 45000, 45000];
const MAX_ATTEMPTS = 5;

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
    const claimUntil = new Date(now.getTime() + 60_000);
    const alert: IAlert | null = await AlertModel.findOneAndUpdate(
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
      if (nextAttemptNumber >= MAX_ATTEMPTS) {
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
        const delayMs = BACKOFF_MS[Math.min(nextAttemptNumber - 1, BACKOFF_MS.length - 1)];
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
