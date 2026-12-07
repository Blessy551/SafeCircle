import mongoose, { type Document, Schema, type Types } from 'mongoose';

/** What the contact said: on the way (the original ack), checking on them, or reached them. */
export type ResponseKind = 'on_my_way' | 'checking' | 'reached';

/** The latest response of one contact on one trip. */
export interface IResponderAck extends Document {
  tripId: Types.ObjectId;
  contactId: Types.ObjectId;
  contactName: string;
  kind: ResponseKind;
  at: Date;
}

const responderAckSchema = new Schema<IResponderAck>({
  tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
  contactId: { type: Schema.Types.ObjectId, ref: 'Contact', required: true },
  contactName: { type: String, required: true },
  kind: { type: String, enum: ['on_my_way', 'checking', 'reached'], default: 'on_my_way', required: true },
  at: { type: Date, default: () => new Date(), required: true },
});

responderAckSchema.index({ tripId: 1, contactId: 1 }, { unique: true });

export const ResponderAckModel = mongoose.model<IResponderAck>(
  'ResponderAck',
  responderAckSchema,
);
