import { isDemoEmail } from '../../lib/demo.js';
import { newUuid } from '../../lib/ids.js';
import { logger } from '../../lib/logger.js';
import { UserModel } from '../auth/auth.model.js';
import { recordLocations } from '../locations/locations.service.js';
import { TripModel, type TripStatus } from '../trips/trips.model.js';

type LatLng = { lat: number; lng: number };
export type MoverMode = 'route' | 'off_route';

const OPEN_STATUSES: TripStatus[] = ['active', 'checkin_due', 'alert', 'sos'];

/** Tests lower tickMs or drive ticks by hand through advanceDemoTrip. */
export const DEMO_MOVER_CONFIG = {
  tickMs: 4000,
  /** Points from origin to destination. */
  steps: 60,
  /** Ticks an off-route trip keeps drifting before it holds still. */
  maxDriftSteps: 15,
  /** Degrees of longitude added per drift tick (about 110 m). */
  driftPerStep: 0.001,
};

interface MoverState {
  userId: string;
  from: LatLng;
  to: LatLng;
  step: number;
  mode: MoverMode;
  last: LatLng;
  driftSteps: number;
  busy: boolean;
  handle: NodeJS.Timeout;
}

const movers = new Map<string, MoverState>();

function along(from: LatLng, to: LatLng, t: number): LatLng {
  return { lat: from.lat + (to.lat - from.lat) * t, lng: from.lng + (to.lng - from.lng) * t };
}

/**
 * Starts moving a demo trip along the straight line from its origin to its destination.
 * Safe to call twice for the same trip: the second call only updates the mode.
 * Returns false, and does nothing, for a trip that is not an open demo trip.
 */
export async function startDemoMover(
  tripId: string,
  opts: { mode?: MoverMode; fromPoint?: LatLng } = {},
): Promise<boolean> {
  const existing = movers.get(tripId);
  if (existing) {
    if (opts.mode) existing.mode = opts.mode;
    if (opts.fromPoint) existing.last = opts.fromPoint;
    return true;
  }

  const trip = await TripModel.findById(tripId);
  if (!trip || !OPEN_STATUSES.includes(trip.status) || !trip.origin || !trip.destination) return false;
  const owner = await UserModel.findById(trip.userId).select('email');
  if (!owner || !isDemoEmail(owner.email)) return false;
  if (movers.has(tripId)) return true; // Another call won the race while we were reading.

  const from = { lat: trip.origin.lat, lng: trip.origin.lng };
  const to = { lat: trip.destination.lat, lng: trip.destination.lng };
  const start = opts.fromPoint ?? from;
  // Begin at the polyline step nearest the starting point.
  const span = Math.hypot(to.lat - from.lat, to.lng - from.lng) || 1;
  const progress = Math.hypot(start.lat - from.lat, start.lng - from.lng) / span;
  const handle = setInterval(() => void advanceDemoTrip(tripId), DEMO_MOVER_CONFIG.tickMs);
  handle.unref();
  movers.set(tripId, {
    userId: String(trip.userId),
    from,
    to,
    step: Math.min(DEMO_MOVER_CONFIG.steps, Math.round(progress * DEMO_MOVER_CONFIG.steps)),
    mode: opts.mode ?? 'route',
    last: start,
    driftSteps: 0,
    busy: false,
    handle,
  });
  return true;
}

export function stopDemoMover(tripId: string): void {
  const state = movers.get(tripId);
  if (!state) return;
  clearInterval(state.handle);
  movers.delete(tripId);
}

export function stopAllDemoMovers(): void {
  for (const id of [...movers.keys()]) stopDemoMover(id);
}

export function isDemoMoving(tripId: string): boolean {
  return movers.has(tripId);
}

function nextPoint(state: MoverState): LatLng | null {
  if (state.mode === 'off_route') {
    if (state.driftSteps >= DEMO_MOVER_CONFIG.maxDriftSteps) return null;
    state.driftSteps += 1;
    return { lat: state.last.lat, lng: state.last.lng + DEMO_MOVER_CONFIG.driftPerStep };
  }
  if (state.step >= DEMO_MOVER_CONFIG.steps) return null;
  state.step += 1;
  return along(state.from, state.to, state.step / DEMO_MOVER_CONFIG.steps);
}

/** One tick: records the next point, or stops the mover when the trip is gone, ended or done. */
export async function advanceDemoTrip(tripId: string): Promise<void> {
  const state = movers.get(tripId);
  if (!state || state.busy) return;
  state.busy = true;
  try {
    const trip = await TripModel.findById(tripId).select('status');
    if (!trip || !OPEN_STATUSES.includes(trip.status)) {
      stopDemoMover(tripId);
      return;
    }
    const point = nextPoint(state);
    if (!point) {
      stopDemoMover(tripId);
      return;
    }
    await recordLocations(state.userId, tripId, [
      { pointId: newUuid(), lat: point.lat, lng: point.lng, accuracy: 10, ts: new Date().toISOString() },
    ]);
    state.last = point;
    if (state.mode === 'route' && state.step >= DEMO_MOVER_CONFIG.steps) stopDemoMover(tripId);
  } catch (err) {
    // The trip was deleted or ended between the read and the write; stop quietly but say why.
    logger.warn({ err, tripId }, 'Demo mover stopped');
    stopDemoMover(tripId);
  } finally {
    state.busy = false;
  }
}
