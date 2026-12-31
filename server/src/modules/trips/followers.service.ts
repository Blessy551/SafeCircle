import bcrypt from 'bcrypt';
import mongoose from 'mongoose';
import { env } from '../../config/env.js';
import { randomToken, sha256 } from '../../lib/ids.js';
import { encryptToken } from '../../lib/tokenCrypto.js';
import { UserModel } from '../auth/auth.model.js';
import { CircleModel, type ICircle } from '../circles/circles.model.js';
import { type CircleRecipient, circlesOf, isOwner, memberIds } from '../circles/circles.service.js';
import { LINK_TTL_MS, recipientIdOf, ShareLinkModel } from '../share/share.model.js';
import { type ITrip, OPEN_STATUSES, TripModel } from './trips.model.js';

type TripCircles = Pick<ITrip, 'userId' | 'circleIds'>;

async function circlesOfTrip(trip: TripCircles): Promise<ICircle[]> {
  if (!trip.circleIds?.length) return [];
  return CircleModel.find({ _id: { $in: trip.circleIds } }).sort({ createdAt: 1 });
}

/**
 * Everyone who follows this trip: the members of its circles except the traveller, and the
 * email-only people of the circles the traveller owns. Email-only people were one person's own
 * contacts (a parent typed in by hand), so they never hear about anyone else's trips.
 * One entry per person: an account wins over an email-only entry with the same email.
 */
export async function tripRecipients(trip: TripCircles): Promise<CircleRecipient[]> {
  const travellerId = String(trip.userId);
  const circles = await circlesOfTrip(trip);
  const ids = new Set(circles.flatMap(memberIds));
  ids.delete(travellerId);
  const users = await UserModel.find({ _id: { $in: [...ids] } }).select('name email phone');

  const byEmail = new Map<string, CircleRecipient>();
  for (const u of users) {
    byEmail.set(u.email.toLowerCase(), { id: String(u._id), kind: 'user', name: u.name, email: u.email, phone: u.phone, role: 'watcher' });
  }
  for (const c of circles.filter((c) => isOwner(c, travellerId))) {
    for (const e of c.emailOnly) {
      const key = e.email.toLowerCase();
      if (byEmail.has(key)) continue;
      byEmail.set(key, { id: String(e._id), kind: 'emailOnly', name: e.name, email: e.email, phone: e.phone, role: 'watcher' });
    }
  }
  return [...byEmail.values()];
}

/** The accounts that follow this trip in the app. */
export async function tripViewerIds(trip: TripCircles): Promise<string[]> {
  return (await tripRecipients(trip)).filter((r) => r.kind === 'user').map((r) => r.id);
}

/** The ids of the circles the viewer is in, for "trips shared with me" queries. */
export async function circleIdsOf(userId: string): Promise<mongoose.Types.ObjectId[]> {
  return (await circlesOf(userId)).map((c) => c._id as mongoose.Types.ObjectId);
}

/**
 * Phones an SOS reaches when the app has no data: every member of every circle the user is in,
 * and the email-only people of the circles they own. For the phone's offline SMS fallback.
 */
export async function sosRecipientPhones(userId: string): Promise<string[]> {
  const circles = await circlesOf(userId);
  const trip = { userId: new mongoose.Types.ObjectId(userId), circleIds: circles.map((c) => c._id as mongoose.Types.ObjectId) };
  const phones = (await tripRecipients(trip)).map((r) => r.phone.trim()).filter(Boolean);
  return [...new Set(phones)];
}

export interface CreatedShareLinkInfo {
  /** The recipient: a user id or an email-only entry id. */
  contactId: string;
  contactName: string;
  kind: CircleRecipient['kind'];
  role: string;
  token: string;
  url: string;
}

/**
 * Gives every current recipient of the trip a personal link, once. A link revoked because the
 * person left is given back if they are a recipient again. Safe to run twice, also in parallel:
 * a unique index per (trip, recipient) drops the second insert.
 */
