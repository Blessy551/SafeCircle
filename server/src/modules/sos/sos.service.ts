import mongoose from 'mongoose';
import { backUpSosAlert } from '../../agents/dispatcherAgent.js';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { logger } from '../../lib/logger.js';
import { cancelTimersForTrip, scheduleTimer } from '../../timers/timerService.js';
import { requirePin } from '../auth/auth.service.js';
import { NotificationModel } from '../family/family.model.js';
import { ResponderAckModel } from '../share/responderAck.model.js';
import { disconnectShareLinks } from '../../realtime/socket.js';
import { circleIdsOf, narrowToPickedCircles, widenToAllCircles } from '../trips/followers.service.js';
import { OPEN_STATUSES, isShownOpen, type ITrip, SHOWN_OPEN, type ShownStatus, shownStatus, TripModel } from '../trips/trips.model.js';
import { emitStatus, getTrip, isTransitionConflict, STALE_AFTER_MS, startTrip, transitionTripStatus } from '../trips/trips.service.js';
import { type ISosEvent, SosEventModel, type SosTrigger } from './sosEvents.model.js';

/** The position sent with an SOS is as old as the press, so it must not look newer than that. */
function pressTime(pressedAt?: string): Date {
  const now = new Date();
  const pressed = pressedAt ? new Date(pressedAt) : now;
  return pressed < now ? pressed : now;
}

/**
 * Records an SOS and alerts the circle. With `showAs`, the duress PIN was used: the traveller
 * keeps seeing that status while the trip is in SOS for everyone else.
 */
export async function triggerSos(
  userId: string,
  tripId: string,
  input: {
    sosId: string;
    triggeredBy: SosTrigger;
    location?: { lat: number; lng: number };
    pressedAt?: string;
  },
  opts: { showAs?: ShownStatus } = {},
) {
  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }

  // Record first: the SOS is on file even if everything after this fails.
  let sosEvent: ISosEvent | null = await SosEventModel.findOne({ sosId: input.sosId });
  let created = false;
  if (!sosEvent) {
    try {
      sosEvent = await SosEventModel.create({
        sosId: input.sosId,
        tripId: trip._id,
        triggeredBy: input.triggeredBy,
        location: input.location ?? null,
        ts: pressTime(input.pressedAt),
      });
      created = true;
    } catch (err) {
      if ((err as { code?: number })?.code !== 11000) throw err;
      sosEvent = await SosEventModel.findOne({ sosId: input.sosId });
    }
  }
  if (!sosEvent) {
    throw new AppError(500, 'SOS_NOT_RECORDED', 'Could not record the SOS. Please try again.');
  }
  if (String(sosEvent.tripId) !== String(trip._id)) {
    throw new AppError(409, 'SOS_ID_IN_USE', 'This SOS id belongs to another trip.');
  }

  // Replaying a delivered SOS after the all-clear (or after it was stopped) must not reopen links,
  // put the trip back into SOS or alert again.
  if (!created && (sosEvent.stoppedAt || !OPEN_STATUSES.includes(trip.status))) {
    return { trip, sosEvent, deduplicated: true };
  }

  // Everything below is idempotent, so it also runs on a retry. If the first attempt
  // recorded the SOS but the server died before alerting, the client's retry still
  // gets the circle notified (the alert idempotency key prevents duplicates).
  const duress = opts.showAs
    ? {
        at: trip.duress?.at ?? new Date(),
        shownStatus: opts.showAs,
        // Keep what the traveller was shown when the SOS widened the trip.
        ...(trip.duress?.shownCircleIds ? { shownCircleIds: trip.duress.shownCircleIds } : {}),
      }
    : null;
  let currentTrip: ITrip = trip;
  if (trip.status === 'active' || trip.status === 'checkin_due' || trip.status === 'alert') {
    try {
      const res = await transitionTripStatus({
        tripId,
        userId,
        from: ['active', 'checkin_due', 'alert'],
        to: 'sos',
        // Same write as the status, so the traveller is never shown the SOS in between.
        ...(duress ? { set: { duress } } : {}),
      });
      currentTrip = res.trip;
    } catch (err) {
      // Another request already moved the trip (for example a parallel SOS retry).
      if (!isTransitionConflict(err)) throw err;
      currentTrip = (await TripModel.findById(tripId)) ?? trip;
    }
  }
  if (currentTrip.status === 'sos' && duress && currentTrip.duress?.shownStatus !== duress.shownStatus) {
    currentTrip = await setDuress(currentTrip, duress);
  } else if (created && !duress && currentTrip.duress && isShownOpen(currentTrip)) {
    // The traveller pressed SOS in the open, so there is nothing left to hide.
    currentTrip = await setDuress(currentTrip, null);
  }

  // SOS reaches everyone: every circle the traveller is in, each person with their own link.
  // Before any alert, so the alerts already go to all of them.
  currentTrip = (await widenToAllCircles(tripId)) ?? currentTrip;

  await cancelTimersForTrip(tripId, [
    'eta_due',
    'checkin_reprompt',
    'checkin_buddy',
    'checkin_alert',
    'alert_repeat',
  ]);

  const alert = { tripId: String(trip._id), reason: 'sos' as const, windowKey: `sos-${sosEvent.sosId}` };
  // When even this cannot be saved, alert anyway and let the phone send the SOS again.
  const notSaved = await backUpSosAlert(alert).then(() => null, (err: unknown) => ({ err }));

  if (created) {
    eventBus.emit('sos.triggered', {
      tripId: String(trip._id),
      sosId: sosEvent.sosId,
      triggeredBy: sosEvent.triggeredBy,
      location: sosEvent.location ?? undefined,
      ts: sosEvent.ts,
    });
  }

  eventBus.emit('alert.requested', alert);
  if (notSaved) throw notSaved.err;

  return { trip: currentTrip, sosEvent, deduplicated: !created };
}

