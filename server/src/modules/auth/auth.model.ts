import mongoose, { type Document, Schema } from 'mongoose';

export interface IRefreshTokenEntry {
  tokenHash: string;
  expiresAt: Date;
  /** Set when the token was rotated. It stays usable for a short grace window. */
  replacedAt?: Date | null;
  /** The token this one replaced. Until this one is used, that one still works. */
  replacesHash?: string | null;
}

/** An emailed code: to prove the address, or to choose a new password. Removed once used. */
export interface IEmailCode {
  hash: string;
  expiresAt: Date;
  attempts: number;
  /** When the latest code went out. Unset when sending it failed. */
  sentAt?: Date;
  /** The last resends, oldest first. The first code is not one. */
  resentAt: Date[];
}

export interface IUser extends Document {
  connectionReadAt?: Date;
  name: string;
  email: string;
  phone: string;
  passwordHash: string;
  emailVerified: boolean;
  emailCode?: IEmailCode;
  passwordReset?: IEmailCode;
  pinReset?: IEmailCode;
  duressPinHash?: string | null;
  safePinHash?: string | null;
  pinFailedAttempts: number;
  pinLockedUntil?: Date | null;
  shakeEnabled: boolean;
  refreshTokens: IRefreshTokenEntry[];
  createdAt: Date;
  updatedAt: Date;
}

const refreshTokenSchema = new Schema<IRefreshTokenEntry>(
  {
    tokenHash: { type: String, required: true },
    expiresAt: { type: Date, required: true },
    replacedAt: { type: Date, default: null },
    replacesHash: { type: String, default: null },
  },
  { _id: false },
);

const emailCodeSchema = new Schema<IEmailCode>(
  {
    hash: { type: String, required: true },
    expiresAt: { type: Date, required: true },
    attempts: { type: Number, default: 0 },
    sentAt: { type: Date },
    resentAt: { type: [Date], default: [] },
  },
  { _id: false },
);

const userSchema = new Schema<IUser>(
  {
    connectionReadAt: { type: Date, select: false },
    name: { type: String, required: true, trim: true },
    email: { type: String, required: true, unique: true, lowercase: true, trim: true },
    phone: { type: String, required: true, trim: true },
    passwordHash: { type: String, required: true },
    emailVerified: { type: Boolean, default: false, required: true },
    emailCode: { type: emailCodeSchema, default: undefined },
    passwordReset: { type: emailCodeSchema, default: undefined },
    pinReset: { type: emailCodeSchema, default: undefined },
    duressPinHash: { type: String, default: null },
    safePinHash: { type: String, default: null },
    pinFailedAttempts: { type: Number, default: 0 },
    pinLockedUntil: { type: Date, default: null },
    shakeEnabled: { type: Boolean, default: true },
    refreshTokens: { type: [refreshTokenSchema], default: [] },
  },
  { timestamps: true },
);

export const UserModel = mongoose.model<IUser>('User', userSchema);
