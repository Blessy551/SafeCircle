import { z } from 'zod';
import { verifyPinSchema } from '../auth/auth.schema.js';

const name = z.string().trim().min(1, 'Circle name is required').max(60, 'Use 60 characters or fewer');

export const createCircleSchema = z.object({ name });
export const updateCircleSchema = z.object({ name });
export const joinCircleSchema = z.object({
  code: z.string().trim().min(6, 'Enter the 6-character code').max(12, 'Enter the 6-character code'),
});
export const inviteSchema = z.object({ userId: z.string().regex(/^[a-f0-9]{24}$/i, 'Invalid account.') });
/** Destructive owner actions need the PIN: missing or malformed is a 400, the service checks the rest. */
export const pinBodySchema = verifyPinSchema;
