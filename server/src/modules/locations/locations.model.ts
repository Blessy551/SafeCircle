import mongoose, { type Document, Schema, type Types } from 'mongoose';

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
  lat: { type: Number, required: true },
  lng: { type: Number, required: true },
  accuracy: { type: Number, required: true },
  ts: { type: Date, required: true },
  deleteAt: { type: Date, default: null },
});

locationSchema.index({ tripId: 1, ts: 1 });
locationSchema.index({ tripId: 1, pointId: 1 }, { unique: true });
locationSchema.index({ deleteAt: 1 }, { expireAfterSeconds: 0 });

export const LocationModel = mongoose.model<ILocationPoint>('Location', locationSchema);
