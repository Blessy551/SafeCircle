import { notifyContactRemoved, notifyContactResponse, notifyFollowers } from '../modules/family/family.service.js';
import { eventBus } from './eventBus.js';

/** Turns trip and circle events into in-app notices for everyone who follows the traveller. */
export function registerFamilyAgent(): void {
  eventBus.on('trip.started', (p) => notifyFollowers(p.tripId, 'trip_started'));
  eventBus.on('sos.triggered', (p) => notifyFollowers(p.tripId, 'sos'));
  eventBus.on('checkin.missed', (p) => notifyFollowers(p.tripId, 'missed_checkin'));
  eventBus.on('trip.arrived', (p) => notifyFollowers(p.tripId, 'arrived'));
  eventBus.on('share.acknowledged', (p) => notifyContactResponse(p.tripId, p.contactId, p.contactName, p.kind));
  eventBus.on('contact.removed', (p) => notifyContactRemoved(p.ownerId, p.contactName));
}
