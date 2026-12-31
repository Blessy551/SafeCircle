import { haversineMeters } from '../lib/geo.js';
import { encodeGeohash, geohashNeighbors } from '../lib/geohash.js';
import { RiskEventModel } from '../modules/checkins/riskEvents.model.js';
import { LocationModel, MAX_ACCURACY_METERS } from '../modules/locations/locations.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { eventBus } from './eventBus.js';

export const RISK_CONFIG = {
  maxAccuracyMeters: MAX_ACCURACY_METERS,
  // With no learned route, a point is off the way when going through it would make the trip this
  // much longer than the straight line. Roads turn, so distance from the line itself says little.
  coldStartDetourFactor: 1.5,
  coldStartMinDetourMeters: 1000,
  consecutiveDeviationRequired: 2,
  longStopRadiusMeters: 30,
  longStopDurationMs: 15 * 60 * 1000,
  longStopMinDestDistanceMeters: 100,
  cooldownMs: 30 * 60 * 1000,
};

const consecutiveDeviations = new Map<string, { count: number; time: number }>();
const expectedCellsResolver: {
  fn: ((userId: string, origin: { lat: number; lng: number }, dest: { lat: number; lng: number }) => Promise<Set<string> | null>) | null;
} = { fn: null };

export function setExpectedCellsResolver(
  fn: (
    userId: string,
    origin: { lat: number; lng: number },
    dest: { lat: number; lng: number },
  ) => Promise<Set<string> | null>,
): void {
  expectedCellsResolver.fn = fn;
}

export function resetRiskAgentState(): void {
  consecutiveDeviations.clear();
}

async function isOnCooldown(tripId: string, type: 'deviation' | 'long_stop', now: Date): Promise<boolean> {
  const cutoff = new Date(now.getTime() - RISK_CONFIG.cooldownMs);
  const recent = await RiskEventModel.findOne({
    tripId,
    type,
    detectedAt: { $gte: cutoff },
  });
  return Boolean(recent);
}

export async function emitRisk(
  tripId: string,
  type: 'deviation' | 'long_stop',
  details: Record<string, unknown>,
  now: Date,
): Promise<void> {
  if (await isOnCooldown(tripId, type, now)) return;

  await RiskEventModel.create({
    tripId,
    type,
    detectedAt: now,
    details,
  });

  eventBus.emit('risk.detected', {
    tripId,
    type,
    details,
    detectedAt: now,
  });
}

export async function evaluateLocations(payload: {
  tripId: string;
  points: Array<{
    pointId: string;
    lat: number;
    lng: number;
    accuracy: number;
    ts: Date;
  }>;
}): Promise<void> {
  const trip = await TripModel.findById(payload.tripId);
  if (!trip || trip.status !== 'active') return;
  // Without a destination there is no way to be off. A stop is found by the stall timer.
  if (!trip.destination) return;

  const validPoints = payload.points.filter((p) => p.accuracy <= RISK_CONFIG.maxAccuracyMeters);
  if (validPoints.length === 0) return;

  const origin = trip.origin ?? { lat: validPoints[0].lat, lng: validPoints[0].lng };
  const dest = { lat: trip.destination.lat, lng: trip.destination.lng };

  const straight = haversineMeters(origin, dest);
  const maxViaPoint = Math.max(
    straight * RISK_CONFIG.coldStartDetourFactor,
    straight + RISK_CONFIG.coldStartMinDetourMeters,
  );

  let learnedCells: Set<string> | null = null;
  if (expectedCellsResolver.fn) {
    learnedCells = await expectedCellsResolver.fn(String(trip.userId), origin, dest);
  }

  for (const pt of validPoints) {
    const prior = consecutiveDeviations.get(payload.tripId);
    // Offline replay and duplicate timestamps cannot establish a second consecutive fix.
    if (prior && pt.ts.getTime() <= prior.time) continue;
    let deviated = false;
    if (learnedCells) {
      const cell = encodeGeohash(pt.lat, pt.lng, 7);
      const neighborhood = [cell, ...geohashNeighbors(cell)];
      deviated = neighborhood.every((c) => !learnedCells!.has(c));
    } else {
      deviated = haversineMeters(origin, pt) + haversineMeters(pt, dest) > maxViaPoint;
    }

    if (deviated) {
      const count = (prior?.count ?? 0) + 1;
      consecutiveDeviations.set(payload.tripId, { count, time: pt.ts.getTime() });
      if (count >= RISK_CONFIG.consecutiveDeviationRequired) {
        await emitRisk(
          payload.tripId,
          'deviation',
          { mode: learnedCells ? 'learned' : 'cold_start' },
          pt.ts,
        );
      }
    } else {
      consecutiveDeviations.set(payload.tripId, { count: 0, time: pt.ts.getTime() });
    }
  }

  // Long stop check: look at recent valid points for this trip
  const latest = validPoints[validPoints.length - 1];
  if (latest.ts.getTime() < (consecutiveDeviations.get(payload.tripId)?.time ?? 0)) return;
  const distToDest = haversineMeters(latest, dest);
  if (distToDest > RISK_CONFIG.longStopMinDestDistanceMeters) {
    const windowStart = new Date(latest.ts.getTime() - RISK_CONFIG.longStopDurationMs);
    const accurate = { tripId: trip._id, accuracy: { $lte: RISK_CONFIG.maxAccuracyMeters } };
    const olderPoint = await LocationModel.findOne({ ...accurate, ts: { $lte: windowStart } }).sort({ ts: -1 });
    // Most points are on the move; only a stopped traveller needs the whole window read.
    if (olderPoint && haversineMeters(olderPoint, latest) <= RISK_CONFIG.longStopRadiusMeters) {
      const windowPoints = await LocationModel.find({ ...accurate, ts: { $gte: olderPoint.ts, $lte: latest.ts } });
      const allWithinRadius =
        windowPoints.length >= 2 &&
        windowPoints.every(
          (p) => haversineMeters(p, latest) <= RISK_CONFIG.longStopRadiusMeters,
        );
      if (allWithinRadius) {
        await emitRisk(
          payload.tripId,
          'long_stop',
          { radiusMeters: RISK_CONFIG.longStopRadiusMeters },
          latest.ts,
        );
      }
    }
  }
}

export function registerRiskAgent(): void {
  eventBus.on('trip.ended', ({ tripId }) => { consecutiveDeviations.delete(tripId); });
  eventBus.on('location.received', (payload) => evaluateLocations(payload));
}
