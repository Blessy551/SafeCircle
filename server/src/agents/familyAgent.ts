import {
  notifyCheckinDue,
  notifyCircleChange,
  notifyCircleInvite,
  notifyContactResponse,
  notifyFamilyOfResponse,
  notifyFollowers,
  notifyMemberRemoved,
  notifyMissedOwnCheckin,
  notifySosStillOpen,
  notifyTripUnfollowed,
} from '../modules/family/family.service.js';
import { sendNewestPosition } from '../modules/locations/locations.service.js';
import { CircleModel } from '../modules/circles/circles.model.js';
import { dropCircleFromTrips, revokeLostAccess } from '../modules/trips/followers.service.js';
import { disconnectShareLinks } from '../realtime/socket.js';
import { eventBus } from './eventBus.js';

/** Someone lost access to a circle: their links on open trips stop working, live sockets too. */
async function revoke(change: { userIds?: string[]; emailOnlyIds?: string[] }): Promise<void> {
  disconnectShareLinks(await revokeLostAccess(change));
}

/** The traveller is out of the circle, so it stops following their open trip. */
async function unfollow(circleId: string, travellerId: string): Promise<void> {
  const { trips, revokedLinkIds } = await dropCircleFromTrips(circleId, travellerId);
  disconnectShareLinks(revokedLinkIds);
  // Gone when the last person left; then nobody was following through it.
  const circle = await CircleModel.findById(circleId).select('name');
  if (circle) await notifyTripUnfollowed(trips, circle.name);
}

/** Turns trip and circle events into in-app notices for everyone who follows the traveller. */
export function registerFamilyAgent(): void {
  eventBus.on('trip.started', (p) => notifyFollowers(p.tripId, 'trip_started'));
  eventBus.on('sos.triggered', (p) => notifyFollowers(p.tripId, 'sos'));
  eventBus.on('sos.triggered', (p) => sendNewestPosition(p.tripId));
  eventBus.on('checkin.requested', (p) => notifyCheckinDue(p.tripId));
  eventBus.on('checkin.buddy_due', (p) => notifyFollowers(p.tripId, 'buddy_nudge', p.buddyUserId));
  eventBus.on('checkin.missed', (p) => notifyFollowers(p.tripId, 'missed_checkin'));
  eventBus.on('checkin.missed', (p) => notifyMissedOwnCheckin(p.tripId));
  eventBus.on('trip.arrived', (p) => notifyFollowers(p.tripId, 'arrived'));
  eventBus.on('sos.stopped', (p) => notifyFollowers(p.tripId, 'sos_stopped', undefined, p.circleIds));
  eventBus.on('share.acknowledged', (p) => notifyContactResponse(p.tripId, p.contactId, p.contactName, p.kind));
  // A follower in the app says they are helping: the traveller and the rest of the family hear it.
  eventBus.on('follower.responded', async (p) => {
    await notifyContactResponse(p.tripId, p.responderId, p.responderName, p.kind);
    await notifyFamilyOfResponse(p.tripId, p.responderId, p.responderName, p.kind);
  });
  eventBus.on('circle.invited', (p) => notifyCircleInvite(p.circleId, p.inviteeId, p.inviterId));
  eventBus.on('circle.joined', (p) => notifyCircleChange(p.circleId, p.userId, 'joined'));
  eventBus.on('circle.left', (p) => notifyCircleChange(p.circleId, p.userId, 'left'));
  eventBus.on('circle.member_removed', (p) => notifyMemberRemoved(p.circleId, p.userId));
  eventBus.on('circle.member_removed', (p) => revoke({ userIds: [p.userId] }));
  eventBus.on('circle.left', (p) => revoke({ userIds: [p.userId] }));
  eventBus.on('circle.left', (p) => unfollow(p.circleId, p.userId));
  eventBus.on('circle.member_removed', (p) => unfollow(p.circleId, p.userId));
  eventBus.on('circle.email_only_removed', (p) => revoke({ emailOnlyIds: [p.entryId] }));
  eventBus.on('circle.deleted', (p) => revoke({ userIds: p.memberIds, emailOnlyIds: p.emailOnlyIds }));
  eventBus.on('circle.deleted', async (p) => {
    const { trips, revokedLinkIds } = await dropCircleFromTrips(p.circleId);
    disconnectShareLinks(revokedLinkIds);
    await notifyTripUnfollowed(trips, p.name, p.deletedBy);
  });
  eventBus.on('sos.still_open', (p) => notifySosStillOpen(p.tripId));
}
