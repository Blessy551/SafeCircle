import bcrypt from 'bcrypt';
import jwt from 'jsonwebtoken';
import { env } from '../../config/env.js';
import { DEMO_DOMAIN, isDemoEmail } from '../../lib/demo.js';
import { AppError } from '../../lib/errors.js';
import { newUuid, sha256 } from '../../lib/ids.js';
import { type IRefreshTokenEntry, type IUser, UserModel } from './auth.model.js';
import { DeviceTokenModel } from '../devices/devices.model.js';
import { checkCode, resetPasswordWithCode, sendCode, sendResetCode } from './emailCode.service.js';

const BCRYPT_ROUNDS = 10;
const ACCESS_TTL_SEC = 15 * 60;
const REFRESH_TTL_SEC = 30 * 24 * 60 * 60;
const MAX_PIN_ATTEMPTS = 5;
const PIN_LOCK_MS = 15 * 60 * 1000;
/** A rotated refresh token still works this long, so parallel refreshes do not look like theft. */
export const REFRESH_REUSE_GRACE_MS = 30 * 1000;

/** The tokens handed out in exchange for this one that were never used themselves. */
function unusedSuccessors(tokens: IRefreshTokenEntry[], tokenHash: string): IRefreshTokenEntry[] {
  const successors = tokens.filter((t) => t.replacesHash === tokenHash);
  return successors.some((t) => t.replacedAt) ? [] : successors;
}

/**
 * A rotated token keeps working for the grace window, and after it for as long as nobody has used
 * what replaced it: then the answer never reached the phone, and it has only the old token.
 */
function stillAccepted(tokens: IRefreshTokenEntry[], token: IRefreshTokenEntry, now: Date): boolean {
  if (token.expiresAt <= now) return false;
  if (!token.replacedAt || now.getTime() - token.replacedAt.getTime() < REFRESH_REUSE_GRACE_MS) return true;
  return unusedSuccessors(tokens, token.tokenHash).length > 0;
}

export interface SafeUser {
  id: string;
  name: string;
  email: string;
  phone: string;
  shakeEnabled: boolean;
  hasDuressPin: boolean;
  hasSafePin: boolean;
}

