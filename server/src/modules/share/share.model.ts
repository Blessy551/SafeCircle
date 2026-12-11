import mongoose, { type Document, Schema, type Types } from 'mongoose';

export interface IShareLinkView {
  at: Date;
  ua: string;
}

export interface IShareLink extends Document {
  tripId: Types.ObjectId;
  /** The recipient: an account's user id or an email-only entry's id (a Contact id on old links). */
  contactId: Types.ObjectId;
  /** The recipient's name when the link was made. Unset on links from before circles were merged. */
  recipientName?: string | null;
  tokenHash: string;
  tokenEnc?: string | null;
  pinHash?: string | null;
  failedPinAttempts: number;
  lockedUntil?: Date | null;
  expiresAt: Date;
  revokedAt?: Date | null;
  views: IShareLinkView[];
  createdAt: Date;
  updatedAt: Date;
}

const shareLinkViewSchema = new Schema<IShareLinkView>(
  {
    at: { type: Date, required: true },
    ua: { type: String, default: '' },
  },
  { _id: false },
);

const shareLinkSchema = new Schema<IShareLink>(
  {
    tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
    contactId: { type: Schema.Types.ObjectId, required: true },
    recipientName: { type: String, default: null },
    tokenHash: { type: String, required: true, unique: true },
    tokenEnc: { type: String, default: null },
    pinHash: { type: String, default: null },
    failedPinAttempts: { type: Number, default: 0 },
    lockedUntil: { type: Date, default: null },
    expiresAt: { type: Date, required: true },
    revokedAt: { type: Date, default: null },
    views: { type: [shareLinkViewSchema], default: [] },
  },
  { timestamps: true },
);

export const ShareLinkModel = mongoose.model<IShareLink>('ShareLink', shareLinkSchema);
