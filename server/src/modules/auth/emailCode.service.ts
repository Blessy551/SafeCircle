import crypto from 'node:crypto';
import bcrypt from 'bcrypt';
import { sendEmail } from '../../alerts/alertWorker.js';
import { type EmailContent, renderPasswordResetEmail, renderPinResetEmail, renderVerificationEmail } from '../../alerts/templates.js';
import { type Env, env } from '../../config/env.js';
import { AppError } from '../../lib/errors.js';
import { logger } from '../../lib/logger.js';
import { type IEmailCode, type IUser, UserModel } from './auth.model.js';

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

/**
 * With ALERT_PROVIDER=console in production nothing can reach an inbox. Say so, instead of
 * telling someone to check their email for a code that never left the server.
 */
export function requireEmailService(e: Pick<Env, 'NODE_ENV' | 'ALERT_PROVIDER'> = env): void {
  if (e.NODE_ENV === 'production' && e.ALERT_PROVIDER === 'console') {
    logger.error('A code was requested but ALERT_PROVIDER=console sends no email');
    throw new AppError(503, 'EMAIL_NOT_SET_UP', 'Safe Circle cannot send emails right now. Please try again later.');
  }
}

/** Where a code is kept: to prove the address, to choose a new password, or a new safe PIN. */
type CodeField = 'emailCode' | 'passwordReset' | 'pinReset';

const plural = (n: number, unit: string) => `${n} ${unit}${n === 1 ? '' : 's'}`;

/**
 * Stores a new code; older codes stop working and the wrong-code count starts again. Every code
 * after the first is a resend: one a minute, five an hour. The limits are checked in the same
 * write that stores the code, so parallel requests cannot pass them.
 *
 * `filter` must also match, and `changes` is saved in that write too. False when nothing was stored.
 */
async function storeCode(
  user: IUser,
  field: CodeField,
  codeHash: string,
  now: Date,
  filter: Partial<Pick<IUser, 'emailVerified'>> = {},
  changes: Partial<Pick<IUser, 'name' | 'phone' | 'passwordHash'>> = {},
): Promise<boolean> {
  const isResend = Boolean(user[field]?.sentAt);
  const claimed = await UserModel.updateOne(
    {
      _id: user._id,
      ...filter,
      [`${field}.sentAt`]: isResend ? { $lte: new Date(now.getTime() - RESEND_GAP_MS) } : null,
      // The last five resends are kept, oldest first.
      $or: [
        { [`${field}.resentAt.${MAX_RESENDS - 1}`]: { $exists: false } },
        { [`${field}.resentAt.0`]: { $lte: new Date(now.getTime() - RESEND_WINDOW_MS) } },
      ],
    },
    {
      $set: {
        ...changes,
        [`${field}.hash`]: codeHash,
        [`${field}.expiresAt`]: new Date(now.getTime() + CODE_TTL_MS),
        [`${field}.attempts`]: 0,
        [`${field}.sentAt`]: now,
      },
      ...(isResend ? { $push: { [`${field}.resentAt`]: { $each: [now], $slice: -MAX_RESENDS } } } : {}),
    },
  );
  return claimed.modifiedCount > 0;
}

/**
 * Emails a stored code. It skips the alert queue, which would keep the code readable in the
 * database. When sending fails, the next try does not have to wait.
 */
async function emailCode(user: IUser, field: CodeField, codeHash: string, now: Date, email: EmailContent): Promise<boolean> {
  try {
    await sendEmail({ to: user.email, ...email });
    return true;
  } catch (err) {
    logger.error({ err, userId: user._id, field }, 'Code email failed');
    await UserModel.updateOne(
      { _id: user._id, [`${field}.hash`]: codeHash },
      { $unset: { [`${field}.sentAt`]: 1 }, $pull: { [`${field}.resentAt`]: now } },
    );
    return false;
  }
}

/** Counts a try before the code is checked, so parallel guesses cannot get more than five. */
async function takeTry(user: IUser, field: CodeField): Promise<IEmailCode | undefined> {
  const tried = await UserModel.findOneAndUpdate(
    { _id: user._id, [`${field}.expiresAt`]: { $gt: new Date() }, [`${field}.attempts`]: { $lt: MAX_CODE_ATTEMPTS } },
    { $inc: { [`${field}.attempts`]: 1 } },
    { new: true },
  );
  return tried?.[field];
}

const newCode = () => crypto.randomInt(1_000_000).toString().padStart(6, '0');

/**
 * Emails a new code to an unverified account.
 *
 * `changes` is for someone who registers again before verifying.
 * Returns the code only when [codeShownInApp] allows it.
 */
