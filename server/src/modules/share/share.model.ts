import mongoose, { type Document, Schema, type Types } from 'mongoose';

export interface IShareLinkView {
  at: Date;
  ua: string;
}

export interface IShareLink extends Document {
  tripId: Types.ObjectId;
  /** The account this link is for. Exactly one of recipientUserId and emailOnlyId is set on new links. */
  recipientUserId?: Types.ObjectId | null;
  /** The email-only person this link is for. */
  emailOnlyId?: Types.ObjectId | null;
  /** Older links only: a Contact id, or (just after circles were merged) the recipient's id. */
  contactId?: Types.ObjectId | null;
  /** The recipient's name when the link was made. */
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
    recipientUserId: { type: Schema.Types.ObjectId, ref: 'User', default: null },
    emailOnlyId: { type: Schema.Types.ObjectId, default: null },
    contactId: { type: Schema.Types.ObjectId, default: null },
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

// One link per person per trip, so an SOS that adds people can be retried safely.
shareLinkSchema.index(
  { tripId: 1, recipientUserId: 1 },
  { unique: true, partialFilterExpression: { recipientUserId: { $type: 'objectId' } } },
);
shareLinkSchema.index(
  { tripId: 1, emailOnlyId: 1 },
  { unique: true, partialFilterExpression: { emailOnlyId: { $type: 'objectId' } } },
);

/** An open trip's link stays valid this long after its newest activity. */
export const LINK_TTL_MS = 12 * 60 * 60 * 1000;

/** Whoever the link is for, on new and old links alike. */
export function recipientIdOf(link: Pick<IShareLink, 'recipientUserId' | 'emailOnlyId' | 'contactId'>): string {
  return String(link.recipientUserId ?? link.emailOnlyId ?? link.contactId);
}

export const ShareLinkModel = mongoose.model<IShareLink>('ShareLink', shareLinkSchema);
