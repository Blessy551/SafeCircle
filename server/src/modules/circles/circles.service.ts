import crypto from 'node:crypto';
import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { UserModel } from '../auth/auth.model.js';
import { requirePin } from '../auth/auth.service.js';
import { CircleInviteModel } from './circleInvites.model.js';
import { CircleModel, type ICircle } from './circles.model.js';

// No 0/O or 1/I, so codes are easy to read out loud.
export const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const CODE_LENGTH = 6;

export function newCode(): string {
  const bytes = crypto.randomBytes(CODE_LENGTH);
  return Array.from(bytes, (b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');
}

function assertObjectId(id: string, label = 'circle'): void {
  if (!mongoose.Types.ObjectId.isValid(id)) {
    throw new AppError(400, 'INVALID_ID', `Invalid ${label} id.`);
  }
}

const notFound = () => new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');

export const isMember = (circle: Pick<ICircle, 'members'>, userId: string) =>
  circle.members.some((m) => String(m.userId) === userId);
export const isOwner = (circle: Pick<ICircle, 'ownerId'>, userId: string) => String(circle.ownerId) === userId;
export const memberIds = (circle: Pick<ICircle, 'members'>) => circle.members.map((m) => String(m.userId));

/** Every circle the user is a member of. */
export async function circlesOf(userId: string): Promise<ICircle[]> {
  return CircleModel.find({ 'members.userId': userId }).sort({ createdAt: 1 });
}

/** Everyone who shares at least one circle with the user, without the user. */
export async function coMemberIds(userId: string): Promise<string[]> {
  const ids = new Set((await circlesOf(userId)).flatMap(memberIds));
  ids.delete(userId);
  return [...ids];
}

async function memberCircle(userId: string, circleId: string): Promise<ICircle> {
  assertObjectId(circleId);
  const circle = await CircleModel.findOne({ _id: circleId, 'members.userId': userId });
  if (!circle) throw notFound();
  return circle;
}

async function ownedCircle(userId: string, circleId: string): Promise<ICircle> {
  const circle = await memberCircle(userId, circleId);
  if (!isOwner(circle, userId)) {
    throw new AppError(403, 'NOT_OWNER', 'Only the owner of this circle can do that.');
  }
  return circle;
}

export interface CircleSummary {
  id: string;
  name: string;
  isOwner: boolean;
  code: string;
  members: Array<{ userId: string; name: string; isYou: boolean; isOwner: boolean }>;
  emailOnly?: Array<{ id: string; name: string; relationship: string }>;
  pendingInvites?: number;
}

async function summarize(circles: ICircle[], userId: string): Promise<CircleSummary[]> {
  const ids = [...new Set(circles.flatMap(memberIds))];
  const owned = circles.filter((c) => isOwner(c, userId)).map((c) => c._id);
  const [users, pending] = await Promise.all([
    UserModel.find({ _id: { $in: ids } }).select('name'),
    owned.length
      ? CircleInviteModel.aggregate<{ _id: mongoose.Types.ObjectId; n: number }>([
          { $match: { circleId: { $in: owned }, status: 'pending' } },
          { $group: { _id: '$circleId', n: { $sum: 1 } } },
        ])
      : Promise.resolve([]),
  ]);
  const names = new Map(users.map((u) => [String(u._id), u.name]));
  const pendingBy = new Map(pending.map((p) => [String(p._id), p.n]));
  return circles.map((c) => {
    const mine = isOwner(c, userId);
    return {
      id: String(c._id),
      name: c.name,
      isOwner: mine,
      code: c.code,
      members: memberIds(c).map((id) => ({
        userId: id,
        name: names.get(id) ?? 'Member',
        isYou: id === userId,
        isOwner: id === String(c.ownerId),
      })),
      ...(mine
        ? {
            emailOnly: c.emailOnly.map((e) => ({ id: String(e._id), name: e.name, relationship: e.relationship })),
            pendingInvites: pendingBy.get(String(c._id)) ?? 0,
          }
        : {}),
    };
  });
}

async function summaryOf(circleId: unknown, userId: string): Promise<CircleSummary> {
  const circle = await CircleModel.findById(circleId);
  if (!circle) throw notFound();
  return (await summarize([circle], userId))[0];
}

export async function listCircles(userId: string): Promise<CircleSummary[]> {
  return summarize(await circlesOf(userId), userId);
}

export async function createCircle(userId: string, name: string): Promise<CircleSummary> {
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      const circle = await CircleModel.create({
        name,
        ownerId: userId,
        code: newCode(),
        members: [{ userId, joinedAt: new Date(), via: 'owner' }],
      });
      return summaryOf(circle._id, userId);
    } catch (err) {
      if ((err as { code?: number })?.code !== 11000) throw err;
    }
  }
  throw new AppError(500, 'CODE_FAILED', 'Could not create a circle code. Please try again.');
}

