import { AppError } from '../../lib/errors.js';
import { requirePin } from '../auth/auth.service.js';
import { triggerSos } from '../sos/sos.service.js';
import { isShownOpen, type ITrip, OPEN_STATUSES, shownStatus, TripModel } from './trips.model.js';
import { arriveTrip, cancelTrip, getTrip, isTransitionConflict } from './trips.service.js';

type EndStatus = 'arrived' | 'cancelled';

const CANCELLABLE = ['active', 'checkin_due'];

/**
 * Ends a trip for the traveller. Every way to end one goes through here, because it needs a PIN:
 *
 * - Safe PIN: the trip really ends. So does every other trip of theirs still in SOS, silent or
 *   not: only the traveller knows this PIN, and their screen may have lost track of those trips.
 * - Duress PIN: same answer, but the trip stays open in SOS and the circle is alerted silently.
 * - Wrong PIN: throws, and counts toward the lockout.
 *
 * Checks run against what the traveller sees, so both PINs succeed and fail alike. Repeating a
 * finished call returns the same trip. `ended` is for the server only and must not be sent.
 */
export async function endTripWithPin(
  userId: string,
  tripId: string,
  to: EndStatus,
  input: { pin?: string; location?: { lat: number; lng: number } },
): Promise<{ trip: ITrip; ended: boolean }> {
  const trip = await getTrip(userId, tripId);
  const pin = await requirePin(userId, input.pin);

  const shown = shownStatus(trip);
  const allowed = shown === to || (isShownOpen(trip) && (to === 'arrived' || CANCELLABLE.includes(shown)));
  if (!allowed) {
    throw new AppError(409, 'INVALID_TRIP_TRANSITION', `Cannot move trip from ${shown} to ${to}.`);
  }
  if (!OPEN_STATUSES.includes(trip.status)) return { trip, ended: true };

  if (pin === 'duress') {
    // A fixed id: a retry after a lost answer alerts the circle if the first try did not, once.
    const sos = await triggerSos(
      userId,
      tripId,
      { sosId: `duress-end-${tripId}`, triggeredBy: 'quiet', location: input.location },
      { showAs: to },
    );
    return { trip: sos.trip, ended: false };
  }

  const ended = to === 'arrived' ? await arriveTrip(userId, tripId) : await cancelTrip(userId, tripId);
  await resolveSosTrips(userId);
  return { trip: ended, ended: true };
}

/** Closes every trip of the user still in SOS. Followers otherwise keep seeing an old SOS. */
async function resolveSosTrips(userId: string) {
  const open = await TripModel.find({ userId, status: 'sos' }).select('_id');
  for (const t of open) {
    try {
      await arriveTrip(userId, String(t._id), { sosOnly: true });
    } catch (err) {
      if (!isTransitionConflict(err)) throw err;
    }
  }
}

/** Same response for either accepted PIN, including when there is no pending alert. */
export async function confirmSafety(userId: string, pin: string) {
  if ((await requirePin(userId, pin)) === 'safe') await resolveSosTrips(userId);
  return { ok: true };
}
