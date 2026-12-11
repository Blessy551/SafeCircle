/**
 * One-off: merges family groups and hand-typed circle contacts into the one Circle model.
 *
 *   node scripts/migrate-circles.mjs --dry-run   prints what it would do, changes nothing
 *   node scripts/migrate-circles.mjs             migrates
 *
 * Needs MONGO_URI (same env as the server). Safe to run again: migrated documents are marked and
 * skipped. Deletes nothing; it prints what can be dropped once everything works.
 *
 * - Family group -> new circle: same name and code (a new code if it collides), owner = first
 *   member, the others joined "via code".
 * - Old circle -> converted in place, so trips keep pointing at the same _id. The owner and the
 *   accepted members become members. Each contact: already a member, skipped; a verified account,
 *   gets a pending invite; anyone else becomes an email-only person, keeping the contact's _id so
 *   share links made before the migration still match.
 *
 * Plain JavaScript because the production image has neither tsx nor the TypeScript sources.
 */
import crypto from 'node:crypto';
import { pathToFileURL } from 'node:url';
import mongoose from 'mongoose';

// Same alphabet as the server: no 0/O or 1/I.
const CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

function newCode() {
  return Array.from(crypto.randomBytes(6), (b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');
}

const sameId = (a, b) => String(a) === String(b);

export async function migrateCircles(db, { dryRun, log = console.log }) {
  const circles = db.collection('circles');
  const now = new Date();
  const stats = { familiesMigrated: 0, familiesSkipped: 0, circlesConverted: 0, invitesCreated: 0, emailOnly: 0, contactsSkipped: 0 };

  const usedCodes = new Set(
    (await circles.find({ code: { $type: 'string' } }, { projection: { code: 1 } }).toArray()).map((c) => c.code),
  );
  const freshCode = () => {
    let code = newCode();
    while (usedCodes.has(code)) code = newCode();
    usedCodes.add(code);
    return code;
  };

  // 1. Family groups become circles.
  for (const fg of await db.collection('familygroups').find({}).toArray()) {
    if (await circles.findOne({ 'migratedFrom.kind': 'family', 'migratedFrom.id': fg._id })) {
      stats.familiesSkipped++;
      continue;
    }
    const memberIds = (fg.memberIds ?? []).filter((id, i, all) => all.findIndex((x) => sameId(x, id)) === i);
    if (memberIds.length === 0) {
      stats.familiesSkipped++;
      continue;
    }
    const code = typeof fg.code === 'string' && !usedCodes.has(fg.code) ? fg.code : freshCode();
    usedCodes.add(code);
    const joinedAt = fg.createdAt ?? now;
    const doc = {
      name: String(fg.name ?? 'Family').slice(0, 60),
      ownerId: memberIds[0],
      code,
      members: memberIds.map((userId, i) => ({ userId, joinedAt, via: i === 0 ? 'owner' : 'code' })),
      emailOnly: [],
      migratedFrom: { kind: 'family', id: fg._id },
      createdAt: fg.createdAt ?? now,
      updatedAt: now,
    };
    if (!dryRun) await circles.insertOne(doc);
    stats.familiesMigrated++;
  }

  // 2. Old circles are converted in place. New-model circles always have `members`.
  for (const c of await circles.find({ members: { $exists: false } }).toArray()) {
    const joinedAt = c.createdAt ?? now;
    const members = [{ userId: c.ownerId, joinedAt, via: 'owner' }];
    for (const id of c.memberIds ?? []) {
      if (!members.some((m) => sameId(m.userId, id))) members.push({ userId: id, joinedAt, via: 'invite' });
    }
    const memberUsers = await db
      .collection('users')
      .find({ _id: { $in: members.map((m) => m.userId) } }, { projection: { email: 1 } })
      .toArray();
    const memberEmails = new Set(memberUsers.map((u) => u.email));

    const emailOnly = [];
    for (const contact of await db.collection('contacts').find({ circleId: c._id }).sort({ createdAt: 1 }).toArray()) {
      const email = String(contact.email ?? '').trim().toLowerCase();
      if (!email || memberEmails.has(email) || emailOnly.some((e) => e.email === email)) {
        stats.contactsSkipped++;
        continue;
      }
      // Accounts from before email verification have no emailVerified field and count as verified
      // (the server marks them at start, but this may run first). Only an explicit false is refused.
      const account = await db.collection('users').findOne({ email, emailVerified: { $ne: false } }, { projection: { _id: 1 } });
      if (account) {
        const exists = await db.collection('circleinvites').findOne({ circleId: c._id, inviteeId: account._id });
        if (!exists) {
          if (!dryRun) {
            await db.collection('circleinvites').insertOne({
              circleId: c._id,
              inviterId: c.ownerId,
              inviteeId: account._id,
              status: 'pending',
              createdAt: now,
            });
          }
          stats.invitesCreated++;
        } else {
          stats.contactsSkipped++;
        }
        continue;
      }
      emailOnly.push({
        _id: contact._id,
        name: contact.name,
        email,
        phone: contact.phone ?? '',
        relationship: contact.relationship ?? '',
      });
    }
    stats.emailOnly += emailOnly.length;

    const code = typeof c.code === 'string' && c.code ? c.code : freshCode();
    if (!dryRun) {
      await circles.updateOne(
        { _id: c._id, members: { $exists: false } },
        {
          $set: {
            name: String(c.name ?? 'Circle').slice(0, 60),
            code,
            members,
            emailOnly,
            migratedFrom: { kind: 'circle', id: c._id },
            updatedAt: now,
          },
        },
      );
    }
    stats.circlesConverted++;
  }

  if (!dryRun) {
    // Built here as well as by the server: before this run, old circles had no code to index.
    await circles.createIndex({ code: 1 }, { unique: true, partialFilterExpression: { code: { $type: 'string' } } });
    await circles.createIndex({ 'members.userId': 1 });
  }

  const verb = dryRun ? 'Would' : 'Did';
  log(`${verb} migrate ${stats.familiesMigrated} family group(s) into circles (${stats.familiesSkipped} skipped: done before or empty)`);
  log(`${verb} convert ${stats.circlesConverted} old circle(s)`);
  log(`${verb} create ${stats.invitesCreated} pending invite(s) for contacts with a verified account`);
  log(`${verb} keep ${stats.emailOnly} contact(s) without an account as email-only people`);
  log(`Skipped ${stats.contactsSkipped} contact(s): already a member, a duplicate, or already invited`);
  log('Can be dropped once everything works: the familygroups and contacts collections, and the memberIds field on circles.');
  return stats;
}

async function main() {
  const args = process.argv.slice(2);
  // A mistyped --dry-run must never turn into a real run.
  if (args.some((a) => a !== '--dry-run')) {
    throw new Error('Unknown argument. Usage: node scripts/migrate-circles.mjs [--dry-run]');
  }
  const uri = process.env.MONGO_URI;
  if (!uri) throw new Error('MONGO_URI must be set.');
  const dryRun = args.includes('--dry-run');
  try {
    await mongoose.connect(uri);
    const { host, name, db } = mongoose.connection;
    console.log(`Database: ${host}/${name}${dryRun ? ' (dry run, nothing is changed)' : ''}`);
    await migrateCircles(db, { dryRun });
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