export async function renameCircle(userId: string, circleId: string, name: string): Promise<CircleSummary> {
  const circle = await ownedCircle(userId, circleId);
  circle.name = name;
  await circle.save();
  return summaryOf(circle._id, userId);
}

/** The duress PIN answers like success and changes nothing, so a coerced user keeps their circle. */
export async function deleteCircle(userId: string, circleId: string, pin: string | undefined): Promise<void> {
  const circle = await ownedCircle(userId, circleId);
  if ((await requirePin(userId, pin)) === 'duress') return;
  await Promise.all([circle.deleteOne(), CircleInviteModel.deleteMany({ circleId: circle._id })]);
  eventBus.emit('circle.deleted', {
    circleId: String(circle._id),
    name: circle.name,
    deletedBy: userId,
    memberIds: memberIds(circle).filter((id) => id !== userId),
    emailOnlyIds: circle.emailOnly.map((e) => String(e._id)),
  });
}

export async function rotateCode(userId: string, circleId: string): Promise<{ code: string }> {
  return setNewCode(await ownedCircle(userId, circleId));
}

async function setNewCode(circle: ICircle): Promise<{ code: string }> {
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      const code = newCode();
      await CircleModel.updateOne({ _id: circle._id }, { $set: { code } });
      return { code };
    } catch (err) {
      if ((err as { code?: number })?.code !== 11000) throw err;
    }
  }
  throw new AppError(500, 'CODE_FAILED', 'Could not create a new code. Please try again.');
}

/** Joins at once. Joining a circle you are already in just answers with it. */
export async function joinByCode(userId: string, code: string): Promise<CircleSummary> {
  const normalized = code.trim().toUpperCase();
  const joined = await CircleModel.findOneAndUpdate(
    { code: normalized, 'members.userId': { $ne: new mongoose.Types.ObjectId(userId) } },
    { $push: { members: { userId, joinedAt: new Date(), via: 'code' } } },
    { new: true },
  );
  if (joined) {
    await CircleInviteModel.updateOne(
      { circleId: joined._id, inviteeId: userId, status: 'pending' },
      { $set: { status: 'accepted' } },
    );
    eventBus.emit('circle.joined', { circleId: String(joined._id), userId });
    return summaryOf(joined._id, userId);
  }
  const already = await CircleModel.findOne({ code: normalized, 'members.userId': userId });
  if (already) return summaryOf(already._id, userId);
  throw new AppError(404, 'CIRCLE_CODE_NOT_FOUND', 'No circle matches that code. Check it and try again.');
}

