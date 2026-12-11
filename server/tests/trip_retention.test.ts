import mongoose from 'mongoose';
import { describe, expect, it } from 'vitest';
import { AlertModel } from '../src/alerts/alerts.model.js';
import { CheckinModel } from '../src/modules/checkins/checkins.model.js';
import { SosEventModel } from '../src/modules/sos/sosEvents.model.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { purgeExpiredTrips, TRIP_RETENTION_DAYS } from '../src/modules/trips/retention.service.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const DAY = 24 * 60 * 60 * 1000;
const now = new Date('2026-12-11T12:00:00Z');
const ago = (days: number) => new Date(now.getTime() - days * DAY);

async function trip(status: string, endedAt: Date | null): Promise<string> {
  const t = await TripModel.create({
    userId: new mongoose.Types.ObjectId(),
    circleIds: [new mongoose.Types.ObjectId()],
    status,
    destination: { lat: 12.97, lng: 77.59, label: 'Library' },
    expectedArrival: ago(100),
    endedAt,
  });
  const id = String(t._id);
  await CheckinModel.collection.insertOne({ tripId: t._id, checkinId: `c-${id}`, answer: 'safe', at: endedAt ?? now });
  await SosEventModel.collection.insertOne({ tripId: t._id, sosId: `s-${id}`, createdAt: endedAt ?? now });
  await AlertModel.collection.insertOne({ tripId: t._id, reason: 'sos', channel: 'email', to: 'a@example.com', idempotencyKey: `k-${id}` });
  return id;
}

const left = async (id: string) =>
  Promise.all([
    TripModel.countDocuments({ _id: id }),
    CheckinModel.countDocuments({ tripId: id }),
    SosEventModel.countDocuments({ tripId: id }),
    AlertModel.countDocuments({ tripId: id }),
  ]);

describe(`trips are deleted ${TRIP_RETENTION_DAYS} days after they end`, () => {
  it('deletes trips that ended over 90 days ago, with their check-ins, SOS events and alerts', async () => {
    const old = await trip('arrived', ago(91));
    const cancelled = await trip('cancelled', ago(120));
    const recent = await trip('arrived', ago(89));

    expect(await purgeExpiredTrips(now)).toBe(2);
    expect(await left(old)).toEqual([0, 0, 0, 0]);
    expect(await left(cancelled)).toEqual([0, 0, 0, 0]);
    expect(await left(recent)).toEqual([1, 1, 1, 1]);
  });

  it('never touches an open trip, however old', async () => {
    const sos = await trip('sos', null);
    await TripModel.updateOne({ _id: sos }, { $set: { updatedAt: ago(200) } }, { timestamps: false });
    expect(await purgeExpiredTrips(now)).toBe(0);
    expect(await left(sos)).toEqual([1, 1, 1, 1]);
  });

  it('an ended trip without endedAt falls back to when it was last updated', async () => {
    const legacy = await trip('expired', null);
    await TripModel.updateOne({ _id: legacy }, { $set: { updatedAt: ago(95) } }, { timestamps: false });
    expect(await purgeExpiredTrips(now)).toBe(1);
    expect(await left(legacy)).toEqual([0, 0, 0, 0]);
  });

  it('running twice changes nothing more', async () => {
    await trip('arrived', ago(91));
    expect(await purgeExpiredTrips(now)).toBe(1);
    expect(await purgeExpiredTrips(now)).toBe(0);
  });
});
