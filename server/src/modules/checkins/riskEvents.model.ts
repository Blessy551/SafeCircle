import mongoose, { type Document, Schema, type Types } from 'mongoose';

export interface IRiskEvent extends Document {
  tripId: Types.ObjectId;
  type: 'deviation' | 'long_stop';
  detectedAt: Date;
  details: Record<string, unknown>;
}

const riskEventSchema = new Schema<IRiskEvent>({
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
  type: { type: String, enum: ['deviation', 'long_stop'], required: true },
  detectedAt: { type: Date, default: () => new Date(), required: true },
  details: { type: Schema.Types.Mixed, default: {} },
});

export const RiskEventModel = mongoose.model<IRiskEvent>('RiskEvent', riskEventSchema);
