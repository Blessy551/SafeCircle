import { newUuid } from '../lib/ids.js';
import { CheckinModel } from '../modules/checkins/checkins.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { isTransitionConflict, transitionTripStatus } from '../modules/trips/trips.service.js';
import { cancelTimersForTrip, scheduleTimer } from '../timers/timerService.js';
import { TimerModel } from '../timers/timers.model.js';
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

  const checkinId = newUuid();
  await CheckinModel.create({
    tripId: trip._id,
    checkinId,
    promptedAt: new Date(),
    result: 'pending',
    attempt: 1,
  });

  // Schedule the escalation timer BEFORE changing state. If the process dies in
  // between, the timer fires later, sees the trip is not in check-in state and does
  // nothing. The reverse order could leave a trip stuck in checkin_due with nothing
  // left to escalate it.
  const windowMs = trip.checkinWindowMs ?? LADDER_CONFIG.checkinWindowMs;
  const timer = await scheduleTimer('checkin_reprompt', tripId, new Date(Date.now() + windowMs), {
    checkinId,
  });

  try {
    await transitionTripStatus({ tripId, from: ['active'], to: 'checkin_due' });
  } catch (err) {
    // Lost a race (for example the ETA timer and a risk event fired together, or the
    // user arrived). Undo our bookkeeping and stand down.
    await TimerModel.updateOne({ _id: timer._id, status: 'pending' }, { $set: { status: 'cancelled' } });
    await CheckinModel.deleteOne({ checkinId });
    if (isTransitionConflict(err)) return;
    throw err;
  }

  eventBus.emit('checkin.requested', {
    tripId,
    checkinId,
    attempt: 1,
    reason,
  });
}

export function registerCheckinAgent(): void {
  eventBus.on('risk.detected', (payload) => triggerCheckin(payload.tripId, payload.type));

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

    try {
      await transitionTripStatus({
        tripId,
        from: ['checkin_due'],
        to: 'alert',
      });
    } catch (err) {
      // The user arrived or pressed SOS at the same moment: nothing to escalate.
      if (isTransitionConflict(err)) return;
      throw err;
    }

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
    const finalCount = LADDER_CONFIG.maxAlertRepeats + 1;
    if (repeatCount > finalCount) return;

    if (repeatCount === finalCount) {
      // One last "still unconfirmed" alert to every contact, then the ladder stops.
      eventBus.emit('alert.requested', {
        tripId,
        reason: 'still_unconfirmed',
        windowKey: 'final',
      });
      return;
    }

    eventBus.emit('alert.requested', {
      tripId,
      reason: 'missed_checkin',
      windowKey: `repeat-${repeatCount}`,
    });

    // After the last repeat, one more step at the same spacing sends the final alert.
    await scheduleTimer(
      'alert_repeat',
      tripId,
      new Date(Date.now() + LADDER_CONFIG.alertRepeatMs),
      { repeatCount: repeatCount + 1 },
    );
  });

  eventBus.on('trip.ended', (payload) => cancelTimersForTrip(payload.tripId));
}
