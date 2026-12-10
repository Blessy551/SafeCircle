import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type TripStatus =
  | 'active'
  | 'checkin_due'
  | 'alert'
  | 'sos'
  | 'arrived'
  | 'cancelled'
  | 'expired';

export const OPEN_STATUSES: TripStatus[] = ['active', 'checkin_due', 'alert', 'sos'];

/** What the traveller's own screen shows. 'hidden': a trip they must not see at all. */
export type ShownStatus = TripStatus | 'hidden';

/**
 * Set when the duress PIN was used. The trip itself stays in `sos` for everyone who follows it,
 * while the traveller keeps seeing `shownStatus`, as if the PIN had done what it seemed to do.
 * Cleared when the safe PIN really ends the trip.
 */
export interface TripDuress {
  at: Date;
  shownStatus: ShownStatus;
}

export const TRAVEL_MODES = ['walk', 'two_wheeler', 'car', 'bus'] as const;
export type TravelMode = (typeof TRAVEL_MODES)[number];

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
  /** Null for an SOS without a trip, and when the app could not tell. */
  travelMode?: TravelMode | null;
  extensions: number;
  status: TripStatus;
  startedAt: Date;
  endedAt?: Date | null;
  endedReason?: string | null;
  checkinWindowMs?: number | null;
  /** Set when the trip was opened by an SOS pressed with no trip running. */
  emergencySosId?: string | null;
  duress?: TripDuress | null;
  createdAt: Date;
  updatedAt: Date;
}

function isOpen(status: ShownStatus): boolean {
  return status !== 'hidden' && OPEN_STATUSES.includes(status);
}

/** The status the traveller sees, which differs from `status` only under duress. */
export function shownStatus(trip: Pick<ITrip, 'status' | 'duress'>): ShownStatus {
  return trip.duress?.shownStatus ?? trip.status;
}

/** True when the traveller sees this trip as still running. */
export function isShownOpen(trip: Pick<ITrip, 'status' | 'duress'>): boolean {
  return isOpen(shownStatus(trip));
}

/** Query for trips the traveller sees as still running. */
export const SHOWN_OPEN = {
  status: { $in: OPEN_STATUSES },
  'duress.shownStatus': { $nin: ['hidden', 'arrived', 'cancelled'] },
};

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
    travelMode: { type: String, enum: [...TRAVEL_MODES, null], default: null },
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
    duress: {
      type: {
        at: { type: Date, required: true },
        shownStatus: { type: String, required: true },
      },
      default: undefined,
      _id: false,
    },
  },
  {
    timestamps: true,
    // Trips are only sent as JSON to their owner, so duress is masked here, where no route can
    // forget it. Followers get their own summaries, built from the real fields.
    toJSON: {
      transform: (_doc, ret: Record<string, unknown>) => {
        const duress = ret.duress as TripDuress | null | undefined;
        delete ret.duress;
        if (duress) {
          ret.status = duress.shownStatus;
          ret.updatedAt = duress.at;
          if (!isOpen(duress.shownStatus)) {
            ret.endedAt = duress.at;
            ret.endedReason = duress.shownStatus;
          }
        }
        return ret;
      },
    },
  },
);

tripSchema.index({ userId: 1, status: 1 });
tripSchema.index({ emergencySosId: 1 }, { unique: true, sparse: true });

export const TripModel = mongoose.model<ITrip>('Trip', tripSchema);
