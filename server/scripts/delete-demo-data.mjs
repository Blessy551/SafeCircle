/**
 * One-off cleanup: deletes the built-in demo accounts and everything they own.
 *
 *   node scripts/delete-demo-data.mjs --dry-run   prints what would be deleted, changes nothing
 *   node scripts/delete-demo-data.mjs             deletes it
 *
 * Needs MONGO_URI. Safe to run again if it stops halfway: users are deleted last.
 * Plain JavaScript because the production image has neither tsx nor the TypeScript sources.
 */
import { pathToFileURL } from 'node:url';
import mongoose from 'mongoose';

const DEMO_EMAIL = /@demo\.safecircle\.local$/i;
// Published in the old README, so anyone could join. Generated codes never contain the letter O.
const DEMO_FAMILY_CODE = 'RAOFAM';
const TRIP_CHILDREN = [
  'locations',
  'sharelinks',
  'responderacks',
  'checkins',
  'riskevents',
  'sosevents',
  'alerts',
  'timers',
];

/** Deletes demo data, or only counts it when `dryRun` is true. */
export async function deleteDemoData(db, { dryRun, log = console.log }) {
  const idsOf = async (name, filter) =>
    (await db.collection(name).find(filter, { projection: { _id: 1 } }).toArray()).map((d) => d._id);
  const remove = async (name, filter) => {
    const col = db.collection(name);
    const count = dryRun ? await col.countDocuments(filter) : (await col.deleteMany(filter)).deletedCount;
    log(`${dryRun ? 'Would delete' : 'Deleted'} ${count} from ${name}`);
  };
  // `deletedIds` are left out so the dry run does not count documents that go away entirely.
  // Circles keep `members: [{ userId }]`; legacy family groups keep `memberIds`.
  const removeMembers = async (name, userIds, deletedIds, path = 'memberIds') => {
    const col = db.collection(name);
    const match = path === 'members' ? { 'members.userId': { $in: userIds } } : { memberIds: { $in: userIds } };
    const pull = path === 'members' ? { members: { userId: { $in: userIds } } } : { memberIds: { $in: userIds } };
    const filter = { _id: { $nin: deletedIds }, ...match };
    const count = dryRun ? await col.countDocuments(filter) : (await col.updateMany(filter, { $pull: pull })).modifiedCount;
    log(`${dryRun ? 'Would remove' : 'Removed'} demo members from ${count} other ${name}`);
  };

  const users = await db
    .collection('users')
    .find({ email: DEMO_EMAIL }, { projection: { name: 1, email: 1 } })
    .toArray();
  log(`Demo users: ${users.length}`);
  users.forEach((u) => log(`  ${u.name} <${u.email}>`));

  const userIds = users.map((u) => u._id);
  const tripIds = await idsOf('trips', { userId: { $in: userIds } });
  // Circles a demo user owns go, and so does the demo family circle (its code was published).
  const circleIds = await idsOf('circles', { $or: [{ ownerId: { $in: userIds } }, { code: DEMO_FAMILY_CODE }] });
  const lost = await db
    .collection('circles')
    .countDocuments({ _id: { $in: circleIds }, members: { $elemMatch: { userId: { $nin: userIds } } } });
  if (lost > 0) log(`Note: ${lost} demo circle(s) have non-demo members, who will lose them`);

  // Families with nobody but demo users go; in mixed ones only the demo users are removed.
  const familyIds = await idsOf('familygroups', {
    $or: [
      { code: DEMO_FAMILY_CODE },
      { memberIds: { $in: userIds, $not: { $elemMatch: { $nin: userIds } } } },
    ],
  });

  const family = await db.collection('familygroups').findOne({ code: DEMO_FAMILY_CODE });
  const realMembers = (family?.memberIds ?? []).filter((m) => !userIds.some((id) => id.equals(m)));
  if (realMembers.length > 0) {
    log(`Note: ${realMembers.length} non-demo member(s) joined the demo family ${DEMO_FAMILY_CODE} and will lose it`);
  }

  for (const name of TRIP_CHILDREN) await remove(name, { tripId: { $in: tripIds } });
  await remove('notifications', {
    $or: [{ userId: { $in: userIds } }, { fromUserId: { $in: userIds } }, { tripId: { $in: tripIds } }],
  });
  await remove('trips', { _id: { $in: tripIds } });

  await remove('contacts', { circleId: { $in: circleIds } });
  await remove('circleinvites', {
    $or: [{ circleId: { $in: circleIds } }, { inviterId: { $in: userIds } }, { inviteeId: { $in: userIds } }],
  });
  await remove('circles', { _id: { $in: circleIds } });
  await removeMembers('circles', userIds, circleIds, 'members');

  await remove('familygroups', { _id: { $in: familyIds } });
  await removeMembers('familygroups', userIds, familyIds);

  await remove('routeprofiles', { userId: { $in: userIds } });

  // A demo address in a real person's circle is their own entry, so it is reported, not deleted.
  const kept = await db
    .collection('contacts')
    .countDocuments({ email: DEMO_EMAIL, circleId: { $nin: circleIds } });
  if (kept > 0) log(`Note: ${kept} contact(s) with a demo email in real users' circles are kept`);

  await remove('users', { _id: { $in: userIds } });
}

async function main() {
  const args = process.argv.slice(2);
  // A mistyped --dry-run must never turn into a real delete.
  if (args.some((a) => a !== '--dry-run')) {
    throw new Error('Unknown argument. Usage: node scripts/delete-demo-data.mjs [--dry-run]');
  }
  const uri = process.env.MONGO_URI;
  if (!uri) throw new Error('MONGO_URI must be set.');

  const dryRun = args.includes('--dry-run');
  try {
    await mongoose.connect(uri);
    const { host, name, db } = mongoose.connection;
    console.log(`Database: ${host}/${name}${dryRun ? ' (dry run, nothing is changed)' : ''}`);
    await deleteDemoData(db, { dryRun });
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
