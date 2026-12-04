import { newUuid } from '../lib/ids.js';
import { CheckinModel } from '../modules/checkins/checkins.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { transitionTripStatus } from '../modules/trips/trips.service.js';
import { cancelTimersForTrip, scheduleTimer } from '../timers/timerService.js';
import { registerTimerHandler } from '../timers/worker.js';
import { eventBus } from './eventBus.js';

export const LADDER_CONFIG = {
  checkinWindowMs: 2 * 60 * 1000,
  alertRepeatMs: 10 * 60 * 1000,
  maxAlertRepeats: 3,
  notYetExtensionMs: 10 * 60 * 1000,
  maxExtensions: 2,
};

export async function triggerCheckin(tripId: string, reason: string): Promise<void> {
  const trip = await TripModel.findById(tripId);
  if (!trip || trip.status !== 'active') return;

  await transitionTripStatus({
    tripId,
    from: ['active'],
    to: 'checkin_due',
  });

  const checkinId = newUuid();
  await CheckinModel.create({
    tripId: trip._id,
    checkinId,
    promptedAt: new Date(),
    result: 'pending',
    attempt: 1,
  });

  eventBus.emit('checkin.requested', {
    tripId,
    checkinId,
    attempt: 1,
    reason,
  });

  const windowMs = trip.checkinWindowMs ?? LADDER_CONFIG.checkinWindowMs;
  await scheduleTimer('checkin_reprompt', tripId, new Date(Date.now() + windowMs), {
    checkinId,
  });
}

export function registerCheckinAgent(): void {
  eventBus.on('risk.detected', (payload) => {
    void triggerCheckin(payload.tripId, payload.type);
  });

  registerTimerHandler('eta_due', async (timer) => {
    await triggerCheckin(String(timer.tripId), 'eta_passed');
  });

  registerTimerHandler('checkin_reprompt', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'checkin_due') return;

    const checkinId = String(timer.payload?.checkinId ?? newUuid());
    await CheckinModel.updateOne({ checkinId }, { $set: { attempt: 2 } });

    eventBus.emit('checkin.requested', {
      tripId,
      checkinId,
      attempt: 2,
      reason: 'reprompt',
    });

    const windowMs = trip.checkinWindowMs ?? LADDER_CONFIG.checkinWindowMs;
    const dueAt = new Date(Date.now() + windowMs);
    if (trip.buddyContactId) {
      await scheduleTimer('checkin_buddy', tripId, dueAt, { checkinId });
    } else {
      await scheduleTimer('checkin_alert', tripId, dueAt, { checkinId });
    }
  });

  registerTimerHandler('checkin_buddy', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'checkin_due') return;

    if (trip.buddyContactId) {
      eventBus.emit('alert.requested', {
        tripId,
        reason: 'buddy_nudge',
        contactId: String(trip.buddyContactId),
        windowKey: `buddy-${String(timer.payload?.checkinId ?? '1')}`,
      });
    }

    const windowMs = trip.checkinWindowMs ?? LADDER_CONFIG.checkinWindowMs;
    await scheduleTimer('checkin_alert', tripId, new Date(Date.now() + windowMs), {
      checkinId: timer.payload?.checkinId,
    });
  });

  registerTimerHandler('checkin_alert', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'checkin_due') return;

    await transitionTripStatus({
      tripId,
      from: ['checkin_due'],
      to: 'alert',
    });

    const checkinId = String(timer.payload?.checkinId ?? '');
    if (checkinId) {
      await CheckinModel.updateOne(
        { checkinId, result: 'pending' },
        { $set: { result: 'missed' } },
      );
    }

    eventBus.emit('checkin.missed', { tripId, checkinId });
    eventBus.emit('alert.requested', {
      tripId,
      reason: 'missed_checkin',
      windowKey: 'initial',
    });

    await scheduleTimer(
      'alert_repeat',
      tripId,
      new Date(Date.now() + LADDER_CONFIG.alertRepeatMs),
      { repeatCount: 1 },
    );
  });

  registerTimerHandler('alert_repeat', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'alert') return;

    const repeatCount = Number(timer.payload?.repeatCount ?? 1);
    if (repeatCount > LADDER_CONFIG.maxAlertRepeats) return;

    eventBus.emit('alert.requested', {
      tripId,
      reason: 'missed_checkin',
      windowKey: `repeat-${repeatCount}`,
    });

    if (repeatCount < LADDER_CONFIG.maxAlertRepeats) {
      await scheduleTimer(
        'alert_repeat',
        tripId,
        new Date(Date.now() + LADDER_CONFIG.alertRepeatMs),
        { repeatCount: repeatCount + 1 },
      );
    }
  });

  eventBus.on('trip.ended', (payload) => {
    void cancelTimersForTrip(payload.tripId);
  });
}
