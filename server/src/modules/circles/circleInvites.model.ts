import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type InviteStatus = 'pending' | 'accepted' | 'declined';

/** Sent when a circle owner adds a contact who has an account. Accepting makes the circle mutual. */
export interface ICircleInvite extends Document {
  circleId: Types.ObjectId;
  inviterId: Types.ObjectId;
  inviteeId: Types.ObjectId;
  status: InviteStatus;
  createdAt: Date;
}

const circleInviteSchema = new Schema<ICircleInvite>({
  circleId: { type: Schema.Types.ObjectId, ref: 'Circle', required: true },
  inviterId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
  inviteeId: { type: Schema.Types.ObjectId, ref: 'User', required: true, index: true },
  status: { type: String, enum: ['pending', 'accepted', 'declined'], default: 'pending', required: true },
  createdAt: { type: Date, default: () => new Date(), required: true },
});

circleInviteSchema.index({ circleId: 1, inviteeId: 1 }, { unique: true });

export const CircleInviteModel = mongoose.model<ICircleInvite>('CircleInvite', circleInviteSchema);
