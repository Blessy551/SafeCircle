import mongoose, { type Document, Schema, type Types } from 'mongoose';

/** A phone that gets push notifications for the account signed in on it. */
export interface IDeviceToken extends Document {
  userId: Types.ObjectId;
  token: string;
  platform: 'android';
  lastSeenAt: Date;
}

const deviceTokenSchema = new Schema<IDeviceToken>({
  userId: { type: Schema.Types.ObjectId, ref: 'User', required: true, index: true },
  token: { type: String, required: true, unique: true },
  platform: { type: String, enum: ['android'], default: 'android' },
  lastSeenAt: { type: Date, required: true },
});

export const DeviceTokenModel = mongoose.model<IDeviceToken>('DeviceToken', deviceTokenSchema);
