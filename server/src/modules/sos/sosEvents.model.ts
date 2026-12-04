import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type SosTrigger = 'button' | 'shake' | 'quiet';

export interface ISosEvent extends Document {
  sosId: string;
  tripId: Types.ObjectId;
  triggeredBy: SosTrigger;
  location?: { lat: number; lng: number } | null;
  ts: Date;
}

const sosEventSchema = new Schema<ISosEvent>({
  sosId: { type: String, required: true, unique: true },
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
  triggeredBy: { type: String, enum: ['button', 'shake', 'quiet'], required: true },
  location: {
    type: {
      lat: { type: Number, required: true },
      lng: { type: Number, required: true },
    },
    default: null,
    _id: false,
  },
  ts: { type: Date, default: () => new Date(), required: true },
});

export const SosEventModel = mongoose.model<ISosEvent>('SosEvent', sosEventSchema);
