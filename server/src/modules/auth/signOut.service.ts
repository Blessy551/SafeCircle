import { AppError } from '../../lib/errors.js';
import { cancelSos } from '../sos/sos.service.js';
import { SHOWN_OPEN, TripModel } from '../trips/trips.model.js';
import { UserModel } from './auth.model.js';
import { logout } from './auth.service.js';

/**
 * Ends this session. While a trip is on the traveller's screen it needs the PIN, so whoever
 * takes the phone cannot quietly stop the sharing. The duress PIN signs out the same way and
 * alerts the circle silently; a wrong PIN throws and stays signed in.
 *
 * A PIN that is sent is always checked: the app also asks for it while an SOS is still waiting
 * to send, which the server has no trip for.
 */
export async function signOut(
  userId: string,
  input: { sosId: string; pin?: string; location?: { lat: number; lng: number }; refreshToken?: string },
): Promise<void> {
  const hasPin = await UserModel.exists({ _id: userId, safePinHash: { $ne: null } });
  if (hasPin) {
    if (input.pin) await cancelSos(userId, input);
    else if (await TripModel.exists({ userId, ...SHOWN_OPEN })) {
      throw new AppError(403, 'PIN_REQUIRED', 'Enter your PIN to sign out during a trip.');
    }
  }
  if (input.refreshToken) await logout(input.refreshToken);
}