async function setDuress(trip: ITrip, duress: ITrip['duress']): Promise<ITrip> {
  const updated = await TripModel.findOneAndUpdate({ _id: trip._id, status: 'sos' }, { $set: { duress } }, { new: true });
  if (!updated) return trip;
  emitStatus(updated);
  return updated;
}

const EMERGENCY_TRIP_MS = 2 * 60 * 60 * 1000;

/**
 * SOS pressed on a trip screen. A trip the traveller sees as ended must not get the alerts:
 * the SOS opens an emergency trip instead, with the same sosId. A retry of an SOS that was
 * recorded while the trip was open stays on that trip.
 */
export async function triggerTripSos(
  userId: string,
  tripId: string,
  input: { sosId: string; triggeredBy: SosTrigger; location?: { lat: number; lng: number }; pressedAt?: string },
) {
  const trip = mongoose.Types.ObjectId.isValid(tripId) ? await TripModel.findOne({ _id: tripId, userId }) : null;
  if (!trip) throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  const recordedHere = await SosEventModel.exists({ sosId: input.sosId, tripId: trip._id });
  if (!recordedHere && !isShownOpen(trip)) return triggerEmergencySos(userId, input);
  return triggerSos(userId, tripId, input);
}

/**
 * SOS pressed with no trip running. Uses the open trip if there is one; otherwise opens an
 * emergency trip shared with every circle the user is in, so everyone gets their live link with
 * the SOS. Idempotent on sosId: a retry never opens a second trip.
 */
export async function triggerEmergencySos(
  userId: string,
  input: { sosId: string; triggeredBy: SosTrigger; location?: { lat: number; lng: number }; pressedAt?: string },
  opts: { hidden?: boolean } = {},
) {
  // /me/sos may have originally used an ordinary trip, which has no emergencySosId.
  const recorded = await SosEventModel.findOne({ sosId: input.sosId }).select('tripId');
  if (recorded) {
    const original = await TripModel.findOne({ _id: recorded.tripId, userId });
    if (!original) throw new AppError(409, 'SOS_ID_IN_USE', 'This SOS id belongs to another trip.');
    return triggerSos(userId, String(original._id), input, opts.hidden ? { showAs: shownStatus(original) } : {});
  }
  let trip: ITrip | null =
    (await TripModel.findOne({ userId, emergencySosId: input.sosId })) ??
    (await TripModel.findOne({ userId, ...SHOWN_OPEN }).sort({ startedAt: -1 }));

  if (!trip) {
    const loc = input.location;
    try {
      // startTrip answers NO_CONTACTS when none of the circles has anyone else in it.
      ({ trip } = await startTrip(
        userId,
        {
          circleIds: (await circleIdsOf(userId)).map(String),
          origin: loc,
          destination: loc
            ? { ...loc, label: 'SOS location' }
            : { lat: 0, lng: 0, label: 'Location not shared yet' },
          expectedArrival: new Date(Date.now() + EMERGENCY_TRIP_MS).toISOString(),
        },
        {
          emergencySosId: input.sosId,
          ...(opts.hidden ? { duress: { at: new Date(), shownStatus: 'hidden' } } : {}),
        },
      ));
    } catch (err) {
      // A parallel retry created it first.
      if ((err as { code?: number })?.code !== 11000) throw err;
      trip = await TripModel.findOne({ userId, emergencySosId: input.sosId });
      // A different SOS or a normal trip can also win the single-trip index.
      trip ??= await TripModel.findOne({ userId, ...SHOWN_OPEN });
      if (!trip) throw err;
    }
  }

  return triggerSos(userId, String(trip!._id), input, opts.hidden ? { showAs: shownStatus(trip!) } : {});
}

