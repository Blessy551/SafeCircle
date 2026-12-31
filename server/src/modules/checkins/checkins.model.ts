import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type CheckinResult = 'pending' | 'safe' | 'extended' | 'help' | 'missed';

export interface ICheckin extends Document {
  tripId: Types.ObjectId;
  checkinId: string;
  promptedAt: Date;
  respondedAt?: Date | null;
  result: CheckinResult;
  attempt: number;
  /** Why it was asked: 'eta_passed', 'long_trip' for the daily question without an arrival time,
   * or the risk seen on the way ('deviation', 'long_stop'). */
  reason: string;
}

const checkinSchema = new Schema<ICheckin>({
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
  checkinId: { type: String, required: true, unique: true },
  promptedAt: { type: Date, default: () => new Date(), required: true },
  respondedAt: { type: Date, default: null },
  result: {
    type: String,
    enum: ['pending', 'safe', 'extended', 'help', 'missed'],
    default: 'pending',
    required: true,
  },
  attempt: { type: Number, default: 1, required: true },
  reason: { type: String, default: 'eta_passed' },
});

export const CheckinModel = mongoose.model<ICheckin>('Checkin', checkinSchema);
