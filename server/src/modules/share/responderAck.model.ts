import mongoose, { type Document, Schema, type Types } from 'mongoose';

export interface IResponderAck extends Document {
  tripId: Types.ObjectId;
  contactId: Types.ObjectId;
  contactName: string;
  at: Date;
}

const responderAckSchema = new Schema<IResponderAck>({
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
  contactId: { type: Schema.Types.ObjectId, ref: 'Contact', required: true },
  contactName: { type: String, required: true },
  at: { type: Date, default: () => new Date(), required: true },
});

responderAckSchema.index({ tripId: 1, contactId: 1 }, { unique: true });

export const ResponderAckModel = mongoose.model<IResponderAck>(
  'ResponderAck',
  responderAckSchema,
);
