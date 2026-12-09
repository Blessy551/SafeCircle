import mongoose, { type Document, Schema, type Types } from 'mongoose';

/** A family group. Every member is equal: anyone can invite with the code, anyone can leave. */
export interface IFamilyGroup extends Document {
  name: string;
  code: string;
  memberIds: Types.ObjectId[];
  createdAt: Date;
  updatedAt: Date;
}

const familyGroupSchema = new Schema<IFamilyGroup>(
  {
    name: { type: String, required: true, trim: true },
    code: { type: String, required: true, unique: true, uppercase: true },
    memberIds: { type: [Schema.Types.ObjectId], ref: 'User', default: [], index: true },
  },
  { timestamps: true },
);

export const FamilyGroupModel = mongoose.model<IFamilyGroup>('FamilyGroup', familyGroupSchema);

export type TripNotificationKind = 'trip_started' | 'sos' | 'missed_checkin' | 'arrived';
export type NotificationKind =
  | TripNotificationKind
  | 'contact_removed'
  | 'circle_invite'
  | 'circle_joined'
  | 'circle_left'
  | 'on_the_way'
  | 'contact_checking'
  | 'contact_reached';

/** In-app notice for someone who follows another person's trips, or for a change to a circle. */
export interface INotification extends Document {
  userId: Types.ObjectId;
  kind: NotificationKind;
  fromUserId: Types.ObjectId;
  tripId: Types.ObjectId | null;
  /** Set for contact responses (on_the_way, contact_checking, contact_reached). */
  contactId: Types.ObjectId | null;
  text: string;
  readAt: Date | null;
  createdAt: Date;
}

const notificationSchema = new Schema<INotification>(
  {
    userId: { type: Schema.Types.ObjectId, ref: 'User', required: true, index: true },
    kind: {
      type: String,
      enum: [
        'trip_started',
        'sos',
        'missed_checkin',
        'arrived',
        'contact_removed',
        'circle_invite',
        'circle_joined',
        'circle_left',
        'on_the_way',
        'contact_checking',
        'contact_reached',
      ],
      required: true,
    },
    fromUserId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
    // Null for notices that are not about a trip (contact_removed).
    tripId: { type: Schema.Types.ObjectId, ref: 'Trip', default: null },
    contactId: { type: Schema.Types.ObjectId, ref: 'Contact', default: null },
    text: { type: String, required: true },
    readAt: { type: Date, default: null },
    // Kept for 30 days.
    createdAt: { type: Date, default: Date.now, expires: 30 * 24 * 60 * 60 },
  },
  { timestamps: false },
);
// One notice per trip event per person (and per contact for on_the_way). Trip-less notices
// are not deduplicated here. Named apart from older indexes so init() does not conflict on
// existing databases; drop `userId_1_kind_1_tripId_1` and `notice_once_per_trip` there if present.
notificationSchema.index(
  { userId: 1, kind: 1, tripId: 1, contactId: 1 },
  {
    unique: true,
    name: 'notice_once_per_trip_contact',
    partialFilterExpression: { tripId: { $type: 'objectId' } },
  },
);

export const NotificationModel = mongoose.model<INotification>('Notification', notificationSchema);
