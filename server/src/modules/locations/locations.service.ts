import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { emitToTrip } from '../../realtime/socket.js';
import { type ITrip, OPEN_STATUSES, TripModel } from '../trips/trips.model.js';
import { keepLinksAlive } from '../trips/trips.service.js';
import { type ILocationPoint, LocationModel } from './locations.model.js';
import { newestPoint } from './positions.service.js';

export interface LocationPointInput {
  pointId: string;
  lat: number;
  lng: number;
  accuracy: number;
  ts: string;
}

/** Takes the trip, because under duress the traveller must not get these. */
function emitPosition(trip: ITrip, point: ILocationPoint): void {
  emitToTrip(trip, 'location', {
    lat: point.lat,
    lng: point.lng,
    accuracy: point.accuracy,
    ts: point.ts.toISOString(),
  });
}

/** An SOS brings back rough points that were left out, so followers get the newest one now. */
export async function sendNewestPosition(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId);
  const newest = trip && (await newestPoint(trip));
  if (trip && newest) emitPosition(trip, newest);
}

/**
 * A phone whose clock runs ahead would send points from the future, and the position followers see
 * would not move until that time came. The whole batch moves back, so its points stay in order.
 */
function inThePast(points: LocationPointInput[]): LocationPointInput[] {
  const ahead = Math.max(...points.map((p) => Date.parse(p.ts))) - Date.now();
  if (ahead <= 0) return [...points];
  return points.map((p) => ({ ...p, ts: new Date(Date.parse(p.ts) - ahead).toISOString() }));
}

export async function recordLocations(
  userId: string,
  tripId: string,
  points: LocationPointInput[],
): Promise<{ inserted: number; total: number }> {
  if (!mongoose.Types.ObjectId.isValid(tripId)) {
    throw new AppError(400, 'INVALID_ID', 'Invalid trip id.');
  }

  const trip = await TripModel.findOne({ _id: tripId, userId });
  if (!trip) {
    throw new AppError(404, 'TRIP_NOT_FOUND', 'Trip not found.');
  }
  if (trip.status === 'arrived' || trip.status === 'cancelled' || trip.status === 'expired') {
    throw new AppError(409, 'TRIP_ENDED', 'Cannot add locations after a trip has ended.');
  }

  const sorted = inThePast(points).sort((a, b) => Date.parse(a.ts) - Date.parse(b.ts));

  const ops = sorted.map((p) => ({
    updateOne: {
      filter: { tripId: trip._id, pointId: p.pointId },
      update: {
        $setOnInsert: {
          tripId: trip._id,
          pointId: p.pointId,
          lat: p.lat,
          lng: p.lng,
          accuracy: p.accuracy,
          ts: new Date(p.ts),
          deleteAt: null,
        },
      },
      upsert: true,
    },
  }));

  const bulkResult = await LocationModel.bulkWrite(ops, { ordered: false });
  const inserted = bulkResult.upsertedCount ?? 0;

  if (!trip.origin && sorted.length > 0) {
    await TripModel.updateOne(
      { _id: trip._id, origin: null, status: { $in: OPEN_STATUSES } },
      { $set: { origin: { lat: sorted[0].lat, lng: sorted[0].lng } } },
    );
  }

  if (inserted > 0) {
    // A retry may mix already stored points and new ones. Only the actual inserts
    // qualify as new evidence for a deviation.
    const added = sorted.filter((_, i) => Object.hasOwn(bulkResult.upsertedIds, i));
    // New points: the trip is not stale, and its links stay valid for another 12 h.
    await TripModel.updateOne(
      { _id: trip._id, status: { $in: OPEN_STATUSES } },
      { $max: { lastActivityAt: new Date(), lastContactAt: new Date() } },
    );
    const current = await keepLinksAlive(String(trip._id));
    if (!current) return { inserted, total: sorted.length };

    // A batch that was stuck offline can be older than what followers already see.
    const newest = await newestPoint(current);
    if (newest && added.some((p) => p.pointId === newest.pointId)) emitPosition(current, newest);

    eventBus.emit('location.received', {
      tripId: String(trip._id),
      points: added.map((p) => ({
        pointId: p.pointId,
        lat: p.lat,
        lng: p.lng,
        accuracy: p.accuracy,
        ts: new Date(p.ts),
      })),
    });
  }

  return { inserted, total: sorted.length };
}
