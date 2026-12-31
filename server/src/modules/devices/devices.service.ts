import { DeviceTokenModel } from './devices.model.js';

/** One account per phone: a token that belonged to someone else moves to the person signed in now. */
export async function registerDevice(userId: string, token: string): Promise<void> {
  await DeviceTokenModel.updateOne(
    { token },
    { $set: { userId, platform: 'android', lastSeenAt: new Date() } },
    { upsert: true },
  );
}

/** Deletes the token only if it belongs to the caller. */
export async function removeDevice(userId: string, token: string): Promise<void> {
  await DeviceTokenModel.deleteOne({ token, userId });
}
