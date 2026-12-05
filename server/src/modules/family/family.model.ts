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

export type NotificationKind = 'trip_started' | 'sos' | 'missed_checkin' | 'arrived';

/** In-app notice for someone who follows another person's trips. */
export interface INotification extends Document {
  userId: Types.ObjectId;
  kind: NotificationKind;
  fromUserId: Types.ObjectId;
  tripId: Types.ObjectId;
  text: string;
  readAt: Date | null;
  createdAt: Date;
}

const notificationSchema = new Schema<INotification>(
  {
    userId: { type: Schema.Types.ObjectId, ref: 'User', required: true, index: true },
    kind: { type: String, enum: ['trip_started', 'sos', 'missed_checkin', 'arrived'], required: true },
    fromUserId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
    tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true },
    text: { type: String, required: true },
    readAt: { type: Date, default: null },
    // Kept for 30 days.
    createdAt: { type: Date, default: Date.now, expires: 30 * 24 * 60 * 60 },
  },
  { timestamps: false },
);
notificationSchema.index({ userId: 1, kind: 1, tripId: 1 }, { unique: true });

export const NotificationModel = mongoose.model<INotification>('Notification', notificationSchema);
