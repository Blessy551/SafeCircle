import { notifyFollowers } from '../modules/family/family.service.js';
import { eventBus } from './eventBus.js';

/** Turns trip events into in-app notices for everyone who follows the traveller. */
export function registerFamilyAgent(): void {
  eventBus.on('trip.started', (p) => notifyFollowers(p.tripId, 'trip_started'));
  eventBus.on('sos.triggered', (p) => notifyFollowers(p.tripId, 'sos'));
  eventBus.on('checkin.missed', (p) => notifyFollowers(p.tripId, 'missed_checkin'));
  eventBus.on('trip.arrived', (p) => notifyFollowers(p.tripId, 'arrived'));
}
