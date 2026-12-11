import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type JoinedVia = 'owner' | 'invite' | 'code';

export interface ICircleMember {
  userId: Types.ObjectId;
  joinedAt: Date;
  via: JoinedVia;
}

/**
 * A person from an old hand-typed contact list who has no account. They keep getting email
 * alerts, but only about the trips of the circle's owner, who added them. New ones cannot be added.
 */
export interface IEmailOnly {
  _id: Types.ObjectId;
  name: string;
  email: string;
  phone: string;
  relationship: string;
}

/** Everyone in a circle sees the trips shared with it. The creator is the owner and a member too. */
export interface ICircle extends Document {
  name: string;
  ownerId: Types.ObjectId;
  code: string;
  members: ICircleMember[];
  emailOnly: Types.DocumentArray<IEmailOnly & Types.Subdocument>;
  /** Set by scripts/migrate-circles.mjs, so a second run skips what it already did. */
  migratedFrom?: { kind: 'family' | 'circle'; id: Types.ObjectId } | null;
  createdAt: Date;
  updatedAt: Date;
}

const memberSchema = new Schema<ICircleMember>(
  {
    userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
    joinedAt: { type: Date, required: true, default: () => new Date() },
    via: { type: String, enum: ['owner', 'invite', 'code'], required: true },
  },
  { _id: false },
);

const emailOnlySchema = new Schema<IEmailOnly>({
  name: { type: String, required: true, trim: true },
  email: { type: String, required: true, trim: true, lowercase: true },
  phone: { type: String, default: '', trim: true },
  relationship: { type: String, default: '', trim: true },
});

const circleSchema = new Schema<ICircle>(
  {
    name: { type: String, required: true, trim: true, maxlength: 60 },
    ownerId: { type: Schema.Types.ObjectId, ref: 'User', required: true, index: true },
    code: { type: String, required: true, uppercase: true },
    members: { type: [memberSchema], default: [] },
    emailOnly: { type: [emailOnlySchema], default: [] },
    migratedFrom: {
      type: new Schema({ kind: { type: String, enum: ['family', 'circle'] }, id: Schema.Types.ObjectId }, { _id: false }),
      default: null,
    },
  },
  { timestamps: true },
);

circleSchema.index({ 'members.userId': 1 });
// Partial, so the index can be built before scripts/migrate-circles.mjs gives old circles a code.
// The migration builds the same index.
circleSchema.index({ code: 1 }, { unique: true, partialFilterExpression: { code: { $type: 'string' } } });

export const CircleModel = mongoose.model<ICircle>('Circle', circleSchema);
