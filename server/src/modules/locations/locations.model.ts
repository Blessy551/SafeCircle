import { privateField } from '../../lib/locationCrypto.js';
import mongoose, { type Document, Schema, type Types } from 'mongoose';

/** A fix rougher than this says little about where someone is. */
export const MAX_ACCURACY_METERS = 100;

export interface ILocationPoint extends Document {
  tripId: Types.ObjectId;
  pointId: string;
  lat: number;
  lng: number;
  accuracy: number;
  ts: Date;
  deleteAt?: Date | null;
}

const locationSchema = new Schema<ILocationPoint>({
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true },
  pointId: { type: String, required: true },
  lat: privateField<number>('lat', true),
  lng: privateField<number>('lng', true),
  accuracy: { type: Number, required: true },
  ts: { type: Date, required: true },
  deleteAt: { type: Date, default: null },
});

locationSchema.index({ tripId: 1, ts: 1 });
locationSchema.index({ tripId: 1, pointId: 1 }, { unique: true });
locationSchema.index({ deleteAt: 1 }, { expireAfterSeconds: 0 });

locationSchema.set('toJSON', { getters: true, virtuals: false });

export const LocationModel = mongoose.model<ILocationPoint>('Location', locationSchema);
