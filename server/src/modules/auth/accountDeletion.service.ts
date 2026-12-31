import bcrypt from 'bcrypt';
import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AlertModel } from '../../alerts/alerts.model.js';
import { AppError } from '../../lib/errors.js';
import { disconnectShareLinks } from '../../realtime/socket.js';
import { CircleInviteModel } from '../circles/circleInvites.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { DeviceTokenModel } from '../devices/devices.model.js';
import { NotificationModel } from '../family/family.model.js';
import { RouteProfileModel } from '../routes/routes.model.js';
import { ResponderAckModel } from '../share/responderAck.model.js';
import { ShareLinkModel } from '../share/share.model.js';
import { OPEN_STATUSES, TripModel } from '../trips/trips.model.js';
import { deleteTrip, isTransitionConflict, transitionTripStatus } from '../trips/trips.service.js';
import { UserModel } from './auth.model.js';
import { requirePin } from './auth.service.js';

/**
 * DELETE /me. Needs the password and, once one is set, the PIN. A wrong PIN counts toward the PIN
 * lockout. The duress PIN answers like the safe PIN and deletes nothing: someone forcing the user
 * must not be able to wipe the account that would raise the alarm.
 *
 * Deletes the user and everything tied to them. No events are emitted for the circle changes: a
 * "left the circle" notice from an account that no longer exists would only point at nothing.
 */
export async function deleteAccount(userId: string, input: { password: string; pin?: string }): Promise<void> {
  const user = await UserModel.findById(userId);
  if (!user) throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  if (!(await bcrypt.compare(input.password, user.passwordHash))) {
    throw new AppError(403, 'INVALID_PASSWORD', 'Incorrect password.');
  }
  if (user.safePinHash && (await requirePin(userId, input.pin)) === 'duress') return;

  const uid = user._id as mongoose.Types.ObjectId;
  await endOpenTrips(userId);
  const ownedCircleIds = await leaveAllCircles(uid);

  // Their own trips, with every location, check-in, SOS event, alert, link, ack and timer.
  const trips = await TripModel.find({ userId: uid }).select('_id');
  for (const trip of trips) await deleteTrip(userId, String(trip._id), { evenIfOpen: true });

  // Their access to other people's trips: links stop working at once, live views too.
  const links = await ShareLinkModel.find({ $or: [{ recipientUserId: uid }, { contactId: uid }] }).select('_id');
  await ShareLinkModel.deleteMany({ _id: { $in: links.map((l) => l._id) } });
  disconnectShareLinks(links.map((l) => String(l._id)));

  await Promise.all([
    // Responses they gave on other trips are stored under their user id.
    ResponderAckModel.deleteMany({ contactId: uid }),
    NotificationModel.deleteMany({ $or: [{ userId: uid }, { fromUserId: uid }] }),
    AlertModel.deleteMany({ userId: uid }),
    DeviceTokenModel.deleteMany({ userId: uid }),
    RouteProfileModel.deleteMany({ userId: uid }),
    CircleInviteModel.deleteMany({ $or: [{ inviterId: uid }, { inviteeId: uid }] }),
    // Hand-typed contacts from before circles were merged, in circles they owned.
    ContactModel.deleteMany({ circleId: { $in: ownedCircleIds } }),
    TripModel.updateMany({ buddyUserId: uid }, { $set: { buddyUserId: null } }),
  ]);
  await UserModel.deleteOne({ _id: uid });
}

/** An open trip ends first, so the people following it see it end like any cancelled trip. */
async function endOpenTrips(userId: string): Promise<void> {
  const open = await TripModel.find({ userId, status: { $in: OPEN_STATUSES } }).select('_id');
  for (const trip of open) {
    const tripId = String(trip._id);
    try {
      await transitionTripStatus({
        tripId,
        userId,
        from: OPEN_STATUSES,
        to: 'cancelled',
        set: { endedAt: new Date(), endedReason: 'account_deleted', duress: null },
      });
    } catch (err) {
      // Ended meanwhile by a timer: it is deleted next either way.
      if (!isTransitionConflict(err)) throw err;
    }
    eventBus.emit('trip.ended', { tripId, reason: 'account_deleted' });
  }
}

/**
 * Takes the user out of every circle. A circle they owned passes to its longest-standing member,
 * without the email-only people: those were the user's own contacts and must not start getting
 * alerts about someone else. The last member out deletes the circle. Returns the ids of circles
 * they owned.
 */
async function leaveAllCircles(uid: mongoose.Types.ObjectId): Promise<mongoose.Types.ObjectId[]> {
  const circles = await CircleModel.find({ 'members.userId': uid });
  const owned: mongoose.Types.ObjectId[] = [];
  for (const circle of circles) {
    const ownsIt = String(circle.ownerId) === String(uid);
    if (ownsIt) owned.push(circle._id as mongoose.Types.ObjectId);
    const rest = circle.members
      .filter((m) => String(m.userId) !== String(uid))
      .sort((a, b) => a.joinedAt.getTime() - b.joinedAt.getTime());
    if (rest.length === 0) {
      await Promise.all([circle.deleteOne(), CircleInviteModel.deleteMany({ circleId: circle._id })]);
      continue;
    }
    await CircleModel.updateOne(
      { _id: circle._id },
      {
        $pull: { members: { userId: uid } },
        ...(ownsIt ? { $set: { ownerId: rest[0].userId, emailOnly: [] } } : {}),
      },
    );
  }
  return owned;
}
