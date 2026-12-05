import { eventBus } from './eventBus.js';
import { registerCheckinAgent } from './checkinAgent.js';
import { registerDispatcherAgent } from './dispatcherAgent.js';
import { registerFamilyAgent } from './familyAgent.js';
import { registerRiskAgent, setExpectedCellsResolver } from './riskAgent.js';
import { registerTimerHandler } from '../timers/worker.js';
import { getExpectedCellsForTrip, recordTripRouteProfile } from '../modules/routes/routes.service.js';
import { expireTrip, isTransitionConflict } from '../modules/trips/trips.service.js';

let registered = false;

export function registerAgents(): void {
  if (registered) return;
  registered = true;

  setExpectedCellsResolver(getExpectedCellsForTrip);
  registerRiskAgent();
  registerCheckinAgent();
  registerDispatcherAgent();
  registerFamilyAgent();

  eventBus.on('trip.arrived', (payload) => recordTripRouteProfile(payload.tripId));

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
