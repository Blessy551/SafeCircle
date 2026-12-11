import mongoose, { type Document, Schema, type Types } from 'mongoose';

/**
 * Legacy hand-typed contacts. Nothing creates them any more: scripts/migrate-circles.mjs turns them
 * into circle members, invites or email-only people. Kept so share links made before the
 * migration still show the right name until they expire.
 */
export type ContactRole = 'watcher' | 'responder';

export interface IContact extends Document {
  circleId: Types.ObjectId;
  name: string;
  relationship: string;
  email: string;
  phone: string;
  role: ContactRole;
  createdAt: Date;
  updatedAt: Date;
}

const contactSchema = new Schema<IContact>(
  {
    circleId: { type: Schema.Types.ObjectId, ref: 'Circle', required: true, index: true },
    name: { type: String, required: true, trim: true },
    relationship: { type: String, required: true, trim: true },
    email: { type: String, required: true, trim: true, lowercase: true },
    phone: { type: String, required: true, trim: true },
    role: { type: String, enum: ['watcher', 'responder'], default: 'watcher', required: true },
  },
  { timestamps: true },
);

export const ContactModel = mongoose.model<IContact>('Contact', contactSchema);
