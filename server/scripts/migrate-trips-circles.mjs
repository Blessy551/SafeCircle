/**
 * One-off, after migrate-circles: trips are shared with several circles, and share links name
 * their recipient.
 *
 *   node scripts/migrate-trips-circles.mjs --dry-run   prints what it would do, changes nothing
 *   node scripts/migrate-trips-circles.mjs             migrates
 *
 * Needs MONGO_URI (same env as the server). Safe to run again: done documents are skipped.
 * Deletes nothing; the old fields stay until a follow-up removes them.
 *
 * - Trip circleId -> circleIds: [circleId]. An open trip with no circle (it was followed by the
 *   family alone) gets every circle the traveller is in, so the same people keep following it.
 * - Trip buddyContactId -> buddyUserId, when it names an account in one of the trip's circles.
 *   An email-only buddy cannot be nudged in the app any more and is dropped.
 * - Share link contactId -> recipientUserId (an account) or emailOnlyId (an email-only person).
 *   Old links whose contact had an account point at that account. Links it cannot place keep
 *   contactId, which the server still reads until they expire.
 * - Open trips get lastActivityAt and a pending stale check, which new trips get at start.
 *
 * Plain JavaScript because the production image has neither tsx nor the TypeScript sources.
 */
import { pathToFileURL } from 'node:url';
import mongoose from 'mongoose';

const OPEN = ['active', 'checkin_due', 'alert', 'sos'];
const DAY_MS = 24 * 60 * 60 * 1000;

