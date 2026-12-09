import { z } from 'zod';
import { verifyPinSchema } from '../auth/auth.schema.js';

const contactFields = z.object({
  name: z.string().trim().min(1, 'Contact name is required').max(100),
  relationship: z.string().trim().min(1, 'Relationship is required').max(60),
  email: z.string().trim().email('Valid email is required'),
  phone: z.string().trim().min(6, 'Valid phone number is required').max(20),
  role: z.enum(['watcher', 'responder']).default('watcher'),
});

/**
 * Either an existing account picked from the name search (`userId`; name, email and phone
 * come from that account) or the details typed in by hand.
 */
export const createContactSchema = contactFields
  .partial({ name: true, email: true, phone: true })
  .extend({ userId: z.string().regex(/^[a-f0-9]{24}$/i, 'Invalid account.').optional() })
  .superRefine((v, ctx) => {
    if (v.userId) return;
    const missing = { name: 'Contact name is required', email: 'Valid email is required', phone: 'Valid phone number is required' };
    for (const key of ['name', 'email', 'phone'] as const) {
      if (!v[key]) ctx.addIssue({ code: 'custom', path: [key], message: missing[key] });
    }
  });

export const updateContactSchema = contactFields.partial();

export const searchAccountsSchema = z.object({
  name: z.string().trim().min(3, 'Type at least 3 letters.').max(100),
});

/** Removing someone from a circle needs the safe PIN. */
export const deleteContactSchema = verifyPinSchema;
