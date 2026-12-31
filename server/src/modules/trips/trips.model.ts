import { privateField } from '../../lib/locationCrypto.js';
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
  /** The circles the traveller saw before an SOS widened the trip to all of them. */
  shownCircleIds?: Types.ObjectId[] | null;
}

export const TRAVEL_MODES = ['walk', 'two_wheeler', 'car', 'bus'] as const;
export type TravelMode = (typeof TRAVEL_MODES)[number];

export interface ITrip extends Document {
  userId: Types.ObjectId;
  /** The circles this trip is shared with. An SOS widens it to every circle of the traveller. */
  circleIds: Types.ObjectId[];
  /** What the traveller picked, kept while an SOS has widened `circleIds`. */
  pickedCircleIds?: Types.ObjectId[] | null;
  /** A member of one of the trip's circles, nudged first when a check-in is missed. */
  buddyUserId?: Types.ObjectId | null;
  origin?: { lat: number; lng: number } | null;
  /** Null when the trip was started without a destination. */
  destination?: { lat: number; lng: number; label: string } | null;
  /** Null when the traveller set no arrival time, which only a trip without a destination allows. */
  expectedArrival?: Date | null;
  /** Optional free-text note from the user, such as the bus they are taking. */
  note?: string | null;
  /** Null for an SOS without a trip, and when the app could not tell. */
  travelMode?: TravelMode | null;
  extensions: number;
  status: TripStatus;
  startedAt: Date;
  endedAt?: Date | null;
  endedReason?: string | null;
  activeCheckinId?: string;
  extensionIds?: string[];
  checkinWindowMs?: number | null;
  enforceSingleTrip?: boolean;
  /** Set when the trip was opened by an SOS pressed with no trip running. */
  emergencySosId?: string | null;
  duress?: TripDuress | null;
  /** Newest location, check-in or status change: a trip quiet for 24 h is stale. */
  lastContactAt?: Date;
  /** Since when the phone reports that its location is switched off or blocked. */
  locationOffAt?: Date;
  lastActivityAt: Date;
  /** When the one "SOS still open" reminder went out. */
  sosReminderAt?: Date | null;
  /** The client id of the last stop of an SOS that kept the trip going, so a retry is answered alike. */
  sosStopId?: string | null;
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
  'duress.shownStatus': { $nin: ['hidden', 'arrived', 'cancelled'] satisfies ShownStatus[] },
};

const tripSchema = new Schema<ITrip>(
  {
    userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
    circleIds: { type: [{ type: Schema.Types.ObjectId, ref: 'Circle' }], default: [], index: true },
    buddyUserId: { type: Schema.Types.ObjectId, ref: 'User', default: null },
    pickedCircleIds: { type: [{ type: Schema.Types.ObjectId, ref: 'Circle' }], default: undefined },
    origin: { ...privateField<ITrip['origin']>('origin'), default: null },
    destination: { ...privateField<ITrip['destination']>('destination'), default: null },
    expectedArrival: { type: Date, default: null },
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
    activeCheckinId: String,
    extensionIds: { type: [String], default: undefined },
    checkinWindowMs: { type: Number, default: null },
    enforceSingleTrip: { type: Boolean, select: false },
    emergencySosId: { type: String, default: undefined },
    lastContactAt: Date,
    locationOffAt: Date,
    lastActivityAt: { type: Date, default: () => new Date() },
    sosReminderAt: { type: Date, default: null },
    sosStopId: { type: String, default: null },
    duress: {
      type: {
        at: { type: Date, required: true },
        shownStatus: { type: String, required: true },
        shownCircleIds: { type: [Schema.Types.ObjectId], default: undefined },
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
      getters: true, virtuals: false,
      transform: (_doc, ret: Record<string, unknown>) => {
        const duress = ret.duress as TripDuress | null | undefined;
        delete ret.enforceSingleTrip;
        delete ret.extensionIds;
        delete ret.activeCheckinId;
        delete ret.lastContactAt;
        delete ret.locationOffAt;
        delete ret.duress;
        // Server bookkeeping; under duress even its name would hint at an SOS.
        delete ret.sosReminderAt;
        delete ret.sosStopId;
        delete ret.pickedCircleIds;
        if (duress) {
          ret.status = duress.shownStatus;
          if (duress.shownCircleIds) ret.circleIds = duress.shownCircleIds;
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
// Older databases may contain overlapping trips. Guard new inserts atomically without
// blocking startup or disclosing an emergency that looks closed to the traveller.
tripSchema.index({ userId: 1, enforceSingleTrip: 1 }, {
  unique: true,
  name: 'one_visible_trip',
  partialFilterExpression: {
    enforceSingleTrip: true,
    status: { $in: OPEN_STATUSES },
    'duress.shownStatus': { $in: [null, ...OPEN_STATUSES] },
  },
});
tripSchema.index({ emergencySosId: 1 }, { unique: true, sparse: true });

export const TripModel = mongoose.model<ITrip>('Trip', tripSchema);
