import { newUuid } from '../lib/ids.js';
import { CheckinModel } from '../modules/checkins/checkins.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { isTransitionConflict, transitionTripStatus } from '../modules/trips/trips.service.js';
import { cancelTimersForTrip, scheduleTimer } from '../timers/timerService.js';
import { TimerModel } from '../timers/timers.model.js';
import { registerTimerHandler } from '../timers/worker.js';
import type { TimerType } from '../timers/timers.model.js';

/**
 * Schedules the next step of a check-in once. A timer can run twice (a retry after a crash), and
 * the second run must not add a second escalation.
 */
async function scheduleNextOnce(type: TimerType, tripId: string, dueAt: Date, checkinId: unknown): Promise<void> {
  const exists = await TimerModel.exists({
    tripId,
    type,
    'payload.checkinId': checkinId,
    status: { $in: ['pending', 'claimed', 'done'] },
  });
  if (!exists) await scheduleTimer(type, tripId, dueAt, { checkinId });
}
import { eventBus } from './eventBus.js';

export const LADDER_CONFIG = {
  checkinWindowMs: 2 * 60 * 1000,
  notYetExtensionMs: 10 * 60 * 1000,
  maxExtensions: 2,
};

export async function triggerCheckin(tripId: string, reason: string, eta?: number | null): Promise<void> {
  const trip = await TripModel.findById(tripId);
  if (!trip || trip.status !== 'active') return;
  if (eta !== undefined && (trip.expectedArrival?.getTime() ?? null) !== eta) return;

  const checkinId = newUuid();
  await CheckinModel.create({
    tripId: trip._id,
    checkinId,
    promptedAt: new Date(),
    result: 'pending',
    attempt: 1,
    reason,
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
    await transitionTripStatus({
      tripId, from: ['active'], to: 'checkin_due',
      extraFilter: { expectedArrival: trip.expectedArrival ?? null },
      set: { activeCheckinId: checkinId },
    });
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
    // A claimed timer can outlive an extension. Old timers lack the ETA snapshot.
    const eta = timer.payload?.eta;
    // Null: the daily question on a trip without an arrival time.
    await triggerCheckin(
      String(timer.tripId),
      eta === null ? 'long_trip' : 'eta_passed',
      typeof eta === 'number' || eta === null ? eta : undefined,
    );
  });

  registerTimerHandler('checkin_reprompt', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'checkin_due') return;
    if (trip.activeCheckinId && trip.activeCheckinId !== timer.payload?.checkinId) return;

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
    await scheduleNextOnce(trip.buddyUserId ? 'checkin_buddy' : 'checkin_alert', tripId, dueAt, checkinId);
  });

  registerTimerHandler('checkin_buddy', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'checkin_due') return;
    if (trip.activeCheckinId && trip.activeCheckinId !== timer.payload?.checkinId) return;

    if (trip.buddyUserId) {
      eventBus.emit('checkin.buddy_due', { tripId, buddyUserId: String(trip.buddyUserId) });
    }

    const windowMs = trip.checkinWindowMs ?? LADDER_CONFIG.checkinWindowMs;
    await scheduleNextOnce('checkin_alert', tripId, new Date(Date.now() + windowMs), timer.payload?.checkinId);
  });

  registerTimerHandler('checkin_alert', async (timer) => {
    const tripId = String(timer.tripId);
    const trip = await TripModel.findById(tripId);
    if (!trip || trip.status !== 'checkin_due') return;
    if (trip.activeCheckinId && trip.activeCheckinId !== timer.payload?.checkinId) return;

    try {
      await transitionTripStatus({
        tripId,
        from: ['checkin_due'],
        to: 'alert',
        extraFilter: { activeCheckinId: trip.activeCheckinId ?? null },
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

    // A missed check-in is not an SOS. App members and the traveller get an in-app notice; only
    // people with no account, who cannot see one, get an email, once.
    eventBus.emit('checkin.missed', { tripId, checkinId });
    eventBus.emit('alert.requested', {
      tripId,
      reason: 'missed_checkin',
      windowKey: `missed-${checkinId}`,
      emailOnlyPeople: true,
    });
  });

  eventBus.on('trip.ended', (payload) => cancelTimersForTrip(payload.tripId));
}