export async function ensureShareLinks(
  trip: Pick<ITrip, '_id' | 'userId' | 'circleIds' | 'expectedArrival'>,
  opts: { pin?: string } = {},
): Promise<CreatedShareLinkInfo[]> {
  const recipients = await tripRecipients(trip);
  const existing = await ShareLinkModel.find({ tripId: trip._id });
  const have = new Map(existing.map((l) => [recipientIdOf(l), l]));

  const revived = recipients.filter((r) => have.get(r.id)?.revokedAt).map((r) => have.get(r.id)!._id);
  if (revived.length > 0) {
    await ShareLinkModel.updateMany({ _id: { $in: revived } }, { $set: { revokedAt: null } });
  }

  const missing = recipients.filter((r) => !have.has(r.id));
  if (missing.length === 0) return [];

  // Links added by an SOS keep the PIN the traveller chose for the trip.
  const pinHash = opts.pin ? await bcrypt.hash(opts.pin, 10) : (existing.find((l) => l.pinHash)?.pinHash ?? null);
  const expiresAt = new Date(Math.max(trip.expectedArrival?.getTime() ?? 0, Date.now()) + LINK_TTL_MS);
  const created: CreatedShareLinkInfo[] = [];
  const docs = missing.map((r) => {
    const token = randomToken(24);
    created.push({ contactId: r.id, contactName: r.name, kind: r.kind, role: r.role, token, url: `${env.WEB_BASE_URL}/t/${token}` });
    const id = new mongoose.Types.ObjectId(r.id);
    return {
      tripId: trip._id,
      ...(r.kind === 'user' ? { recipientUserId: id } : { emailOnlyId: id }),
      recipientName: r.name,
      tokenHash: sha256(token),
      tokenEnc: encryptToken(token),
      pinHash,
      expiresAt,
    };
  });
  try {
    await ShareLinkModel.insertMany(docs, { ordered: false });
    return created;
  } catch (err) {
    if ((err as { code?: number })?.code !== 11000) throw err;
    // A parallel call made some of them first; report only the ones that are ours.
    const ours = new Set((await ShareLinkModel.find({ tokenHash: { $in: docs.map((d) => d.tokenHash) } })).map((l) => l.tokenHash));
    return created.filter((c) => ours.has(sha256(c.token)));
  }
}

/**
 * SOS reaches everyone: the trip is widened to every circle the traveller is in and the new
 * people get their links. Under duress the traveller keeps seeing the circles they picked.
 * Idempotent, so a retried SOS adds nothing.
 */
export async function widenToAllCircles(tripId: string): Promise<ITrip | null> {
  const trip = await TripModel.findById(tripId);
  if (!trip) return null;
  const all = await circleIdsOf(String(trip.userId));
  const have = new Set(trip.circleIds.map(String));
  const added = all.filter((id) => !have.has(String(id)));

  if (added.length > 0) {
    await TripModel.updateOne(
      { _id: trip._id, pickedCircleIds: null },
      { $set: { pickedCircleIds: trip.circleIds } },
    );
  }

  if (trip.duress && !trip.duress.shownCircleIds) {
    await TripModel.updateOne(
      { _id: trip._id, duress: { $ne: null }, 'duress.shownCircleIds': { $exists: false } },
      { $set: { 'duress.shownCircleIds': trip.pickedCircleIds ?? trip.circleIds } },
    );
  }
  const updated =
    added.length > 0
      ? await TripModel.findOneAndUpdate({ _id: trip._id }, { $addToSet: { circleIds: { $each: added } } }, { new: true })
      : await TripModel.findById(trip._id);
  if (!updated) return null;
  await ensureShareLinks(updated);
  return updated;
}

/**
 * After an SOS is stopped the trip goes back to the circles the traveller picked, and the people
 * the SOS added lose their links. Returns the revoked link ids, whose sockets the caller kicks.
 */
export async function narrowToPickedCircles(tripId: string): Promise<string[]> {
  const trip = await TripModel.findById(tripId);
  if (!trip?.pickedCircleIds) return [];
  const narrowed = await TripModel.findOneAndUpdate(
    { _id: trip._id },
    { $set: { circleIds: trip.pickedCircleIds }, $unset: { pickedCircleIds: 1 } },
    { new: true },
  );
  return narrowed ? revokeNonFollowers(narrowed) : [];
}

/** Takes the live links of everyone who no longer follows the trip. Returns their ids. */
async function revokeNonFollowers(trip: ITrip): Promise<string[]> {
  const stay = new Set((await tripRecipients(trip)).map((r) => r.id));
  const links = await ShareLinkModel.find({ tripId: trip._id, revokedAt: null });
  const gone = links.filter((l) => !stay.has(recipientIdOf(l))).map((l) => l._id);
  if (gone.length === 0) return [];
  await ShareLinkModel.updateMany({ _id: { $in: gone } }, { $set: { revokedAt: new Date() } });
  return gone.map(String);
}