export async function sendCode(
  user: IUser,
  changes: Partial<Pick<IUser, 'name' | 'phone' | 'passwordHash'>> = {},
): Promise<string | undefined> {
  requireEmailService();
  const code = newCode();
  const codeHash = await bcrypt.hash(code, 10);
  const now = new Date();
  if (!(await storeCode(user, 'emailCode', codeHash, now, { emailVerified: false }, changes))) {
    throw await whyNotSent(user, now);
  }
  if (!(await emailCode(user, 'emailCode', codeHash, now, renderVerificationEmail(code)))) {
    throw new AppError(502, 'EMAIL_NOT_SENT', 'We could not send the email. Check the address and try again.');
  }
  return codeShownInApp() ? code : undefined;
}

/**
 * Emails a code for choosing a new password. The answer is the same whether or not the address
 * has an account (`user` is null then), a limit was hit or the email failed, so it never tells a
 * stranger who uses SafeCircle. The email is therefore not waited for; a failure is logged.
 */
export async function sendResetCode(user: IUser | null): Promise<string | undefined> {
  requireEmailService();
  const code = newCode();
  const codeHash = await bcrypt.hash(code, 10);
  const now = new Date();
  if (!user || !(await storeCode(user, 'passwordReset', codeHash, now))) return undefined;
  emailCode(user, 'passwordReset', codeHash, now, renderPasswordResetEmail(code)).catch((err) =>
    logger.error({ err, userId: user._id }, 'Could not record a failed password reset email'),
  );
  return codeShownInApp() ? code : undefined;
}

/**
 * Sets the new password if the code is right, and ends every session: whoever knew the old
 * password is signed out. The code came from the inbox, so it verifies the address too.
 * The PINs stay as they are. Every failure gives the same answer, see [sendResetCode].
 */
export async function resetPasswordWithCode(user: IUser | null, code: string, passwordHash: string): Promise<void> {
  const tried = user ? await takeTry(user, 'passwordReset') : undefined;
  if (user && tried && (await bcrypt.compare(code, tried.hash))) {
    const done = await UserModel.updateOne(
      { _id: user._id, 'passwordReset.hash': tried.hash },
      {
        $set: { passwordHash, emailVerified: true, refreshTokens: [] },
        $unset: { passwordReset: 1, emailCode: 1 },
      },
    );
    if (done.modifiedCount > 0) return;
  }
  throw new AppError(
    400,
    'INVALID_RESET_CODE',
    'That code is wrong or has expired. After 5 wrong tries you need a new code.',
  );
}

export const pinCodeNotSent = () =>
  new AppError(502, 'EMAIL_NOT_SENT', 'We could not send the email. Please try again later.');
export const wrongPinCode = () =>
  new AppError(400, 'INVALID_RESET_CODE', 'That code is wrong or has expired. After 5 wrong tries you need a new code.');

/** Emails a signed-in user a code for choosing a new safe PIN. Older codes stop working. */
export async function sendPinResetCode(user: IUser): Promise<string | undefined> {
  requireEmailService();
  const code = newCode();
  const codeHash = await bcrypt.hash(code, 10);
  const now = new Date();
  if (!(await storeCode(user, 'pinReset', codeHash, now))) {
    throw new AppError(429, 'RESEND_TOO_SOON', 'Too many codes sent. Wait a few minutes and try again.');
  }
  if (!(await emailCode(user, 'pinReset', codeHash, now, renderPinResetEmail(code)))) throw pinCodeNotSent();
  return codeShownInApp() ? code : undefined;
}

/** Saves the new safe PIN if the code is right, and unlocks the PIN. The code works once. */
export async function resetPinWithCode(user: IUser, code: string, safePinHash: string): Promise<void> {
  const tried = await takeTry(user, 'pinReset');
  if (tried && (await bcrypt.compare(code, tried.hash))) {
    const done = await UserModel.updateOne(
      { _id: user._id, 'pinReset.hash': tried.hash },
      { $set: { safePinHash, pinFailedAttempts: 0, pinLockedUntil: null }, $unset: { pinReset: 1 } },
    );
    if (done.modifiedCount > 0) return;
  }
  throw wrongPinCode();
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
  const tried = await takeTry(user, 'emailCode');
  const locked = new AppError(429, 'CODE_LOCKED', 'Too many wrong codes. Send a new code to continue.');
  const expired = new AppError(400, 'CODE_EXPIRED', 'This code has expired. Send a new code.');
  if (!tried) {
    const fresh = await UserModel.findById(user._id);
    throw (fresh?.emailCode?.attempts ?? 0) >= MAX_CODE_ATTEMPTS ? locked : expired;
  }

  if (!(await bcrypt.compare(code, tried.hash))) {
    const left = MAX_CODE_ATTEMPTS - tried.attempts;
    if (left <= 0) throw locked;
    throw new AppError(400, 'INVALID_CODE', `That code is not right. ${left} ${left === 1 ? 'try' : 'tries'} left.`);
  }

  // Only if nobody registered this address again, with another password, in the meantime.
  const done = await UserModel.updateOne(
    { _id: user._id, passwordHash: user.passwordHash, 'emailCode.hash': tried.hash },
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