function toSafeUser(user: IUser): SafeUser {
  return {
    id: String(user._id),
    name: user.name,
    email: user.email,
    phone: user.phone,
    shakeEnabled: user.shakeEnabled,
    hasDuressPin: Boolean(user.duressPinHash),
    hasSafePin: Boolean(user.safePinHash),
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

interface Session {
  user: SafeUser;
  accessToken: string;
  refreshToken: string;
}

/**
 * Creates the account and emails a code. There is no session until the code is entered.
 * An address that was never verified can be registered again, so a typo or a stranger cannot
 * keep it from its owner.
 */
export async function register(input: {
  name: string;
  email: string;
  phone: string;
  password: string;
}): Promise<{ email: string; devCode?: string }> {
  if (input.email.toLowerCase().endsWith(`@${DEMO_DOMAIN}`)) {
    // Reserved for the built-in demo people, which run test scenarios.
    throw new AppError(400, 'EMAIL_RESERVED', 'Use your own email address to create an account.');
  }
  const existing = await UserModel.findOne({ email: input.email.toLowerCase() });
  if (existing?.emailVerified) {
    throw new AppError(409, 'EMAIL_IN_USE', 'An account with this email already exists.');
  }

  const passwordHash = await bcrypt.hash(input.password, BCRYPT_ROUNDS);
  const details = { name: input.name, phone: input.phone, passwordHash };
  if (existing) {
    const devCode = await sendCode(existing, details);
    return { email: existing.email, ...(devCode ? { devCode } : {}) };
  }
  const user = await UserModel.create({ ...details, email: input.email.toLowerCase(), emailVerified: false });
  const devCode = await sendCode(user);
  return { email: user.email, ...(devCode ? { devCode } : {}) };
}

async function checkPassword(input: { email: string; password: string }): Promise<IUser> {
  const user = await UserModel.findOne({ email: input.email.toLowerCase() });
  if (!user) {
    throw new AppError(401, 'INVALID_CREDENTIALS', 'Email or password is incorrect.');
  }

  const valid = await bcrypt.compare(input.password, user.passwordHash);
  if (!valid) {
    throw new AppError(401, 'INVALID_CREDENTIALS', 'Email or password is incorrect.');
  }
  return user;
}

export async function login(input: { email: string; password: string }): Promise<Session> {
  const user = await checkPassword(input);
  if (!user.emailVerified) {
    throw new AppError(403, 'EMAIL_NOT_VERIFIED', 'Verify your email address to sign in.');
  }
  return issueSession(String(user._id));
}

/** Verifies the address and signs in. Repeating it after a lost answer just signs in. */
export async function verifyEmail(input: { email: string; password: string; code: string }): Promise<Session> {
  const user = await checkPassword(input);
  if (!user.emailVerified) await checkCode(user, input.code);
  return issueSession(String(user._id));
}

/** `devCode` only in local development without an email service (see codeShownInApp). */
export async function resendCode(input: { email: string; password: string }): Promise<{ devCode?: string }> {
  const devCode = await sendCode(await checkPassword(input));
  return devCode ? { devCode } : {};
}

/** Demo people cannot receive mail and are shared, so their password never changes. */
async function findForReset(email: string): Promise<IUser | null> {
  return isDemoEmail(email) ? null : UserModel.findOne({ email: email.toLowerCase() });
}

/** `devCode` only in local development without an email service (see codeShownInApp). */
export async function forgotPassword(email: string): Promise<{ devCode?: string }> {
  const devCode = await sendResetCode(await findForReset(email));
  return devCode ? { devCode } : {};
}

/** Sets a new password with the emailed code, and signs in. */
export async function resetPassword(input: { email: string; code: string; password: string }): Promise<Session> {
  const user = await findForReset(input.email);
  await resetPasswordWithCode(user, input.code, await bcrypt.hash(input.password, BCRYPT_ROUNDS));
  // Every phone is signed out, so none may keep getting notices. This one registers again.
  await DeviceTokenModel.deleteMany({ userId: user!._id });
  return issueSession(String(user!._id));
}

/** Signs in a user without checking anything. The caller must have done that. */
export async function issueSession(userId: string): Promise<Session> {
  const user = await UserModel.findById(userId);
  if (!user) {
    throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  }
  const now = new Date();
  const tokens = [...user.refreshTokens];
  user.refreshTokens = tokens.filter((t) => stillAccepted(tokens, t, now));
  const accessToken = signAccessToken(String(user._id));
  const refresh = signRefreshToken(String(user._id));
  user.refreshTokens.push({ tokenHash: sha256(refresh.token), expiresAt: refresh.expiresAt, replacedAt: null });
  await user.save();
  return { user: toSafeUser(user), accessToken, refreshToken: refresh.token };
}

export async function refreshTokens(
  rawRefreshToken: string,
): Promise<{ accessToken: string; refreshToken: string }> {
  let payload: { sub?: string; type?: string };
  try {
    payload = jwt.verify(rawRefreshToken, env.JWT_REFRESH_SECRET, { algorithms: ['HS256'] }) as {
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
  // Sessions handed out while demo mode was on must not outlive it.
  if (!env.DEMO_ENABLED && isDemoEmail(user.email)) {
    throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Demo accounts are no longer available.');
  }

  const tokenHash = sha256(rawRefreshToken);
  const now = new Date();
  const match = user.refreshTokens.find((t) => t.tokenHash === tokenHash);
  if (!match || !stillAccepted(user.refreshTokens, match, now)) {
    // Unknown token, or one whose replacement is in use: treat it as stolen and end every session.
    await UserModel.updateOne({ _id: user._id }, { $set: { refreshTokens: [] } });
    await DeviceTokenModel.deleteMany({ userId: user._id });
    throw new AppError(401, 'INVALID_REFRESH_TOKEN', 'Session is no longer valid. Please sign in again.');
  }

  // Each step is atomic, so parallel refreshes with the same token (several pollers, two tabs)
  // all keep the new token they were given. A token rotated moments ago still gets a fresh pair.
  if (!match.replacedAt) {
    await UserModel.updateOne(
      { _id: user._id },
      { $set: { 'refreshTokens.$[t].replacedAt': now } },
      { arrayFilters: [{ 't.tokenHash': tokenHash, 't.replacedAt': null }] },
    );
  } else if (now.getTime() - match.replacedAt.getTime() >= REFRESH_REUSE_GRACE_MS) {
    // The earlier answer was lost. Its tokens end here, so if someone does hold one, using it
    // shows up as theft.
    const lost = unusedSuccessors(user.refreshTokens, tokenHash).map((t) => t.tokenHash);
    await UserModel.updateOne({ _id: user._id }, { $pull: { refreshTokens: { tokenHash: { $in: lost } } } });
    await UserModel.updateOne(
      { _id: user._id },
      { $set: { 'refreshTokens.$[t].replacedAt': now } },
      { arrayFilters: [{ 't.tokenHash': tokenHash }] },
    );
  }

  const accessToken = signAccessToken(String(user._id));
  const nextRefresh = signRefreshToken(String(user._id));
  await UserModel.updateOne(
    { _id: user._id },
    {
      $push: {
        refreshTokens: {
          tokenHash: sha256(nextRefresh.token), expiresAt: nextRefresh.expiresAt, replacedAt: null, replacesHash: tokenHash,
        },
      },
    },
  );
  await pruneRefreshTokens(String(user._id), now);
  return { accessToken, refreshToken: nextRefresh.token };
}

/** Drops the tokens that no longer work. */
async function pruneRefreshTokens(userId: string, now: Date): Promise<void> {
  const user = await UserModel.findById(userId).select('refreshTokens');
  if (!user) return;
  const dead = user.refreshTokens.filter((t) => !stillAccepted(user.refreshTokens, t, now)).map((t) => t.tokenHash);
  if (dead.length === 0) return;
  await UserModel.updateOne({ _id: userId }, { $pull: { refreshTokens: { tokenHash: { $in: dead } } } });
}

export async function logout(rawRefreshToken: string): Promise<void> {
  try {
    const payload = jwt.verify(rawRefreshToken, env.JWT_REFRESH_SECRET, { algorithms: ['HS256'] }) as { sub?: string };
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

export type PinOutcome =
  | { kind: 'ok'; mode: 'cancel' | 'duress' }
  | { kind: 'wrong'; attemptsLeft: number }
  | { kind: 'locked'; lockedUntilMs: number };

/**
 * Checks a PIN against the safe PIN (and the duress PIN) and keeps the failed-attempt
 * counter. An attempt is claimed before the PIN is compared, so guesses sent in parallel
 * cannot all be checked before the lockout is set.
 */
async function attemptPin(userId: string, pin: string): Promise<PinOutcome> {
  const user = await UserModel.findById(userId);
  if (!user) {
    throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  }
  if (!user.safePinHash) {
    throw new AppError(409, 'PIN_NOT_SET', 'Set a PIN first.');
  }

  const now = new Date();
  if (user.pinLockedUntil && user.pinLockedUntil <= now) {
    await UserModel.updateOne(
      { _id: user._id, pinLockedUntil: { $lte: now } },
      { $set: { pinFailedAttempts: 0, pinLockedUntil: null } },
    );
    user.pinFailedAttempts = 0;
    user.pinLockedUntil = null;
  }
  if (user.pinLockedUntil && user.pinLockedUntil > now) {
    return { kind: 'locked', lockedUntilMs: user.pinLockedUntil.getTime() };
  }

  const claimed = await UserModel.findOneAndUpdate(
    { _id: user._id, pinLockedUntil: null, pinFailedAttempts: { $not: { $gte: MAX_PIN_ATTEMPTS } } },
    { $inc: { pinFailedAttempts: 1 } },
    { new: true },
  );
  if (!claimed) return lockPin(String(user._id), now);

  const isSafe = await bcrypt.compare(pin, user.safePinHash);
  const isDuress = !isSafe && user.duressPinHash ? await bcrypt.compare(pin, user.duressPinHash) : false;
  if (isSafe || isDuress) {
    await UserModel.updateOne({ _id: user._id }, { $set: { pinFailedAttempts: 0, pinLockedUntil: null } });
    return { kind: 'ok', mode: isSafe ? 'cancel' : 'duress' };
  }

  if (claimed.pinFailedAttempts < MAX_PIN_ATTEMPTS) {
    return { kind: 'wrong', attemptsLeft: MAX_PIN_ATTEMPTS - claimed.pinFailedAttempts };
  }
  return lockPin(String(user._id), now);
}

/** Locks the PIN, or reports the lock that is already there. */
async function lockPin(userId: string, now: Date): Promise<PinOutcome> {
  await UserModel.updateOne(
    { _id: userId, $or: [{ pinLockedUntil: null }, { pinLockedUntil: { $lte: now } }] },
    { $set: { pinLockedUntil: new Date(now.getTime() + PIN_LOCK_MS) } },
  );
  const fresh = await UserModel.findById(userId).select('pinLockedUntil');
  const lockedUntil = fresh?.pinLockedUntil ?? new Date(now.getTime() + PIN_LOCK_MS);
  return { kind: 'locked', lockedUntilMs: lockedUntil.getTime() };
}

export async function verifyPin(
  userId: string,
  pin: string,
): Promise<{ ok: true; mode: 'cancel' | 'duress' } | { ok: false; attemptsLeft: number } | { ok: false; lockedUntilMs: number }> {
  const outcome = await attemptPin(userId, pin);
  if (outcome.kind === 'ok') return { ok: true, mode: outcome.mode };
  if (outcome.kind === 'wrong') return { ok: false, attemptsLeft: outcome.attemptsLeft };
  return { ok: false, lockedUntilMs: outcome.lockedUntilMs };
}

/**
 * Guards an action that needs a PIN. Returns which PIN it was; a missing, wrong or locked PIN
 * throws. Only a wrong PIN counts toward the lockout.
 */
export async function requirePin(userId: string, pin: string | undefined): Promise<'safe' | 'duress'> {
  if (!pin) throw new AppError(403, 'PIN_REQUIRED', 'Enter your PIN.');
  const outcome = await attemptPin(userId, pin);
  if (outcome.kind === 'locked') {
    const mins = Math.max(1, Math.ceil((outcome.lockedUntilMs - Date.now()) / 60_000));
    throw new AppError(
      429,
      'PIN_LOCKED',
      `Too many wrong PINs. Try again in ${mins} ${mins === 1 ? 'minute' : 'minutes'}.`,
    );
  }
  if (outcome.kind === 'wrong') {
    const left = outcome.attemptsLeft;
    throw new AppError(403, 'INVALID_PIN', `Incorrect PIN. ${left} ${left === 1 ? 'try' : 'tries'} left.`);
  }
  return outcome.mode === 'duress' ? 'duress' : 'safe';
}

/** Changing a PIN while a safe PIN exists needs the current safe PIN, so a stolen phone cannot reset it. */
async function requireCurrentPin(userId: string, currentPin: string | undefined): Promise<void> {
  const denied = new AppError(403, 'CURRENT_PIN_REQUIRED', 'Enter your current PIN to change this.');
  if (!currentPin) throw denied;
  const outcome = await attemptPin(userId, currentPin);
  if (outcome.kind === 'locked') {
    throw new AppError(429, 'PIN_LOCKED', 'Too many wrong PIN attempts. Try again later.');
  }
  if (outcome.kind !== 'ok' || outcome.mode !== 'cancel') throw denied;
}

export async function updateMe(
  userId: string,
  input: {
    name?: string;
    phone?: string;
    shakeEnabled?: boolean;
    duressPin?: string | null;
    safePin?: string;
    currentPin?: string;
  },
): Promise<SafeUser> {
  const user = await UserModel.findById(userId);
  if (!user) {
    throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  }

  const changesPin = input.safePin !== undefined || input.duressPin !== undefined;
  if (changesPin && user.safePinHash) {
    await requireCurrentPin(userId, input.currentPin);
  }

  if (input.safePin !== undefined && input.safePin === input.duressPin) {
    throw new AppError(400, 'PIN_CONFLICT', 'Your safe PIN and duress PIN must be different.');
  }
  if (input.safePin !== undefined && user.duressPinHash && input.duressPin === undefined) {
    if (await bcrypt.compare(input.safePin, user.duressPinHash)) {
      throw new AppError(400, 'PIN_CONFLICT', 'Your safe PIN and duress PIN must be different.');
    }
  }
  if (typeof input.duressPin === 'string' && input.safePin === undefined && user.safePinHash) {
    if (await bcrypt.compare(input.duressPin, user.safePinHash)) {
      throw new AppError(400, 'PIN_CONFLICT', 'Your safe PIN and duress PIN must be different.');
    }
  }

  if (input.name !== undefined) user.name = input.name;
  if (input.phone !== undefined) user.phone = input.phone;
  if (input.shakeEnabled !== undefined) user.shakeEnabled = input.shakeEnabled;
  if (input.duressPin === null) {
    user.duressPinHash = null;
  } else if (input.duressPin !== undefined) {
    user.duressPinHash = await bcrypt.hash(input.duressPin, BCRYPT_ROUNDS);
  }
  if (input.safePin !== undefined) {
    user.safePinHash = await bcrypt.hash(input.safePin, BCRYPT_ROUNDS);
    user.pinFailedAttempts = 0;
    user.pinLockedUntil = null;
  }

  await user.save();
  return toSafeUser(user);
}
