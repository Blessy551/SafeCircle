import jwt from 'jsonwebtoken';
import mongoose, { Types } from 'mongoose';
import request from 'supertest';
import { expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { env } from '../src/config/env.js';
import { seal, unseal } from '../src/lib/locationCrypto.js';
import { migrateLocations } from '../src/lib/migrateLocations.js';
import { LocationModel } from '../src/modules/locations/locations.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { setupTestDb } from './setup.js';

setupTestDb();
const here = { lat: 12.34567, lng: 76.54321 };
const destination = { ...here, label: 'Private place' };

it('encrypts bulk points, trip updates and SOS without changing reads', async () => {
  const trip = await TripModel.create({ userId: new Types.ObjectId(), destination, expectedArrival: new Date() });
  const tripId = trip._id;
  await TripModel.updateOne({ _id: tripId, origin: null }, { $set: { origin: here } });
  await LocationModel.bulkWrite([{ updateOne: {
    filter: { tripId, pointId: 'point' },
    update: { $setOnInsert: { ...here, ts: new Date(), accuracy: 10 } }, upsert: true,
  } }]);
  await SosEventModel.create({ tripId, sosId: 'event', triggeredBy: 'button', location: here });
  for (const collection of [LocationModel.collection, TripModel.collection, SosEventModel.collection]) {
    const raw = JSON.stringify(await collection.findOne({}));
    expect(raw).toContain('encryptedV1');
    expect(raw).not.toMatch(/12\.34567|76\.54321|Private place/);
  }
  expect((await TripModel.findById(tripId))?.toJSON()).toMatchObject({ origin: here, destination });
  expect((await LocationModel.findOne())?.lat).toBe(here.lat);
  expect((await SosEventModel.findOne())?.location).toEqual(here);
});

it('reads legacy data and migrates it once', async () => {
  const db = mongoose.connection.db!;
  await db.collection('trips').insertOne({ destination });
  expect((await TripModel.findOne())?.destination).toEqual(destination);
  expect(await migrateLocations(db)).toBe(1);
  expect(await migrateLocations(db)).toBe(0);
  expect((await TripModel.findOne())?.destination).toEqual(destination);
});

it('rejects ciphertext copied between fields', () => {
  expect(() => unseal('lng', seal('lat', here.lat))).toThrow();
});

it('rejects a correctly signed access token using another algorithm', async () => {
  const token = jwt.sign({ sub: new Types.ObjectId().toString(), type: 'access' }, env.JWT_SECRET, { algorithm: 'HS512' });
  await request(createApp()).get('/me').set('Authorization', 'Bearer ' + token).expect(401);
});