/**
 * Cancels an SOS that is still counting down on the phone. The safe PIN cancels it, so nothing
 * is sent. The duress PIN gets the same answer while the SOS goes out silently. A wrong PIN
 * throws and the countdown goes on.
 */
export async function cancelSos(
  userId: string,
  input: { sosId: string; pin?: string; location?: { lat: number; lng: number } },
): Promise<{ cancelled: true }> {
  if ((await requirePin(userId, input.pin)) === 'duress') {
    try {
      await triggerEmergencySos(
        userId,
        { sosId: input.sosId, triggeredBy: 'quiet', location: input.location },
        { hidden: true },
      );
    } catch (err) {
      // An error here would tell whoever is watching that this was not a normal cancel.
      if (!(err instanceof AppError && err.code === 'NO_CONTACTS')) throw err;
      logger.warn({ userId }, 'Silent SOS had nobody to alert');
    }
  }
  return { cancelled: true };
}

/**
 * Stops an SOS that went out during a normal trip, and keeps the trip going. Pressed by mistake
 * is the usual case, so the traveller should not have to end the trip and start it again.
 *
 * - Safe PIN: the trip goes back to active, the circle hears that the SOS was stopped, and the
 *   ETA check-in is armed again (at once if the ETA has passed).
 * - Duress PIN: same answer, but the trip stays in SOS for the circle, who are alerted silently.
 * - Wrong PIN: throws, and counts toward the lockout.
 *
 * An SOS-only emergency trip has nothing to go back to, so it is ended with the PIN instead
 * (POST /trips/:id/arrive). Idempotent on stopId: a retry gets the same answer.
 */
export async function stopTripSos(
  userId: string,
  tripId: string,
  input: { stopId: string; pin?: string; location?: { lat: number; lng: number } },
): Promise<{ trip: ITrip }> {
  const trip = await getTrip(userId, tripId);
  const pin = await requirePin(userId, input.pin);

  // A fixed id per stop: a retry after a lost answer alerts the circle once, and still looks
  // like a stop that worked.
  const duressSosId = `duress-stop-${input.stopId}`;
  const duressBefore = await SosEventModel.exists({ sosId: duressSosId, tripId: trip._id });
  if (!duressBefore) {
    if (trip.sosStopId === input.stopId) return { trip };
    if (trip.emergencySosId || shownStatus(trip) !== 'sos') {
      throw new AppError(409, 'SOS_NOT_ACTIVE', 'There is no SOS to stop on this trip.');
    }
  }

  if (pin === 'duress' || duressBefore) {
    const sos = await triggerSos(
      userId,
      tripId,
      { sosId: duressSosId, triggeredBy: 'quiet', location: input.location },
      { showAs: 'active' },
    );
    return { trip: sos.trip };
  }

  // Before the trip resumes, so a replay arriving in between cannot slip through.
  await SosEventModel.updateMany({ tripId: trip._id, stoppedAt: null }, { $set: { stoppedAt: new Date() } });

  const { trip: resumed } = await transitionTripStatus({
    tripId,
    userId,
    from: ['sos'],
    to: 'active',
    extraFilter: { emergencySosId: null },
    set: { duress: null, sosReminderAt: null, sosStopId: input.stopId, activeCheckinId: null },
  });

  // "On the way" answered this SOS. The next one must not look answered, and must be able to say it again.
  await Promise.all([
    ResponderAckModel.deleteMany({ tripId: resumed._id }),
    NotificationModel.deleteMany({ tripId: resumed._id, kind: { $in: ['on_the_way', 'contact_checking', 'contact_reached'] } }),
  ]);

  // The SOS cancelled the ETA timer. Without it a late traveller would never be checked on.
  const eta = resumed.expectedArrival;
  const dueAt = new Date(Math.max(eta.getTime(), Date.now()));
  await cancelTimersForTrip(tripId, ['eta_due']);
  await scheduleTimer('eta_due', tripId, dueAt, { eta: eta.getTime() });

  // The one "SOS still open" reminder ends the stale checks, so the resumed trip starts its own.
  await cancelTimersForTrip(tripId, ['trip_stale']);
  await scheduleTimer('trip_stale', tripId, new Date(Date.now() + STALE_AFTER_MS));

  // Everyone who got the SOS must hear it was stopped, so they are named before the trip narrows.
  const circleIds = resumed.circleIds.map(String);
  disconnectShareLinks(await narrowToPickedCircles(tripId));
  eventBus.emit('sos.stopped', { tripId: String(resumed._id), stopId: input.stopId, circleIds });
  return { trip: (await TripModel.findById(tripId)) ?? resumed };
}
