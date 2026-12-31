import { eventBus } from './eventBus.js';
import { registerCheckinAgent } from './checkinAgent.js';
import { registerDispatcherAgent } from './dispatcherAgent.js';
import { registerFamilyAgent } from './familyAgent.js';
import { registerRiskAgent, setExpectedCellsResolver } from './riskAgent.js';
import { registerStallAgent } from './stallAgent.js';
import { registerTimerHandler } from '../timers/worker.js';
import { getExpectedCellsForTrip, recordTripRouteProfile } from '../modules/routes/routes.service.js';
import { checkStaleTrip, expireTrip, isTransitionConflict } from '../modules/trips/trips.service.js';
import { stopDemoMover } from '../modules/demo/demo.mover.js';

let registered = false;

export function registerAgents(): void {
  if (registered) return;
  registered = true;

  setExpectedCellsResolver(getExpectedCellsForTrip);
  registerRiskAgent();
  registerStallAgent();
  registerCheckinAgent();
  registerDispatcherAgent();
  registerFamilyAgent();

  eventBus.on('trip.arrived', (payload) => recordTripRouteProfile(payload.tripId));
  eventBus.on('trip.ended', (payload) => stopDemoMover(payload.tripId));

  registerTimerHandler('trip_stale', (timer) => checkStaleTrip(String(timer.tripId)));

  registerTimerHandler('trip_expire', async (timer) => {
    try {
      await expireTrip(String(timer.tripId));
    } catch (err) {
      // Only an active trip expires; one already escalated or ended is left as is.
      if (isTransitionConflict(err)) return;
      throw err;
    }
  });
}

export function resetAgentRegistration(): void {
  registered = false;
}
