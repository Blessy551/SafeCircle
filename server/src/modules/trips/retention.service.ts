import { logger } from '../../lib/logger.js';
import { OPEN_STATUSES, TripModel } from './trips.model.js';
import { deleteTrip } from './trips.service.js';

/** Ended trips, with their check-ins, SOS events, alerts and links, are kept this long. */
export const TRIP_RETENTION_DAYS = 90;
const DAY_MS = 24 * 60 * 60 * 1000;

/**
 * Deletes every trip that ended more than 90 days before [now], with everything tied to it.
 * Open trips are never touched. Trips from before endedAt was recorded fall back to updatedAt.
 * Returns how many trips were deleted.
 */
export async function purgeExpiredTrips(now: Date = new Date()): Promise<number> {
  const cutoff = new Date(now.getTime() - TRIP_RETENTION_DAYS * DAY_MS);
  const old = await TripModel.find({
    status: { $nin: OPEN_STATUSES },
    $or: [{ endedAt: { $lte: cutoff } }, { endedAt: null, updatedAt: { $lte: cutoff } }],
  }).select('_id userId');
  let deleted = 0;
  for (const trip of old) {
    try {
      await deleteTrip(String(trip.userId), String(trip._id));
      deleted++;
    } catch (err) {
      // One bad trip must not stop the rest; the next run tries it again.
      logger.error({ err, tripId: String(trip._id) }, 'Could not delete an expired trip');
    }
  }
  return deleted;
}

let handle: NodeJS.Timeout | null = null;

/** Runs the purge once shortly after start, then every 24 hours. */
export function startRetentionJob(): void {
  if (handle) return;
  const run = async () => {
    try {
      const deleted = await purgeExpiredTrips();
      if (deleted > 0) logger.info({ deleted }, 'Deleted trips past the 90-day retention');
    } catch (err) {
      logger.error({ err }, 'Trip retention run failed');
    }
  };
  setTimeout(() => void run(), 60 * 1000).unref();
  handle = setInterval(() => void run(), DAY_MS);
  handle.unref();
}
