import bcrypt from 'bcrypt';
import { AppError } from '../../lib/errors.js';
import { isDemoEmail } from '../../lib/demo.js';
import { OPEN_STATUSES, SHOWN_OPEN, TripModel } from '../trips/trips.model.js';
import { type IUser, UserModel } from './auth.model.js';
import { pinCodeNotSent, resetPinWithCode, sendPinResetCode, wrongPinCode } from './emailCode.service.js';

const BCRYPT_ROUNDS = 10;

async function checkOwner(userId: string, password: string): Promise<IUser> {
  const user = await UserModel.findById(userId);
  if (!user) throw new AppError(404, 'USER_NOT_FOUND', 'Account not found.');
  if (!(await bcrypt.compare(password, user.passwordHash))) {
    throw new AppError(403, 'WRONG_PASSWORD', 'That password is not right.');
  }
  // Shared by every visitor and without an inbox.
  if (isDemoEmail(user.email)) throw new AppError(403, 'DEMO_ACCOUNT', 'A demo account cannot do this.');
  if (!user.safePinHash) throw new AppError(409, 'PIN_NOT_SET', 'Set a PIN first.');
  return user;
}

/**
 * The safe PIN ends trips and stops an SOS, so it cannot be replaced while one is open: someone
 * who took the phone could use it to do that. A silent SOS looks ended to the traveller, so it
 * fails with `hidden`, an everyday error that does not give it away.
 */
async function requireNoOpenTrip(user: IUser, hidden: () => AppError): Promise<void> {
  if (await TripModel.exists({ userId: user._id, ...SHOWN_OPEN })) {
    throw new AppError(409, 'TRIP_OPEN', 'You can choose a new PIN once your trip or SOS is over.');
  }
  if (await TripModel.exists({ userId: user._id, status: { $in: OPEN_STATUSES } })) throw hidden();
}

/** `devCode` only in local development without an email service (see codeShownInApp). */
export async function forgotPin(userId: string, password: string): Promise<{ devCode?: string }> {
  const user = await checkOwner(userId, password);
  await requireNoOpenTrip(user, pinCodeNotSent);
  const devCode = await sendPinResetCode(user);
  return devCode ? { devCode } : {};
}

export async function resetPin(userId: string, input: { password: string; code: string; safePin: string }): Promise<void> {
  const user = await checkOwner(userId, input.password);
  await requireNoOpenTrip(user, wrongPinCode);
  if (user.duressPinHash && (await bcrypt.compare(input.safePin, user.duressPinHash))) {
    throw new AppError(400, 'PIN_CONFLICT', 'Your safe PIN and duress PIN must be different.');
  }
  await resetPinWithCode(user, input.code, await bcrypt.hash(input.safePin, BCRYPT_ROUNDS));
}
