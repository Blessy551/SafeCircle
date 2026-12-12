import crypto from 'node:crypto';
import bcrypt from 'bcrypt';
import { sendEmail } from '../../alerts/alertWorker.js';
import { renderVerificationEmail } from '../../alerts/templates.js';
import { type Env, env } from '../../config/env.js';
import { AppError } from '../../lib/errors.js';
import { logger } from '../../lib/logger.js';
import { type IUser, UserModel } from './auth.model.js';

const CODE_TTL_MS = 10 * 60 * 1000;
const MAX_CODE_ATTEMPTS = 5;
const RESEND_GAP_MS = 60 * 1000;
const RESEND_WINDOW_MS = 60 * 60 * 1000;
const MAX_RESENDS = 5;

/**
 * Local development with no email service (ALERT_PROVIDER=console): the email only goes to the
 * server log, so the code is also handed back to the app to show on screen. Never in production
 * or tests, where a code must only ever reach the inbox.
 */
export function codeShownInApp(e: Pick<Env, 'NODE_ENV' | 'ALERT_PROVIDER'> = env): boolean {
  return e.NODE_ENV === 'development' && e.ALERT_PROVIDER === 'console';
}

const plural = (n: number, unit: string) => `${n} ${unit}${n === 1 ? '' : 's'}`;

/**
 * Emails a new code to an unverified account; older codes stop working and the wrong-code count
 * starts again. Every code after the first is a resend: one a minute, five an hour. The limits
 * are checked in the same write that stores the code, so parallel requests cannot pass them.
 *
 * `changes` is saved in that write too, for someone who registers again before verifying.
 *
 * The email skips the alert queue, which would keep the code readable in the database.
 * Returns the code only when [codeShownInApp] allows it.
 */
export async function sendCode(
  user: IUser,
  changes: Partial<Pick<IUser, 'name' | 'phone' | 'passwordHash'>> = {},
): Promise<string | undefined> {
  const code = crypto.randomInt(1_000_000).toString().padStart(6, '0');
  const codeHash = await bcrypt.hash(code, 10);
  const now = new Date();
  const isResend = Boolean(user.emailCode?.sentAt);

  const claimed = await UserModel.updateOne(
    {
      _id: user._id,
      emailVerified: false,
      'emailCode.sentAt': isResend ? { $lte: new Date(now.getTime() - RESEND_GAP_MS) } : null,
      // The last five resends are kept, oldest first.
      $or: [
        { [`emailCode.resentAt.${MAX_RESENDS - 1}`]: { $exists: false } },
        { 'emailCode.resentAt.0': { $lte: new Date(now.getTime() - RESEND_WINDOW_MS) } },
      ],
    },
    {
      $set: {
        ...changes,
        'emailCode.hash': codeHash,
        'emailCode.expiresAt': new Date(now.getTime() + CODE_TTL_MS),
        'emailCode.attempts': 0,
        'emailCode.sentAt': now,
      },
      ...(isResend ? { $push: { 'emailCode.resentAt': { $each: [now], $slice: -MAX_RESENDS } } } : {}),
    },
  );
  if (claimed.modifiedCount === 0) throw await whyNotSent(user, now);

  try {
    await sendEmail({ to: user.email, ...renderVerificationEmail(code) });
  } catch (err) {
    logger.error({ err, userId: user._id }, 'Verification email failed');
    // Nothing arrived, so do not make them wait before trying again.
    await UserModel.updateOne(
      { _id: user._id, 'emailCode.hash': codeHash },
      { $unset: { 'emailCode.sentAt': 1 }, $pull: { 'emailCode.resentAt': now } },
    );
    throw new AppError(502, 'EMAIL_NOT_SENT', 'We could not send the email. Check the address and try again.');
  }
  return codeShownInApp() ? code : undefined;
}

async function whyNotSent({ _id }: IUser, now: Date): Promise<AppError> {
  const user = await UserModel.findById(_id);
  if (!user || user.emailVerified) {
    return new AppError(409, 'EMAIL_ALREADY_VERIFIED', 'This email is already verified. Sign in.');
  }
  const sentAt = user.emailCode?.sentAt?.getTime() ?? 0;
  const gapLeft = sentAt + RESEND_GAP_MS - now.getTime();
  if (gapLeft > 0) {
    const secs = Math.ceil(gapLeft / 1000);
    return new AppError(429, 'RESEND_TOO_SOON', `Wait ${plural(secs, 'second')} before asking for a new code.`);
  }
  const oldest = user.emailCode?.resentAt[0]?.getTime() ?? now.getTime();
  const mins = Math.max(1, Math.ceil((oldest + RESEND_WINDOW_MS - now.getTime()) / 60_000));
  return new AppError(429, 'RESEND_LIMIT', `Too many codes sent. Try again in ${plural(mins, 'minute')}.`);
}

/** Marks the account verified if the code is right. Throws otherwise. */
export async function checkCode(user: IUser, code: string): Promise<void> {
  const now = new Date();
  // Count the try before checking it, so parallel guesses cannot get more than five.
  const tried = await UserModel.findOneAndUpdate(
    { _id: user._id, 'emailCode.expiresAt': { $gt: now }, 'emailCode.attempts': { $lt: MAX_CODE_ATTEMPTS } },
    { $inc: { 'emailCode.attempts': 1 } },
    { new: true },
  );
  const locked = new AppError(429, 'CODE_LOCKED', 'Too many wrong codes. Send a new code to continue.');
  const expired = new AppError(400, 'CODE_EXPIRED', 'This code has expired. Send a new code.');
  if (!tried?.emailCode) {
    const fresh = await UserModel.findById(user._id);
    throw (fresh?.emailCode?.attempts ?? 0) >= MAX_CODE_ATTEMPTS ? locked : expired;
  }

  if (!(await bcrypt.compare(code, tried.emailCode.hash))) {
    const left = MAX_CODE_ATTEMPTS - tried.emailCode.attempts;
    if (left <= 0) throw locked;
    throw new AppError(400, 'INVALID_CODE', `That code is not right. ${left} ${left === 1 ? 'try' : 'tries'} left.`);
  }

  // Only if nobody registered this address again, with another password, in the meantime.
  const done = await UserModel.updateOne(
    { _id: user._id, passwordHash: user.passwordHash, 'emailCode.hash': tried.emailCode.hash },
    { $set: { emailVerified: true }, $unset: { emailCode: 1 } },
  );
  if (done.modifiedCount === 0) throw expired;
}

/**
 * Accounts from before email verification have no `emailVerified` field: they count as verified.
 * Runs at every start, before the first request. New accounts always have the field, so this
 * never verifies someone who still has to enter a code.
 */
export async function markExistingUsersVerified(): Promise<number> {
  const res = await UserModel.updateMany(
    { emailVerified: { $exists: false } },
    { $set: { emailVerified: true } },
    { timestamps: false },
  );
  return res.modifiedCount;
}
