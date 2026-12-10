import { SosEventModel } from '../sos/sosEvents.model.js';
import type { ITrip } from '../trips/trips.model.js';
import { type ILocationPoint, LocationModel, MAX_ACCURACY_METERS } from './locations.model.js';

// What the people following a trip are shown. Every point is stored; rough ones are only left out
// here. Offline points can reach us before the SOS they belong to, so dropping them on arrival
// could lose the position of someone who needs help.

const ROUTE_POINTS = 500;

/** A rough position is shown once the last good one is this much older. */
const GOOD_FIX_MAX_AGE_MS = 5 * 60 * 1000;

type TripRef = Pick<ITrip, '_id' | 'status'>;

/** In an SOS or alert every point counts, however rough. */
async function showsEveryPoint(trip: TripRef): Promise<boolean> {
  if (trip.status === 'sos' || trip.status === 'alert') return true;
  return (await SosEventModel.exists({ tripId: trip._id })) !== null;
}

/** The newest position worth showing, by the time of the fix. */
export async function newestPoint(trip: TripRef): Promise<ILocationPoint | null> {
  const newest = await LocationModel.findOne({ tripId: trip._id }).sort({ ts: -1 });
  if (!newest || newest.accuracy <= MAX_ACCURACY_METERS || (await showsEveryPoint(trip))) return newest;
  const good = await LocationModel.findOne({
    tripId: trip._id,
    accuracy: { $lte: MAX_ACCURACY_METERS },
    ts: { $gte: new Date(newest.ts.getTime() - GOOD_FIX_MAX_AGE_MS) },
  }).sort({ ts: -1 });
  return good ?? newest;
}

/** The latest part of the route, oldest point first. */
export async function recentRoute(trip: TripRef): Promise<ILocationPoint[]> {
  const rough = await showsEveryPoint(trip);
  const points = await LocationModel.find({
    tripId: trip._id,
    ...(rough ? {} : { accuracy: { $lte: MAX_ACCURACY_METERS } }),
  })
    .sort({ ts: -1 })
    .limit(ROUTE_POINTS);
  return points.reverse();
}
