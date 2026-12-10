import { haversineMeters, pointToSegmentMeters } from '../lib/geo.js';
import { encodeGeohash, geohashNeighbors } from '../lib/geohash.js';
import { RiskEventModel } from '../modules/checkins/riskEvents.model.js';
import { LocationModel, MAX_ACCURACY_METERS } from '../modules/locations/locations.model.js';
import { TripModel } from '../modules/trips/trips.model.js';
import { eventBus } from './eventBus.js';

export const RISK_CONFIG = {
  maxAccuracyMeters: MAX_ACCURACY_METERS,
  coldStartCorridorMeters: 500,
  consecutiveDeviationRequired: 2,
  longStopRadiusMeters: 30,
  longStopDurationMs: 5 * 60 * 1000,
  longStopMinDestDistanceMeters: 100,
  cooldownMs: 5 * 60 * 1000,
};

const consecutiveDeviations = new Map<string, number>();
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

async function emitRisk(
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

  const validPoints = payload.points.filter((p) => p.accuracy <= RISK_CONFIG.maxAccuracyMeters);
  if (validPoints.length === 0) return;

  const origin = trip.origin ?? { lat: validPoints[0].lat, lng: validPoints[0].lng };
  const dest = { lat: trip.destination.lat, lng: trip.destination.lng };

  let learnedCells: Set<string> | null = null;
  if (expectedCellsResolver.fn) {
    learnedCells = await expectedCellsResolver.fn(String(trip.userId), origin, dest);
  }

  for (const pt of validPoints) {
    let deviated = false;
    if (learnedCells) {
      const cell = encodeGeohash(pt.lat, pt.lng, 7);
      const neighborhood = [cell, ...geohashNeighbors(cell)];
      deviated = neighborhood.every((c) => !learnedCells!.has(c));
    } else {
      const dist = pointToSegmentMeters(pt, origin, dest);
      deviated = dist > RISK_CONFIG.coldStartCorridorMeters;
    }

    if (deviated) {
      const count = (consecutiveDeviations.get(payload.tripId) ?? 0) + 1;
      consecutiveDeviations.set(payload.tripId, count);
      if (count >= RISK_CONFIG.consecutiveDeviationRequired) {
        await emitRisk(
          payload.tripId,
          'deviation',
          { lat: pt.lat, lng: pt.lng, mode: learnedCells ? 'learned' : 'cold_start' },
          pt.ts,
        );
      }
    } else {
      consecutiveDeviations.set(payload.tripId, 0);
    }
  }

  // Long stop check: look at recent valid points for this trip
  const latest = validPoints[validPoints.length - 1];
  const distToDest = haversineMeters(latest, dest);
  if (distToDest > RISK_CONFIG.longStopMinDestDistanceMeters) {
    const windowStart = new Date(latest.ts.getTime() - RISK_CONFIG.longStopDurationMs);
    const history = await LocationModel.find({
      tripId: trip._id,
      accuracy: { $lte: RISK_CONFIG.maxAccuracyMeters },
      ts: { $lte: latest.ts },
    })
      .sort({ ts: -1 })
      .limit(100);

    const olderPoint = history.find((h) => h.ts <= windowStart);
    if (olderPoint) {
      const windowPoints = history.filter((h) => h.ts >= olderPoint.ts);
      const allWithinRadius =
        windowPoints.length >= 2 &&
        windowPoints.every(
          (p) => haversineMeters(p, latest) <= RISK_CONFIG.longStopRadiusMeters,
        );
      if (allWithinRadius) {
        await emitRisk(
          payload.tripId,
          'long_stop',
          { lat: latest.lat, lng: latest.lng, radiusMeters: RISK_CONFIG.longStopRadiusMeters },
          latest.ts,
        );
      }
    }
  }
}

export function registerRiskAgent(): void {
  eventBus.on('location.received', (payload) => evaluateLocations(payload));
}
