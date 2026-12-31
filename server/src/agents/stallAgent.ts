import { haversineMeters } from '../lib/geo.js';
import { RiskEventModel } from '../modules/checkins/riskEvents.model.js';
import { type ILocationPoint, LocationModel } from '../modules/locations/locations.model.js';
import { type ITrip, TripModel } from '../modules/trips/trips.model.js';
import { scheduleStallCheck, STALL_AFTER_MS } from '../modules/trips/trips.service.js';
import { registerTimerHandler } from '../timers/worker.js';
import { emitRisk, RISK_CONFIG } from './riskAgent.js';

/** The app reports in every 30 seconds. After this long without it, the phone is offline. */
const OFFLINE_AFTER_MS = 2 * 60 * 1000;
const OFFLINE_RETRY_MS = 5 * 60 * 1000;

/** Rough fixes wander, so two of them count as one place when their error could explain it. */
function samePlace(a: ILocationPoint, b: ILocationPoint): boolean {
  return haversineMeters(a, b) <= Math.max(RISK_CONFIG.longStopRadiusMeters, a.accuracy, b.accuracy);
}

/** Where the traveller is and for how long. Null when no usable position is known yet. */
async function currentStop(trip: ITrip, now: number): Promise<{ at: ILocationPoint; ms: number } | null> {
  const accurate = { tripId: trip._id, accuracy: { $lte: RISK_CONFIG.maxAccuracyMeters } };
  const latest = await LocationModel.findOne(accurate).sort({ ts: -1 });
  if (!latest) return null;

  // A phone that is not moving sends no points, so silence counts as standing still. Points are
  // only compared with each other, because the phone's clock may be wrong.
  const newest = await LocationModel.findOne({ tripId: trip._id }).sort({ ts: -1 });
  const silence = Math.max(0, now - trip.lastActivityAt.getTime());
  const end = (newest ?? latest).ts.getTime() + silence;
  const from = new Date(end - STALL_AFTER_MS);
  if (latest.ts <= from) return { at: latest, ms: end - latest.ts.getTime() };

  const before = await LocationModel.findOne({ ...accurate, ts: { $lte: from } }).sort({ ts: -1 });
  const recent = await LocationModel.find({ ...accurate, ts: { $gt: from } }).sort({ ts: -1 });
  let since = latest;
  for (const point of before ? [...recent, before] : recent) {
    if (!samePlace(point, latest)) break;
    since = point;
  }
  return { at: latest, ms: end - since.ts.getTime() };
}

/** Asks "Are you safe?" after a stall, else looks again later. */
export async function checkStall(tripId: string): Promise<void> {
  const trip = await TripModel.findById(tripId);
  // Coming back to active arms a new check.
  if (!trip || trip.status !== 'active') return;
  const now = Date.now();
  const again = (ms: number) => scheduleStallCheck(tripId, new Date(now + ms));

  // Offline says nothing about moving. Followers already see that the connection is lost.
  if (now - (trip.lastContactAt?.getTime() ?? 0) > OFFLINE_AFTER_MS) return again(OFFLINE_RETRY_MS);

  const stop = await currentStop(trip, now);
  if (!stop) return again(OFFLINE_RETRY_MS);
  if (stop.ms < STALL_AFTER_MS) return again(STALL_AFTER_MS - stop.ms);
  // They are there. The arrival check-in asks about that.
  if (trip.destination && haversineMeters(stop.at, trip.destination) <= RISK_CONFIG.longStopMinDestDistanceMeters) {
    return again(STALL_AFTER_MS);
  }

  const asked = await RiskEventModel.findOne({ tripId, type: 'long_stop' }).sort({ detectedAt: -1 });
  const wait = asked ? asked.detectedAt.getTime() + RISK_CONFIG.cooldownMs - now : 0;
  if (wait > 0) return again(wait);

  await again(RISK_CONFIG.cooldownMs);
  await emitRisk(tripId, 'long_stop', { stalledMinutes: Math.floor(stop.ms / 60_000) }, new Date(now));
}

export function registerStallAgent(): void {
  registerTimerHandler('stall_check', (timer) => checkStall(String(timer.tripId)));
}
