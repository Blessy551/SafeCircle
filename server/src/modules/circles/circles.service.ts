import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { UserModel } from '../auth/auth.model.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { CircleInviteModel } from './circleInvites.model.js';
import { CircleModel, type ICircle } from './circles.model.js';

function assertObjectId(id: string, label = 'circle'): void {
  if (!mongoose.Types.ObjectId.isValid(id)) {
    throw new AppError(400, 'INVALID_ID', `Invalid ${label} id.`);
  }
}

export async function listCircles(userId: string): Promise<ICircle[]> {
  return CircleModel.find({ ownerId: userId }).sort({ createdAt: 1 });
}

export async function createCircle(userId: string, name: string): Promise<ICircle> {
  return CircleModel.create({ ownerId: userId, name });
}

export async function updateCircle(
  userId: string,
  circleId: string,
  name: string,
): Promise<ICircle> {
  assertObjectId(circleId);
  const circle = await CircleModel.findOneAndUpdate(
    { _id: circleId, ownerId: userId },
    { $set: { name } },
    { new: true },
  );
  if (!circle) {
    throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  }
  return circle;
}

export async function deleteCircle(userId: string, circleId: string): Promise<void> {
  assertObjectId(circleId);
  const circle = await CircleModel.findOneAndDelete({ _id: circleId, ownerId: userId });
  if (!circle) {
    throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  }
  await Promise.all([ContactModel.deleteMany({ circleId: circle._id }), CircleInviteModel.deleteMany({ circleId: circle._id })]);
}

// ---- Shared circles: invite, accept, leave -------------------------------------------------

/**
 * Called when a contact is added. If the contact's email belongs to an account, that person gets
 * an invite to join the circle. Nothing is shared until they accept.
 */
export async function inviteContactIfUser(circle: ICircle, contactEmail: string): Promise<void> {
  const invitee = await UserModel.findOne({ email: contactEmail.trim().toLowerCase() }).select('_id');
  if (!invitee || String(invitee._id) === String(circle.ownerId)) return;
  if (circle.memberIds.some((m) => String(m) === String(invitee._id))) return;
  try {
    // A declined invite is reopened when the owner adds the person again. An accepted one is left alone.
    await CircleInviteModel.findOneAndUpdate(
      { circleId: circle._id, inviteeId: invitee._id, status: { $ne: 'accepted' } },
      { $set: { inviterId: circle.ownerId, status: 'pending', createdAt: new Date() } },
      { upsert: true },
    );
  } catch (err) {
    if ((err as { code?: number })?.code !== 11000) throw err;
    return;
  }
  eventBus.emit('circle.invited', {
    circleId: String(circle._id),
    inviteeId: String(invitee._id),
    inviterId: String(circle.ownerId),
  });
}

/** The contact was removed from the circle: they are no longer a member and any open invite is withdrawn. */
export async function removeMemberByEmail(circleId: string, email: string): Promise<void> {
  const user = await UserModel.findOne({ email: email.trim().toLowerCase() }).select('_id');
  if (!user) return;
  await Promise.all([
    CircleModel.updateOne({ _id: circleId }, { $pull: { memberIds: user._id } }),
    CircleInviteModel.deleteOne({ circleId, inviteeId: user._id }),
  ]);
}

export async function listInvites(userId: string) {
  const invites = await CircleInviteModel.find({ inviteeId: userId, status: 'pending' }).sort({ createdAt: -1 });
  const [circles, inviters] = await Promise.all([
    CircleModel.find({ _id: { $in: invites.map((i) => i.circleId) } }).select('name'),
    UserModel.find({ _id: { $in: invites.map((i) => i.inviterId) } }).select('name'),
  ]);
  const circleNames = new Map(circles.map((c) => [String(c._id), c.name]));
  const inviterNames = new Map(inviters.map((u) => [String(u._id), u.name]));
  return invites
    // The circle may have been deleted after the invite was sent.
    .filter((i) => circleNames.has(String(i.circleId)))
    .map((i) => ({
      id: String(i._id),
      circleId: String(i.circleId),
      circleName: circleNames.get(String(i.circleId))!,
      inviterId: String(i.inviterId),
      inviterName: inviterNames.get(String(i.inviterId)) ?? 'Someone',
      createdAt: i.createdAt,
    }));
}

async function pendingInvite(userId: string, inviteId: string) {
  assertObjectId(inviteId, 'invite');
  const invite = await CircleInviteModel.findOne({ _id: inviteId, inviteeId: userId, status: 'pending' });
  if (!invite) throw new AppError(404, 'INVITE_NOT_FOUND', 'This invite is no longer available.');
  return invite;
}

export async function acceptInvite(userId: string, inviteId: string) {
  const invite = await pendingInvite(userId, inviteId);
  const [circle, me] = await Promise.all([CircleModel.findById(invite.circleId), UserModel.findById(userId).select('email')]);
  // The owner may have removed this person since inviting them.
  const stillContact =
    circle && me ? await ContactModel.exists({ circleId: circle._id, email: me.email }) : null;
  if (!circle || !stillContact) {
    await invite.deleteOne();
    throw new AppError(410, 'INVITE_EXPIRED', 'This invite is no longer valid. Ask them to add you again.');
  }
  await CircleModel.updateOne({ _id: circle._id }, { $addToSet: { memberIds: userId } });
  invite.status = 'accepted';
  await invite.save();
  eventBus.emit('circle.joined', { circleId: String(circle._id), userId });
  return (await listSharedCircles(userId)).find((c) => c.id === String(circle._id))!;
}

export async function declineInvite(userId: string, inviteId: string): Promise<void> {
  const invite = await pendingInvite(userId, inviteId);
  invite.status = 'declined';
  await invite.save();
}

/** Circles the user belongs to but does not own, with everyone in them. */
export async function listSharedCircles(userId: string) {
  const circles = await CircleModel.find({ memberIds: userId }).sort({ createdAt: 1 });
  const ids = [...new Set(circles.flatMap((c) => [String(c.ownerId), ...c.memberIds.map(String)]))];
  const users = await UserModel.find({ _id: { $in: ids } }).select('name');
  const names = new Map(users.map((u) => [String(u._id), u.name]));
  return circles.map((c) => ({
    id: String(c._id),
    name: c.name,
    ownerId: String(c.ownerId),
    ownerName: names.get(String(c.ownerId)) ?? 'Owner',
    members: [String(c.ownerId), ...c.memberIds.map(String)].map((id) => ({
      userId: id,
      name: names.get(id) ?? 'Member',
      isYou: id === userId,
      isOwner: id === String(c.ownerId),
    })),
  }));
}

export async function leaveCircle(userId: string, circleId: string): Promise<void> {
  assertObjectId(circleId);
  const circle = await CircleModel.findOneAndUpdate(
    { _id: circleId, memberIds: userId },
    { $pull: { memberIds: userId } },
    { new: true },
  );
  if (!circle) throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  // Leaving is final until the owner adds them again, so the old invite is closed.
  await CircleInviteModel.updateOne({ circleId, inviteeId: userId }, { $set: { status: 'declined' } });
  eventBus.emit('circle.left', { circleId, userId });
}
