import { eventBus } from './eventBus.js';
import { registerCheckinAgent } from './checkinAgent.js';
import { registerDispatcherAgent } from './dispatcherAgent.js';
import { registerRiskAgent, setExpectedCellsResolver } from './riskAgent.js';
import { registerTimerHandler } from '../timers/worker.js';
import { getExpectedCellsForTrip, recordTripRouteProfile } from '../modules/routes/routes.service.js';
import { expireTrip } from '../modules/trips/trips.service.js';

let registered = false;

export function registerAgents(): void {
  if (registered) return;
  registered = true;

  setExpectedCellsResolver(getExpectedCellsForTrip);
  registerRiskAgent();
  registerCheckinAgent();
  registerDispatcherAgent();

  eventBus.on('trip.arrived', (payload) => {
    void recordTripRouteProfile(payload.tripId);
  });

  registerTimerHandler('trip_expire', async (timer) => {
    await expireTrip(String(timer.tripId));
  });
}

export function resetAgentRegistration(): void {
  registered = false;
}
