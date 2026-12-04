import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { cancelTimersForTrip } from '../../timers/timerService.js';
import { type ITrip, TripModel } from '../trips/trips.model.js';
import { transitionTripStatus } from '../trips/trips.service.js';
import { SosEventModel, type SosTrigger } from './sosEvents.model.js';

export async function triggerSos(
  userId: string,
  tripId: string,
  input: {
    sosId: string;
    triggeredBy: SosTrigger;
    location?: { lat: number; lng: number };
  },
) {
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  // Idempotency check by sosId
  const existingSos = await SosEventModel.findOne({ sosId: input.sosId });
  if (existingSos) {
    return { trip, sosEvent: existingSos, deduplicated: true };
  }

  const now = new Date();
  let sosEvent;
  try {
    sosEvent = await SosEventModel.create({
      sosId: input.sosId,
      tripId: trip._id,
      triggeredBy: input.triggeredBy,
      location: input.location ?? null,
      ts: now,
    });
  } catch (err) {
    const code = (err as { code?: number })?.code;
    if (code === 11000) {
      const dup = await SosEventModel.findOne({ sosId: input.sosId });
      return { trip, sosEvent: dup, deduplicated: true };
    }
    throw err;
  }

  let updatedTrip: ITrip = trip;
  if (trip.status === 'active' || trip.status === 'checkin_due' || trip.status === 'alert') {
    const res = await transitionTripStatus({
      tripId,
      userId,
      from: ['active', 'checkin_due', 'alert'],
      to: 'sos',
    });
    updatedTrip = res.trip;
  }

  await cancelTimersForTrip(tripId, ['eta_due', 'checkin_reprompt', 'checkin_buddy', 'checkin_alert', 'alert_repeat']);

  eventBus.emit('sos.triggered', {
    tripId: String(trip._id),
    sosId: sosEvent.sosId,
    triggeredBy: sosEvent.triggeredBy,
    location: sosEvent.location ?? undefined,
    ts: now,
  });

  eventBus.emit('alert.requested', {
    tripId: String(trip._id),
    reason: 'sos',
    windowKey: `sos-${sosEvent.sosId}`,
  });

  return { trip: updatedTrip, sosEvent, deduplicated: false };
}
