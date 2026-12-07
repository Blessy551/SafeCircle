import { z } from 'zod';
import { verifyPinSchema } from '../auth/auth.schema.js';

export const createContactSchema = z.object({
  name: z.string().trim().min(1, 'Contact name is required').max(100),
  relationship: z.string().trim().min(1, 'Relationship is required').max(60),
  email: z.string().trim().email('Valid email is required'),
  phone: z.string().trim().min(6, 'Valid phone number is required').max(20),
  role: z.enum(['watcher', 'responder']).default('watcher'),
});

export const updateContactSchema = createContactSchema.partial();

/** Removing someone from a circle needs the safe PIN. */
export const deleteContactSchema = verifyPinSchema;