/**
 * A circle stops following open trips: the traveller left it, was removed from it, or it was
 * deleted (then `travellerId` is left out and it counts for every trip). During an SOS nobody is
 * cut off; the circle drops out when the SOS is stopped. Returns the trips it was taken from, and
 * the revoked link ids, whose sockets the caller kicks.
 */
export async function dropCircleFromTrips(
  circleId: string,
  travellerId?: string,
): Promise<{ trips: ITrip[]; revokedLinkIds: string[] }> {
  const id = new mongoose.Types.ObjectId(circleId);
  const open = await TripModel.find({
    circleIds: id,
    status: { $in: OPEN_STATUSES },
    ...(travellerId ? { userId: travellerId } : {}),
  });
  const trips: ITrip[] = [];
  const revokedLinkIds: string[] = [];
  for (const trip of open) {
    const without = (ids: mongoose.Types.ObjectId[]) => ids.filter((c) => !c.equals(id));
    const changed = await TripModel.findOneAndUpdate(
      { _id: trip._id, status: { $in: OPEN_STATUSES, $ne: 'sos' } },
      { $pull: { circleIds: id } },
      { new: true },
    );
    if (changed) {
      trips.push(changed);
      revokedLinkIds.push(...(await revokeNonFollowers(changed)));
      continue;
    }
    await TripModel.updateOne(
      { _id: trip._id, status: 'sos' },
      {
        $set: {
          pickedCircleIds: without(trip.pickedCircleIds ?? trip.circleIds),
          ...(trip.duress?.shownCircleIds ? { 'duress.shownCircleIds': without(trip.duress.shownCircleIds) } : {}),
        },
      },
    );
  }
  return { trips, revokedLinkIds };
}

/** People with an SOS open that the viewer follows, also when they share no circle any more. */
export async function sosPeopleFor(viewerId: string): Promise<string[]> {
  const ids = await TripModel.distinct('userId', { status: 'sos', circleIds: { $in: await circleIdsOf(viewerId) } });
  return ids.map(String).filter((id) => id !== viewerId);
}

/**
 * Takes away the live links of people who can no longer see a trip: after they left or were
 * removed from a circle, or an email-only person was deleted. Only open trips; a link on an
 * ended trip has already expired. Returns the revoked link ids, whose sockets the caller kicks.
 */
export async function revokeLostAccess(change: { userIds?: string[]; emailOnlyIds?: string[] }): Promise<string[]> {
  const userIds = (change.userIds ?? []).filter((id) => mongoose.Types.ObjectId.isValid(id));
  const emailOnlyIds = (change.emailOnlyIds ?? []).filter((id) => mongoose.Types.ObjectId.isValid(id));
  if (userIds.length === 0 && emailOnlyIds.length === 0) return [];

  const or: Record<string, unknown>[] = [];
  if (userIds.length) or.push({ recipientUserId: { $in: userIds } }, { contactId: { $in: userIds } });
  if (emailOnlyIds.length) or.push({ emailOnlyId: { $in: emailOnlyIds } }, { contactId: { $in: emailOnlyIds } });
  const links = await ShareLinkModel.find({ revokedAt: null, expiresAt: { $gt: new Date() }, $or: or });
  if (links.length === 0) return [];

  const trips = await TripModel.find({ _id: { $in: links.map((l) => l.tripId) }, status: { $in: OPEN_STATUSES } });
  const byId = new Map(trips.map((t) => [String(t._id), t]));
  const revoke: mongoose.Types.ObjectId[] = [];
  const stillThere = new Map<string, Set<string>>();
  for (const link of links) {
    const trip = byId.get(String(link.tripId));
    if (!trip) continue;
    const key = String(trip._id);
    if (!stillThere.has(key)) stillThere.set(key, new Set((await tripRecipients(trip)).map((r) => r.id)));
    if (!stillThere.get(key)!.has(recipientIdOf(link))) revoke.push(link._id as mongoose.Types.ObjectId);
  }
  if (revoke.length === 0) return [];
  await ShareLinkModel.updateMany({ _id: { $in: revoke } }, { $set: { revokedAt: new Date() } });
  return revoke.map(String);
}
