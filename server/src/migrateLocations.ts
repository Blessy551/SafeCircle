import mongoose from 'mongoose';
import { env } from './config/env.js';
import { migrateLocations } from './lib/migrateLocations.js';

await mongoose.connect(env.MONGO_URI);
try {
  console.log('Records encrypted:', await migrateLocations(mongoose.connection.db!));
} finally {
  await mongoose.disconnect();
}
