import type { mongo } from 'mongoose';
import { seal, unseal } from './locationCrypto.js';

const fieldsByCollection = {
  trips: ['origin', 'destination'],
  locations: ['lat', 'lng'],
  sosevents: ['location'],
  notifications: ['text'],
  alerts: ['body', 'subject', 'html'],
};

export async function migrateLocations(db: mongo.Db) {
  let updated = 0;
  for (const [name, fields] of Object.entries(fieldsByCollection)) {
    const collection = db.collection(name);
    const projection = Object.fromEntries(fields.map(field => [field, 1]));
    for await (const row of collection.find({}, { projection })) {
      const changes: Record<string, unknown> = {};
      const original: Record<string, unknown> = {};
      for (const field of fields) {
        const value: unknown = row[field];
        if (value == null) continue;
        if (typeof value === 'object' && 'encryptedV1' in value) {
          unseal(field, value);
          continue;
        }
        original[field] = value;
        changes[field] = seal(field, value);
      }
      if (!Object.keys(changes).length) continue;
      const result = await collection.updateOne({ _id: row._id, ...original }, { $set: changes });
      if (!result.matchedCount && await collection.findOne({ _id: row._id })) {
        throw new Error('Record changed during migration. Rerun to finish.');
      }
      updated += result.modifiedCount;
    }
  }
  return updated;
}
