import { z } from 'zod';

const newPassword = z.string().min(8, 'Password must be at least 8 characters').max(128);
const emailedCode = z.string().trim().regex(/^\d{6}$/, 'Enter the 6-digit code');

export const registerSchema = z.object({
  name: z.string().trim().min(1, 'Name is required').max(100),
  email: z.string().trim().email('Valid email is required'),
  phone: z.string().trim().min(6, 'Valid phone number is required').max(20),
  password: newPassword,
  // Sent by app versions that had an "I am 18 or older" checkbox. Accepted and ignored.
  ageConfirmed: z.boolean().optional(),
});

export const loginSchema = z.object({
  email: z.string().trim().email('Valid email is required'),
  password: z.string().min(1, 'Password is required'),
});

/** The password too: the code alone must not verify an account somebody else set the password for. */
export const verifyEmailSchema = loginSchema.extend({
  code: emailedCode,
});

export const forgotPasswordSchema = loginSchema.pick({ email: true });

export const resetPasswordSchema = forgotPasswordSchema.extend({
  code: emailedCode,
  password: newPassword,
});

export const forgotPinSchema = z.object({ password: z.string().min(1, 'Password is required').max(128) });

export const resetPinSchema = forgotPinSchema.extend({
  code: emailedCode,
  safePin: z.string().regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits'),
});

export const refreshSchema = z.object({
  refreshToken: z.string().min(1, 'Refresh token is required'),
});

export const updateMeSchema = z.object({
  name: z.string().trim().min(1).max(100).optional(),
  phone: z.string().trim().min(6).max(20).optional(),
  shakeEnabled: z.boolean().optional(),
  duressPin: z
    .string()
    .regex(/^\d{4,6}$/, 'Duress PIN must be 4 to 6 digits')
    .nullable()
    .optional(),
  safePin: z
    .string()
    .regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits')
    .optional(),
  currentPin: z
    .string()
    .regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits')
    .optional(),
});

export const verifyPinSchema = z.object({
  pin: z.string().regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits'),
});

/** The PIN is optional only for an account that never set one; the service checks. */
export const deleteAccountSchema = z.object({
  password: z.string().min(1).max(200),
  pin: z.string().regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits').optional(),
});

/** POST /me/sign-out. `sosId` is used only if the PIN is the duress PIN. */
export const signOutSchema = z.object({
  sosId: z.string().uuid(),
  pin: verifyPinSchema.shape.pin.optional(),
  location: z.object({ lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180) }).optional(),
  refreshToken: z.string().min(1).optional(),
});
