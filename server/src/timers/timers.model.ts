import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type TimerType =
  | 'eta_due'
  | 'checkin_reprompt'
  | 'checkin_buddy'
  | 'checkin_alert'
  | 'alert_repeat'
  | 'trip_expire'
  | 'trip_stale'
  | 'stall_check'
  | 'alert_dispatch';

export type TimerStatus = 'pending' | 'claimed' | 'done' | 'cancelled' | 'failed';

export interface ITimer extends Document {
  type: TimerType;
  tripId: Types.ObjectId;
  dueAt: Date;
  status: TimerStatus;
  claimedAt?: Date | null;
  attempts: number;
  lastError?: string | null;
  payload: Record<string, unknown>;
  createdAt: Date;
  updatedAt: Date;
}

const timerSchema = new Schema<ITimer>(
  {
    type: {
      type: String,
      enum: [
        'eta_due',
        'checkin_reprompt',
        'checkin_buddy',
        'checkin_alert',
        'alert_repeat',
        'trip_expire',
        'trip_stale',
        'stall_check',
        'alert_dispatch',
      ],
      required: true,
    },
    tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
    dueAt: { type: Date, required: true },
    status: {
      type: String,
      enum: ['pending', 'claimed', 'done', 'cancelled', 'failed'],
      default: 'pending',
      required: true,
    },
    claimedAt: { type: Date, default: null },
    attempts: { type: Number, default: 0 },
    lastError: { type: String, default: null },
    payload: { type: Schema.Types.Mixed, default: {} },
  },
  { timestamps: true },
);

timerSchema.index({ status: 1, dueAt: 1 });

export const TimerModel = mongoose.model<ITimer>('Timer', timerSchema);
