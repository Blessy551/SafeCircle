import mongoose, { type Document, Schema } from 'mongoose';

export interface IRefreshTokenEntry {
  tokenHash: string;
  expiresAt: Date;
}

export interface IUser extends Document {
  name: string;
  email: string;
  phone: string;
  passwordHash: string;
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
  },
  { _id: false },
);

const userSchema = new Schema<IUser>(
  {
    name: { type: String, required: true, trim: true },
    email: { type: String, required: true, unique: true, lowercase: true, trim: true },
    phone: { type: String, required: true, trim: true },
    passwordHash: { type: String, required: true },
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
