import { eventBus } from '../../agents/eventBus.js';
import { LADDER_CONFIG } from '../../agents/checkinAgent.js';
import { AppError } from '../../lib/errors.js';
import { cancelTimersForTrip, scheduleTimer } from '../../timers/timerService.js';
import { triggerTripSos } from '../sos/sos.service.js';
import { TripModel } from '../trips/trips.model.js';
import { endTripWithPin } from '../trips/endTrip.service.js';
import { transitionTripStatus } from '../trips/trips.service.js';
import { CheckinModel } from './checkins.model.js';

export async function answerCheckin(
  userId: string,
  tripId: string,
  input: {
    checkinId: string;
    answer: 'safe' | 'not_yet' | 'help';
    pin?: string;
    location?: { lat: number; lng: number };
  },
) {
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  // "Safe" ends the trip, so it needs the PIN, also when retried.
  if (input.answer === 'safe') {
    const { trip: updated, ended } = await endTripWithPin(userId, tripId, 'arrived', input);
    if (ended) {
      await CheckinModel.updateOne(
        { tripId: trip._id, checkinId: trip.activeCheckinId ?? input.checkinId },
        { $set: { respondedAt: new Date(), result: 'safe' } },
      );
      await cancelTimersForTrip(tripId);
      eventBus.emit('checkin.answered', { tripId, checkinId: input.checkinId, answer: 'safe' });
    }
    return { trip: updated };
  }

  // A retried answer (the client resends when a response is lost) must not fail or
  // repeat its side effects.
  const resultFor = { not_yet: 'extended', help: 'help' } as const;
  const previous = await CheckinModel.findOne({ tripId: trip._id, checkinId: input.checkinId });
  if (previous && previous.result === resultFor[input.answer]) {
    return { trip };
  }

  if (input.answer === 'not_yet') {
    if (trip.extensionIds?.includes(input.checkinId)) return { trip };
    const extensionIds = [...(trip.extensionIds ?? []), input.checkinId];
    if (trip.extensions >= LADDER_CONFIG.maxExtensions) {
      throw new AppError(
        409,
        'MAX_EXTENSIONS_REACHED',
        'You have already extended this trip twice.',
      );
    }

    const newExpectedArrival = new Date(
      Math.max(Date.now(), trip.expectedArrival.getTime()) + LADDER_CONFIG.notYetExtensionMs,
    );

    if (trip.duress?.shownStatus === 'checkin_due') {
      // The SOS stays on. Only what the traveller sees moves on, as it would normally.
      const shown = await TripModel.findOneAndUpdate(
        { _id: trip._id, 'duress.shownStatus': 'checkin_due' },
        {
          $set: { 'duress.shownStatus': 'active', extensionIds, expectedArrival: newExpectedArrival, lastActivityAt: new Date() },
          $inc: { extensions: 1 },
        },
        { new: true },
      );
      return { trip: shown ?? trip };
    }

    const { trip: updated } = await transitionTripStatus({
      tripId,
      userId,
      from: ['checkin_due'],
      to: 'active',
      extraFilter: { extensions: { $lt: LADDER_CONFIG.maxExtensions }, activeCheckinId: trip.activeCheckinId ?? null },
      set: { expectedArrival: newExpectedArrival, extensionIds },
      inc: { extensions: 1 },
    });

    await CheckinModel.updateOne(
      { tripId: trip._id, checkinId: trip.activeCheckinId ?? input.checkinId },
      { $set: { respondedAt: new Date(), result: 'extended' } },
    );

    await cancelTimersForTrip(tripId, ['checkin_reprompt', 'checkin_buddy', 'checkin_alert', 'eta_due']);
    await scheduleTimer('eta_due', tripId, newExpectedArrival, { eta: newExpectedArrival.getTime() });

    eventBus.emit('checkin.answered', {
      tripId,
      checkinId: input.checkinId,
      answer: 'not_yet',
    });

    return { trip: updated };
  }

  // Record the SOS before acknowledging help. A failed send must leave escalation running.
  // The SOS service cancels the ladder once the emergency is recorded.
  const sosRes = await triggerTripSos(userId, tripId, {
    sosId: `checkin-help-${input.checkinId}`,
    triggeredBy: 'button',
  });
  if (sosRes.deduplicated) return sosRes;
  await CheckinModel.updateOne(
    { tripId: trip._id, checkinId: trip.activeCheckinId ?? input.checkinId },
    { $set: { respondedAt: new Date(), result: 'help' } },
  );

  eventBus.emit('checkin.answered', {
    tripId,
    checkinId: input.checkinId,
    answer: 'help',
  });

  return sosRes;
}
