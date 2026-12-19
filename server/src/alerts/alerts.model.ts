import { privateField } from '../lib/locationCrypto.js';
import mongoose, { type Document, Schema, type Types } from 'mongoose';

export type AlertReason =
  | 'sos'
  | 'missed_checkin'
  | 'buddy_nudge'
  | 'all_clear'
  | 'trip_started'
  | 'still_unconfirmed'
  | 'sos_reminder'
  | 'sos_stopped';
export type AlertChannel = 'email' | 'sms';
export type AlertStatus = 'pending' | 'retry' | 'sent' | 'failed' | 'skipped';

export interface IAlert extends Document {
  tripId: Types.ObjectId;
  reason: AlertReason;
  /** The email-only person this alert is for (a Contact id on alerts from before circles were merged). */
  contactId?: Types.ObjectId | null;
  /** The account this alert is for. */
  userId?: Types.ObjectId | null;
  channel: AlertChannel;
  to: string;
  subject?: string;
  body: string;
  /** Email only: the HTML part. The text part is `body`. */
  html?: string;
  status: AlertStatus;
  attempts: number;
  nextAttemptAt: Date;
  idempotencyKey: string;
  providerMessageId?: string | null;
  lastError?: string | null;
  createdAt: Date;
  updatedAt: Date;
}

const alertSchema = new Schema<IAlert>(
  {
    tripId: { type: Schema.Types.ObjectId, ref: 'Trip', required: true, index: true },
    reason: {
      type: String,
      enum: ['sos', 'missed_checkin', 'buddy_nudge', 'all_clear', 'trip_started', 'still_unconfirmed', 'sos_reminder', 'sos_stopped'],
      required: true,
    },
    contactId: { type: Schema.Types.ObjectId, ref: 'Contact', default: null },
    userId: { type: Schema.Types.ObjectId, ref: 'User', default: null },
    channel: { type: String, enum: ['email', 'sms'], required: true },
    to: { type: String, required: true },
    subject: privateField<string>('subject'),
    body: privateField<string>('body', true),
    html: privateField<string>('html'),
    status: {
      type: String,
      enum: ['pending', 'retry', 'sent', 'failed', 'skipped'],
      default: 'pending',
      required: true,
    },
    attempts: { type: Number, default: 0 },
    nextAttemptAt: { type: Date, default: () => new Date(), required: true },
    idempotencyKey: { type: String, required: true, unique: true },
    providerMessageId: { type: String, default: null },
    lastError: { type: String, default: null },
  },
  { timestamps: true },
);

alertSchema.index({ status: 1, nextAttemptAt: 1 });

alertSchema.set('toJSON', { getters: true, virtuals: false });

export const AlertModel = mongoose.model<IAlert>('Alert', alertSchema);