/** @param {import('mongodb').Db} db */
export async function migrateTripsCircles(db, { dryRun = false, log = console.log } = {}) {
  const trips = db.collection('trips');
  const circles = db.collection('circles');
  const links = db.collection('sharelinks');
  const users = db.collection('users');
  const contacts = db.collection('contacts');
  const timers = db.collection('timers');
  const stats = { tripsWithCircle: 0, openTripsWidened: 0, endedTripsNoCircle: 0, buddies: 0, buddiesDropped: 0, linksToUser: 0, linksToEmailOnly: 0, linksLeft: 0, staleChecks: 0 };

  const circlesOfUser = async (userId) =>
    (await circles.find({ 'members.userId': userId }, { projection: { _id: 1 } }).toArray()).map((c) => c._id);

  // 1. circleId -> circleIds, buddyContactId -> buddyUserId.
  for await (const trip of trips.find({ circleIds: { $exists: false } })) {
    let circleIds = [];
    if (trip.circleId) {
      circleIds = [trip.circleId];
      stats.tripsWithCircle++;
    } else if (OPEN.includes(trip.status)) {
      circleIds = await circlesOfUser(trip.userId);
      stats.openTripsWidened++;
    } else {
      stats.endedTripsNoCircle++;
    }

    let buddyUserId = null;
    if (trip.buddyContactId) {
      const memberIds = new Set(
        (await circles.find({ _id: { $in: circleIds } }).toArray()).flatMap((c) => (c.members ?? []).map((m) => String(m.userId))),
      );
      let candidate = (await users.findOne({ _id: trip.buddyContactId })) ? trip.buddyContactId : null;
      if (!candidate) {
        const contact = await contacts.findOne({ _id: trip.buddyContactId });
        const user = contact && (await users.findOne({ email: String(contact.email).toLowerCase(), emailVerified: { $ne: false } }));
        candidate = user?._id ?? null;
      }
      if (candidate && memberIds.has(String(candidate)) && String(candidate) !== String(trip.userId)) {
        buddyUserId = candidate;
        stats.buddies++;
      } else {
        stats.buddiesDropped++;
      }
    }
    if (!dryRun) {
      await trips.updateOne({ _id: trip._id, circleIds: { $exists: false } }, { $set: { circleIds, buddyUserId } });
    }
  }

  // 2. Share links name their recipient.
  const emailOnlyIds = new Set(
    (await circles.find({ 'emailOnly.0': { $exists: true } }, { projection: { emailOnly: 1 } }).toArray()).flatMap((c) =>
      c.emailOnly.map((e) => String(e._id)),
    ),
  );
  for await (const link of links.find({ contactId: { $ne: null }, recipientUserId: null, emailOnlyId: null })) {
    let set = null;
    if (await users.findOne({ _id: link.contactId }, { projection: { _id: 1 } })) {
      set = { recipientUserId: link.contactId };
    } else if (emailOnlyIds.has(String(link.contactId))) {
      set = { emailOnlyId: link.contactId };
    } else {
      const contact = await contacts.findOne({ _id: link.contactId });
      const user = contact && (await users.findOne({ email: String(contact.email).toLowerCase() }, { projection: { _id: 1 } }));
      if (user) set = { recipientUserId: user._id };
    }
    if (!set) {
      stats.linksLeft++;
      continue;
    }
    if (set.recipientUserId) stats.linksToUser++;
    else stats.linksToEmailOnly++;
    if (!dryRun) {
      // Two old links for one person on one trip would break the unique index: keep the first.
      const clash = await links.findOne({ tripId: link.tripId, _id: { $ne: link._id }, ...set });
      if (clash) continue;
      await links.updateOne({ _id: link._id }, { $set: set });
    }
  }

  // 3. Open trips get what new trips get at start.
  const now = new Date();
  for await (const trip of trips.find({ status: { $in: OPEN }, lastActivityAt: { $exists: false } })) {
    const pending = await timers.findOne({ tripId: trip._id, type: 'trip_stale', status: 'pending' });
    stats.staleChecks++;
    if (dryRun) continue;
    await trips.updateOne({ _id: trip._id, lastActivityAt: { $exists: false } }, { $set: { lastActivityAt: trip.updatedAt ?? now, sosReminderAt: null } });
    if (!pending) {
      await timers.insertOne({ type: 'trip_stale', tripId: trip._id, dueAt: new Date(now.getTime() + DAY_MS), status: 'pending', attempts: 0, payload: {}, createdAt: now, updatedAt: now });
    }
  }

  if (!dryRun) {
    await trips.createIndex({ circleIds: 1 });
    await links.createIndex({ tripId: 1, recipientUserId: 1 }, { unique: true, partialFilterExpression: { recipientUserId: { $type: 'objectId' } } });
    await links.createIndex({ tripId: 1, emailOnlyId: 1 }, { unique: true, partialFilterExpression: { emailOnlyId: { $type: 'objectId' } } });
  }

  const verb = dryRun ? 'Would' : 'Did';
  log(`${verb} move ${stats.tripsWithCircle} trip(s) from circleId to circleIds`);
  log(`${verb} share ${stats.openTripsWidened} open trip(s) that had no circle with all of the traveller's circles`);
  log(`${verb} leave ${stats.endedTripsNoCircle} ended trip(s) that had no circle with no circles`);
  log(`${verb} keep ${stats.buddies} buddy(ies) as accounts; ${stats.buddiesDropped} buddy(ies) had no account in the trip's circles and are dropped`);
  log(`${verb} point ${stats.linksToUser} share link(s) at an account and ${stats.linksToEmailOnly} at an email-only person`);
  log(`Left ${stats.linksLeft} share link(s) on contactId (no account or email-only match); they keep working until they expire`);
  log(`${verb} add a stale check to ${stats.staleChecks} open trip(s)`);
  log('Can be dropped in a follow-up: circleId and buddyContactId on trips, contactId on share links.');
  return stats;
}

async function main() {
  const args = process.argv.slice(2);
  // A mistyped --dry-run must never turn into a real run.
  if (args.some((a) => a !== '--dry-run')) {
    throw new Error('Unknown argument. Usage: node scripts/migrate-trips-circles.mjs [--dry-run]');
  }
  const uri = process.env.MONGO_URI;
  if (!uri) throw new Error('MONGO_URI must be set.');
  const dryRun = args.includes('--dry-run');
  try {
    await mongoose.connect(uri);
    const { host, name, db } = mongoose.connection;
    console.log(`Database: ${host}/${name}${dryRun ? ' (dry run, nothing is changed)' : ''}`);
    await migrateTripsCircles(db, { dryRun });
  } finally {
    await mongoose.disconnect();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((err) => {
    console.error(err instanceof Error ? err.message : err);
    process.exitCode = 1;
  });
}