/** Any member may invite a verified account found through the name search. */
export async function inviteUser(inviterId: string, circleId: string, inviteeId: string): Promise<void> {
  const circle = await memberCircle(inviterId, circleId);
  assertObjectId(inviteeId, 'account');
  if (inviteeId === inviterId) throw new AppError(400, 'SELF_INVITE', 'You are already in this circle.');
  const invitee = await UserModel.findOne({ _id: inviteeId, emailVerified: true }).select('name');
  if (!invitee) throw new AppError(404, 'ACCOUNT_NOT_FOUND', 'That account does not exist or is not verified yet.');
  if (isMember(circle, inviteeId)) {
    throw new AppError(409, 'ALREADY_IN_CIRCLE', `${invitee.name} is already in this circle.`);
  }
  // Still waiting for an answer: inviting again must not notify them again.
  if (await CircleInviteModel.exists({ circleId: circle._id, inviteeId, status: 'pending' })) return;
  // A declined invite is reopened. An accepted one cannot exist for a non-member, so it is reopened too.
  await CircleInviteModel.findOneAndUpdate(
    { circleId: circle._id, inviteeId },
    { $set: { inviterId, status: 'pending', createdAt: new Date() } },
    { upsert: true },
  );
  eventBus.emit('circle.invited', { circleId: String(circle._id), inviteeId, inviterId });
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

export async function acceptInvite(userId: string, inviteId: string): Promise<CircleSummary> {
  const invite = await pendingInvite(userId, inviteId);
  const circle = await CircleModel.findOneAndUpdate(
    { _id: invite.circleId, 'members.userId': { $ne: new mongoose.Types.ObjectId(userId) } },
    { $push: { members: { userId, joinedAt: new Date(), via: 'invite' } } },
    { new: true },
  );
  const exists = circle ?? (await CircleModel.findById(invite.circleId));
  if (!exists) {
    await invite.deleteOne();
    throw new AppError(410, 'INVITE_EXPIRED', 'This circle no longer exists.');
  }
  invite.status = 'accepted';
  await invite.save();
  if (circle) eventBus.emit('circle.joined', { circleId: String(circle._id), userId });
  return summaryOf(exists._id, userId);
}

export async function declineInvite(userId: string, inviteId: string): Promise<void> {
  const invite = await pendingInvite(userId, inviteId);
  invite.status = 'declined';
  await invite.save();
}

/** Owner only, with the safe PIN. The duress PIN answers like success and removes nobody. */
export async function removeMember(
  ownerId: string,
  circleId: string,
  userId: string,
  pin: string | undefined,
): Promise<void> {
  const circle = await ownedCircle(ownerId, circleId);
  assertObjectId(userId, 'member');
  if (userId === ownerId) throw new AppError(400, 'CANNOT_REMOVE_OWNER', 'You cannot remove yourself. Leave the circle instead.');
  if (!isMember(circle, userId)) throw new AppError(404, 'MEMBER_NOT_FOUND', 'This person is not in the circle.');
  if ((await requirePin(ownerId, pin)) === 'duress') return;
  // They know the code, and could use it to come straight back.
  await setNewCode(circle);
  await Promise.all([
    CircleModel.updateOne({ _id: circle._id }, { $pull: { members: { userId: new mongoose.Types.ObjectId(userId) } } }),
    CircleInviteModel.deleteOne({ circleId: circle._id, inviteeId: userId }),
  ]);
  eventBus.emit('circle.member_removed', { circleId: String(circle._id), userId });
}

/**
 * A member leaves. An owner who leaves hands the circle to the longest-standing member; the last
 * person out deletes it.
 */
export async function leaveCircle(userId: string, circleId: string, pin?: string): Promise<void> {
  const circle = await memberCircle(userId, circleId);
  // An SOS no longer reaches a circle you left, so someone holding the phone needs the PIN for it.
  // The duress PIN answers like success and changes nothing.
  if (await UserModel.exists({ _id: userId, safePinHash: { $ne: null } })) {
    if ((await requirePin(userId, pin)) === 'duress') return;
  }
  const rest = circle.members
    .filter((m) => String(m.userId) !== userId)
    .sort((a, b) => a.joinedAt.getTime() - b.joinedAt.getTime());
  if (rest.length === 0) {
    await Promise.all([circle.deleteOne(), CircleInviteModel.deleteMany({ circleId: circle._id })]);
    eventBus.emit('circle.deleted', {
      circleId: String(circle._id),
      name: circle.name,
      deletedBy: userId,
      memberIds: [],
      emailOnlyIds: circle.emailOnly.map((e) => String(e._id)),
    });
  } else {
    const update: mongoose.UpdateQuery<ICircle> = {
      $pull: { members: { userId: new mongoose.Types.ObjectId(userId) } },
    };
    // Email-only people were the leaving owner's own contacts (D6). They must not start getting
    // alerts about the new owner's trips, so they go, and their links stop working.
    const droppedEmailOnly = isOwner(circle, userId) ? circle.emailOnly.map((e) => String(e._id)) : [];
    if (isOwner(circle, userId)) update.$set = { ownerId: rest[0].userId, emailOnly: [] };
    await CircleModel.updateOne({ _id: circle._id }, update);
    for (const entryId of droppedEmailOnly) {
      eventBus.emit('circle.email_only_removed', { circleId: String(circle._id), entryId });
    }
    // Leaving is final until someone invites them again.
    await CircleInviteModel.updateOne({ circleId: circle._id, inviteeId: userId }, { $set: { status: 'declined' } });
  }
  eventBus.emit('circle.left', { circleId: String(circle._id), userId });
}

export async function deleteEmailOnly(
  ownerId: string,
  circleId: string,
  entryId: string,
  pin: string | undefined,
): Promise<void> {
  const circle = await ownedCircle(ownerId, circleId);
  assertObjectId(entryId, 'person');
  if (!circle.emailOnly.some((e) => String(e._id) === entryId)) {
    throw new AppError(404, 'PERSON_NOT_FOUND', 'This person is not in the circle.');
  }
  if ((await requirePin(ownerId, pin)) === 'duress') return;
  await CircleModel.updateOne({ _id: circle._id }, { $pull: { emailOnly: { _id: new mongoose.Types.ObjectId(entryId) } } });
  eventBus.emit('circle.email_only_removed', { circleId: String(circle._id), entryId });
}

/** Everyone who shares at least one circle with the user, with the circles they share. */
export async function contactsDirectory(userId: string) {
  const circles = await circlesOf(userId);
  const shared = new Map<string, Array<{ id: string; name: string }>>();
  for (const c of circles) {
    for (const id of memberIds(c)) {
      if (id === userId) continue;
      if (!shared.has(id)) shared.set(id, []);
      shared.get(id)!.push({ id: String(c._id), name: c.name });
    }
  }
  const users = await UserModel.find({ _id: { $in: [...shared.keys()] } }).select('name phone');
  return users
    .map((u) => ({ userId: String(u._id), name: u.name, phone: u.phone, circles: shared.get(String(u._id))! }))
    .sort((a, b) => a.name.localeCompare(b.name));
}

export interface CircleRecipient {
  /** An account's user id, or an email-only entry's id. */
  id: string;
  kind: 'user' | 'emailOnly';
  name: string;
  email: string;
  phone: string;
  role: 'watcher';
}

/**
 * Who hears about a trip shared with this circle: its members except the traveller, plus its
 * email-only people when the traveller owns the circle (they were the owner's own contacts).
 */
export async function circleRecipients(circle: ICircle, travellerId: string): Promise<CircleRecipient[]> {
  const ids = memberIds(circle).filter((id) => id !== travellerId);
  const users = await UserModel.find({ _id: { $in: ids } }).select('name email phone');
  const accounts: CircleRecipient[] = users.map((u) => ({
    id: String(u._id),
    kind: 'user',
    name: u.name,
    email: u.email,
    phone: u.phone,
    role: 'watcher',
  }));
  const emailOnly: CircleRecipient[] = isOwner(circle, travellerId)
    ? circle.emailOnly.map((e) => ({
        id: String(e._id),
        kind: 'emailOnly',
        name: e.name,
        email: e.email,
        phone: e.phone,
        role: 'watcher',
      }))
    : [];
  return [...accounts, ...emailOnly];
}
