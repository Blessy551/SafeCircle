import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type TripStatus =
  | 'active'
  | 'checkin_due'
  | 'alert'
  | 'sos'
  | 'arrived'
  | 'cancelled'
  | 'expired';

export interface ITrip extends Document {
  userId: Types.ObjectId;
  /** Null when only family members follow the trip. */
  circleId: Types.ObjectId | null;
  buddyContactId?: Types.ObjectId | null;
  origin?: { lat: number; lng: number } | null;
  destination: {
    lat: number;
    lng: number;
    label: string;
  };
  expectedArrival: Date;
  /** Optional free-text note from the user, such as the bus they are taking. */
  note?: string | null;
  extensions: number;
  status: TripStatus;
  startedAt: Date;
  endedAt?: Date | null;
  endedReason?: string | null;
  checkinWindowMs?: number | null;
  /** Set when the trip was opened by an SOS pressed with no trip running. */
  emergencySosId?: string | null;
  createdAt: Date;
  updatedAt: Date;
}

const tripSchema = new Schema<ITrip>(
  {
    userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
    circleId: { type: Schema.Types.ObjectId, ref: 'Circle', default: null },
    buddyContactId: { type: Schema.Types.ObjectId, ref: 'Contact', default: null },
    origin: {
      type: {
        lat: { type: Number, required: true },
        lng: { type: Number, required: true },
      },
      default: null,
      _id: false,
    },
    destination: {
      lat: { type: Number, required: true },
      lng: { type: Number, required: true },
      label: { type: String, required: true, trim: true },
    },
    expectedArrival: { type: Date, required: true },
    note: { type: String, trim: true, maxlength: 280, default: null },
    extensions: { type: Number, default: 0 },
    status: {
      type: String,
      enum: ['active', 'checkin_due', 'alert', 'sos', 'arrived', 'cancelled', 'expired'],
      default: 'active',
      required: true,
    },
    startedAt: { type: Date, default: () => new Date(), required: true },
    endedAt: { type: Date, default: null },
    endedReason: { type: String, default: null },
    checkinWindowMs: { type: Number, default: null },
    emergencySosId: { type: String, default: undefined },
  },
  { timestamps: true },
);

tripSchema.index({ userId: 1, status: 1 });
tripSchema.index({ emergencySosId: 1 }, { unique: true, sparse: true });

export const TripModel = mongoose.model<ITrip>('Trip', tripSchema);
