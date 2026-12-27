import { privateField } from '../../lib/locationCrypto.js';
import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type SosTrigger = 'button' | 'shake' | 'quiet';

export interface ISosEvent extends Document {
  sosId: string;
  tripId: Types.ObjectId;
  triggeredBy: SosTrigger;
  location?: { lat: number; lng: number } | null;
  ts: Date;
  /** Set when the traveller stopped this SOS with the safe PIN; a late replay must not raise it again. */
  stoppedAt?: Date | null;
}

const sosEventSchema = new Schema<ISosEvent>({
  sosId: { type: String, required: true, unique: true },
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
  triggeredBy: { type: String, enum: ['button', 'shake', 'quiet'], required: true },
  location: { ...privateField('location'), default: null },
  ts: { type: Date, default: () => new Date(), required: true },
  stoppedAt: { type: Date, default: null },
});

sosEventSchema.set('toJSON', { getters: true, virtuals: false });

export const SosEventModel = mongoose.model<ISosEvent>('SosEvent', sosEventSchema);
