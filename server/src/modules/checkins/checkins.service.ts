import { eventBus } from '../../agents/eventBus.js';
import { LADDER_CONFIG } from '../../agents/checkinAgent.js';
import { AppError } from '../../lib/errors.js';
import { cancelTimersForTrip } from '../../timers/timerService.js';
import { triggerTripSos } from '../sos/sos.service.js';
import { TripModel } from '../trips/trips.model.js';
import { endTripWithPin } from '../trips/endTrip.service.js';
import { scheduleSafetyChecks, transitionTripStatus } from '../trips/trips.service.js';
import { CheckinModel } from './checkins.model.js';

export async function answerCheckin(
  userId: string,
  tripId: string,
  input: {
    checkinId: string;
    answer: 'safe' | 'not_yet' | 'help';
    pin?: string;
    location?: { lat: number; lng: number };
    pressedAt?: string;
    queuedForMs?: number;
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
    // Asked on the way, before the arrival time: the plan has not changed, so the arrival time
    // stays and none of the extensions is used up.
    const asked = await CheckinModel.findOne({ tripId: trip._id, checkinId: trip.activeCheckinId });
    // Given before this question was asked: it answered an earlier one, so this one stays open.
    if (asked && input.queuedForMs !== undefined && Date.now() - input.queuedForMs < asked.promptedAt.getTime()) {
      return { trip };
    }
    // Without an arrival time there is nothing to extend, however long the trip lasts.
    const eta = trip.expectedArrival;
    const onTheWay = !eta || Boolean(asked && asked.reason !== 'eta_passed' && eta.getTime() > Date.now());
    const inc = { extensions: onTheWay ? 0 : 1 };
    if (!onTheWay && trip.extensions >= LADDER_CONFIG.maxExtensions) {
      throw new AppError(
        409,
        'MAX_EXTENSIONS_REACHED',
        'You have already extended this trip twice.',
      );
    }

    const newExpectedArrival = onTheWay
      ? eta ?? null
      : new Date(Math.max(Date.now(), eta.getTime()) + LADDER_CONFIG.notYetExtensionMs);

    if (trip.duress?.shownStatus === 'checkin_due') {
      // The SOS stays on. Only what the traveller sees moves on, as it would normally.
      const shown = await TripModel.findOneAndUpdate(
        { _id: trip._id, 'duress.shownStatus': 'checkin_due' },
        {
          $set: { 'duress.shownStatus': 'active', extensionIds, expectedArrival: newExpectedArrival, lastActivityAt: new Date() },
          $inc: inc,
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
      extraFilter: {
        ...(onTheWay ? {} : { extensions: { $lt: LADDER_CONFIG.maxExtensions } }),
        activeCheckinId: trip.activeCheckinId ?? null,
      },
      set: { expectedArrival: newExpectedArrival, extensionIds },
      inc,
    });

    await CheckinModel.updateOne(
      { tripId: trip._id, checkinId: trip.activeCheckinId ?? input.checkinId },
      { $set: { respondedAt: new Date(), result: 'extended' } },
    );

    await cancelTimersForTrip(tripId, ['checkin_reprompt', 'checkin_buddy', 'checkin_alert', 'eta_due']);
    await scheduleSafetyChecks(updated);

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
    location: input.location,
    pressedAt: input.pressedAt,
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
