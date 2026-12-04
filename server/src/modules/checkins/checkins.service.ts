import { eventBus } from '../../agents/eventBus.js';
import { LADDER_CONFIG } from '../../agents/checkinAgent.js';
import { AppError } from '../../lib/errors.js';
import { cancelTimersForTrip, scheduleTimer } from '../../timers/timerService.js';
import { triggerSos } from '../sos/sos.service.js';
import { TripModel } from '../trips/trips.model.js';
import { arriveTrip, transitionTripStatus } from '../trips/trips.service.js';
import { CheckinModel } from './checkins.model.js';

export async function answerCheckin(
  userId: string,
  tripId: string,
  input: { checkinId: string; answer: 'safe' | 'not_yet' | 'help' },
) {
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  // A retried answer (the client resends when a response is lost) must not fail or
  // repeat its side effects.
  const resultFor = { safe: 'safe', not_yet: 'extended', help: 'help' } as const;
  const previous = await CheckinModel.findOne({ tripId: trip._id, checkinId: input.checkinId });
  if (previous && previous.result === resultFor[input.answer]) {
    return { trip };
  }
  if (input.answer === 'safe' && trip.status === 'arrived') {
    return { trip };
  }

  if (input.answer === 'safe') {
    await CheckinModel.updateOne(
      { tripId: trip._id, checkinId: input.checkinId },
      { $set: { respondedAt: new Date(), result: 'safe' } },
    );
    await cancelTimersForTrip(tripId);
    const updated = await arriveTrip(userId, tripId);
    eventBus.emit('checkin.answered', {
      tripId,
      checkinId: input.checkinId,
      answer: 'safe',
    });
    return { trip: updated };
  }

  if (input.answer === 'not_yet') {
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

    const { trip: updated } = await transitionTripStatus({
      tripId,
      userId,
      from: ['checkin_due'],
      to: 'active',
      extraFilter: { extensions: { $lt: LADDER_CONFIG.maxExtensions } },
      set: { expectedArrival: newExpectedArrival },
      inc: { extensions: 1 },
    });

    await CheckinModel.updateOne(
      { tripId: trip._id, checkinId: input.checkinId },
      { $set: { respondedAt: new Date(), result: 'extended' } },
    );

    await cancelTimersForTrip(tripId, ['checkin_reprompt', 'checkin_buddy', 'checkin_alert', 'eta_due']);
    await scheduleTimer('eta_due', tripId, newExpectedArrival);

    eventBus.emit('checkin.answered', {
      tripId,
      checkinId: input.checkinId,
      answer: 'not_yet',
    });

    return { trip: updated };
  }

  // answer === 'help' -> fires SOS
  await CheckinModel.updateOne(
    { tripId: trip._id, checkinId: input.checkinId },
    { $set: { respondedAt: new Date(), result: 'help' } },
  );
  await cancelTimersForTrip(tripId);

  const sosRes = await triggerSos(userId, tripId, {
    sosId: `checkin-help-${input.checkinId}`,
    triggeredBy: 'button',
  });

  eventBus.emit('checkin.answered', {
    tripId,
    checkinId: input.checkinId,
    answer: 'help',
  });

  return sosRes;
}
