import { encodeGeohash, geohashNeighbors } from '../../lib/geohash.js';
import { LocationModel } from '../locations/locations.model.js';
import { TripModel } from '../trips/trips.model.js';
import { RouteProfileModel } from './routes.model.js';

export const UNUSUAL_HOUR_CHECKIN_MS = 60 * 1000;

export async function recordTripRouteProfile(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId);
  // A route needs two ends to be learned.
  if (!trip || !trip.destination || trip.emergencySosId || trip.status !== 'arrived') return;

  const locations = await LocationModel.find({ tripId: trip._id }).sort({ ts: 1 });
  const origin = trip.origin ?? (locations[0] ? { lat: locations[0].lat, lng: locations[0].lng } : null);
  if (!origin) return;

  const originCell = encodeGeohash(origin.lat, origin.lng, 7);
  const destCell = encodeGeohash(trip.destination.lat, trip.destination.lng, 7);

  const visitedCells = new Set<string>([originCell, destCell]);
  for (const loc of locations) {
    if (loc.accuracy <= 100) {
      visitedCells.add(encodeGeohash(loc.lat, loc.lng, 7));
    }
  }

  const hourBucket = String(trip.startedAt.getUTCHours());
  const incUpdate: Record<string, number> = {
    tripCount: 1,
    [`hourBuckets.${hourBucket}`]: 1,
  };
  for (const cell of visitedCells) {
    incUpdate[`cells.${cell}`] = 1;
  }

  await RouteProfileModel.findOneAndUpdate(
    { userId: trip.userId, originCell, destCell },
    { $inc: incUpdate },
    { upsert: true, new: true },
  );
}

export async function getExpectedCellsForTrip(
  userId: string,
  origin: { lat: number; lng: number },
  dest: { lat: number; lng: number },
): Promise<Set<string> | null> {
  const originCell = encodeGeohash(origin.lat, origin.lng, 7);
  const destCell = encodeGeohash(dest.lat, dest.lng, 7);

  const profile = await RouteProfileModel.findOne({ userId, originCell, destCell });
  if (!profile || profile.tripCount < 3) {
    return null;
  }

  const expected = new Set<string>();
  const cells = profile.cells ?? {};
  for (const [cell, count] of Object.entries(cells)) {
    if (count >= 2) {
      expected.add(cell);
      for (const neighbor of geohashNeighbors(cell)) {
        expected.add(neighbor);
      }
    }
  }

  return expected.size > 0 ? expected : null;
}

export async function isUnusualHourForRoute(
  userId: string,
  origin: { lat: number; lng: number },
  dest: { lat: number; lng: number },
  startedAt: Date,
): Promise<boolean> {
  const originCell = encodeGeohash(origin.lat, origin.lng, 7);
  const destCell = encodeGeohash(dest.lat, dest.lng, 7);

  const profile = await RouteProfileModel.findOne({ userId, originCell, destCell });
  if (!profile || profile.tripCount < 3) {
    return false;
  }

  const hour = String(startedAt.getUTCHours());
  const count = profile.hourBuckets?.[hour] ?? 0;
  return count === 0;
}

export async function listRouteProfiles(userId: string) {
  return RouteProfileModel.find({ userId }).sort({ tripCount: -1 });
}

export async function deleteRouteProfiles(userId: string): Promise<number> {
  const res = await RouteProfileModel.deleteMany({ userId });
  return res.deletedCount ?? 0;
}
