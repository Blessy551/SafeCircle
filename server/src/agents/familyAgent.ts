import {
  notifyContactRemoved,
  notifyCircleChange,
  notifyCircleInvite,
  notifyContactResponse,
  notifyFamilyOfResponse,
  notifyFollowers,
} from '../modules/family/family.service.js';
import { sendNewestPosition } from '../modules/locations/locations.service.js';
import { eventBus } from './eventBus.js';

/** Turns trip and circle events into in-app notices for everyone who follows the traveller. */
export function registerFamilyAgent(): void {
  eventBus.on('trip.started', (p) => notifyFollowers(p.tripId, 'trip_started'));
  eventBus.on('sos.triggered', (p) => notifyFollowers(p.tripId, 'sos'));
  eventBus.on('sos.triggered', (p) => sendNewestPosition(p.tripId));
  eventBus.on('checkin.missed', (p) => notifyFollowers(p.tripId, 'missed_checkin'));
  eventBus.on('trip.arrived', (p) => notifyFollowers(p.tripId, 'arrived'));
  eventBus.on('share.acknowledged', (p) => notifyContactResponse(p.tripId, p.contactId, p.contactName, p.kind));
  // A follower in the app says they are helping: the traveller and the rest of the family hear it.
  eventBus.on('follower.responded', async (p) => {
    await notifyContactResponse(p.tripId, p.responderId, p.responderName, p.kind);
    await notifyFamilyOfResponse(p.tripId, p.responderId, p.responderName, p.kind);
  });
  eventBus.on('circle.invited', (p) => notifyCircleInvite(p.circleId, p.inviteeId, p.inviterId));
  eventBus.on('circle.joined', (p) => notifyCircleChange(p.circleId, p.userId, 'joined'));
  eventBus.on('circle.left', (p) => notifyCircleChange(p.circleId, p.userId, 'left'));
  eventBus.on('contact.removed', (p) => notifyContactRemoved(p.ownerId, p.contactName));
}
