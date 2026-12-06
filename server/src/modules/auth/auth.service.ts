import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import { env } from '../../config/env.js';
import { DEMO_DOMAIN } from '../../lib/demo.js';
import { AppError } from '../../lib/errors.js';
import { newUuid, sha256 } from '../../lib/ids.js';
import { type IUser, UserModel } from './auth.model.js';

const BCRYPT_ROUNDS = 10;
const ACCESS_TTL_SEC = 15 * 60;
const REFRESH_TTL_SEC = 30 * 24 * 60 * 60;

export interface SafeUser {
  id: string;
  name: string;
  email: string;
  phone: string;
  shakeEnabled: boolean;
  hasDuressPin: boolean;
}

function toSafeUser(user: IUser): SafeUser {
  return {
    id: String(user._id),
    name: user.name,
    email: user.email,
    phone: user.phone,
    shakeEnabled: user.shakeEnabled,
    hasDuressPin: Boolean(user.duressPinHash),
  };
}

function signAccessToken(userId: string): string {
  return jwt.sign({ sub: userId, type: 'access' }, env.JWT_SECRET, {
    expiresIn: ACCESS_TTL_SEC,
  });
}

function signRefreshToken(userId: string): { token: string; expiresAt: Date } {
  const token = jwt.sign({ sub: userId, type: 'refresh', jti: newUuid() }, env.JWT_REFRESH_SECRET, {
    expiresIn: REFRESH_TTL_SEC,
  });
  const expiresAt = new Date(Date.now() + REFRESH_TTL_SEC * 1000);
  return { token, expiresAt };
}

export async function register(input: {
  name: string;
  email: string;
  phone: string;
  password: string;
}): Promise<{ user: SafeUser; accessToken: string; refreshToken: string }> {
  if (input.email.toLowerCase().endsWith(`@${DEMO_DOMAIN}`)) {
    // Reserved for the built-in demo people, which run test scenarios.
    throw new AppError(400, 'EMAIL_RESERVED', 'Use your own email address to create an account.');
  }
  const existing = await UserModel.findOne({ email: input.email.toLowerCase() });
  if (existing) {
    throw new AppError(409, 'EMAIL_IN_USE', 'An account with this email already exists.');
  }

  const passwordHash = await bcrypt.hash(input.password, BCRYPT_ROUNDS);
  const user = new UserModel({
    name: input.name,
    email: input.email.toLowerCase(),
    phone: input.phone,
    passwordHash,
  });

  const accessToken = signAccessToken(String(user._id));
  const refresh = signRefreshToken(String(user._id));
  user.refreshTokens.push({
    tokenHash: sha256(refresh.token),
    expiresAt: refresh.expiresAt,
  });

  await user.save();
  return { user: toSafeUser(user), accessToken, refreshToken: refresh.token };
}

export async function login(input: {
  email: string;
  password: string;
}): Promise<{ user: SafeUser; accessToken: string; refreshToken: string }> {
  const user = await UserModel.findOne({ email: input.email.toLowerCase() });
  if (!user) {
    throw new AppError(401, 'INVALID_CREDENTIALS', 'Email or password is incorrect.');
  }

  const valid = await bcrypt.compare(input.password, user.passwordHash);
  if (!valid) {
    throw new AppError(401, 'INVALID_CREDENTIALS', 'Email or password is incorrect.');
  }

  const now = new Date();
  user.refreshTokens = user.refreshTokens.filter((t) => t.expiresAt > now);

  const accessToken = signAccessToken(String(user._id));
  const refresh = signRefreshToken(String(user._id));
  user.refreshTokens.push({
    tokenHash: sha256(refresh.token),
    expiresAt: refresh.expiresAt,
  });

  await user.save();
  return { user: toSafeUser(user), accessToken, refreshToken: refresh.token };
}

/** Signs in a user without a password. Used only by the demo module. */
export async function issueSession(
  userId: string,
): Promise<{ user: SafeUser; accessToken: string; refreshToken: string }> {
  const user = await UserModel.findById(userId);
  if (!user) {
    throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  }
  const now = new Date();
  user.refreshTokens = user.refreshTokens.filter((t) => t.expiresAt > now);
  const accessToken = signAccessToken(String(user._id));
  const refresh = signRefreshToken(String(user._id));
  user.refreshTokens.push({ tokenHash: sha256(refresh.token), expiresAt: refresh.expiresAt });
  await user.save();
  return { user: toSafeUser(user), accessToken, refreshToken: refresh.token };
}

export async function refreshTokens(
  rawRefreshToken: string,
): Promise<{ accessToken: string; refreshToken: string }> {
  let payload: { sub?: string; type?: string };
  try {
    payload = jwt.verify(rawRefreshToken, env.JWT_REFRESH_SECRET) as {
      sub?: string;
      type?: string;
    };
  } catch {
    throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Your session has expired. Please sign in again.');
  }

  if (!payload.sub || payload.type !== 'refresh') {
    throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Invalid refresh token.');
  }

  const user = await UserModel.findById(payload.sub);
  if (!user) {
    throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Account not found.');
  }

  const tokenHash = sha256(rawRefreshToken);
  const now = new Date();
  const matchIdx = user.refreshTokens.findIndex(
    (t) => t.tokenHash === tokenHash && t.expiresAt > now,
  );

  if (matchIdx === -1) {
    // Reuse or revoked token detected: invalidate all refresh tokens for safety
    user.refreshTokens = [];
    await user.save();
    throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Session is no longer valid. Please sign in again.');
  }

  user.refreshTokens.splice(matchIdx, 1);
  user.refreshTokens = user.refreshTokens.filter((t) => t.expiresAt > now);

  const accessToken = signAccessToken(String(user._id));
  const nextRefresh = signRefreshToken(String(user._id));
  user.refreshTokens.push({
    tokenHash: sha256(nextRefresh.token),
    expiresAt: nextRefresh.expiresAt,
  });

  await user.save();
  return { accessToken, refreshToken: nextRefresh.token };
}

export async function logout(rawRefreshToken: string): Promise<void> {
  try {
    const payload = jwt.verify(rawRefreshToken, env.JWT_REFRESH_SECRET) as { sub?: string };
    if (!payload.sub) return;
    const tokenHash = sha256(rawRefreshToken);
    await UserModel.updateOne(
      { _id: payload.sub },
      { $pull: { refreshTokens: { tokenHash } } },
    );
  } catch {
    // Idempotent logout: ignore already-invalid tokens
  }
}

export async function getMe(userId: string): Promise<SafeUser> {
  const user = await UserModel.findById(userId);
  if (!user) {
    throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  }
  return toSafeUser(user);
}

export async function updateMe(
  userId: string,
  input: {
    name?: string;
    phone?: string;
    shakeEnabled?: boolean;
    duressPin?: string | null;
  },
): Promise<SafeUser> {
  const user = await UserModel.findById(userId);
  if (!user) {
    throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  }

  if (input.name !== undefined) user.name = input.name;
  if (input.phone !== undefined) user.phone = input.phone;
  if (input.shakeEnabled !== undefined) user.shakeEnabled = input.shakeEnabled;
  if (input.duressPin === null) {
    user.duressPinHash = null;
  } else if (input.duressPin !== undefined) {
    user.duressPinHash = await bcrypt.hash(input.duressPin, BCRYPT_ROUNDS);
  }

  await user.save();
  return toSafeUser(user);
}
