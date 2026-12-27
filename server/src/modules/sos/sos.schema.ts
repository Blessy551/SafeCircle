import { z } from 'zod';
import { verifyPinSchema } from '../auth/auth.schema.js';

/**
 * The server builds SOS ids with these prefixes from trip and check-in ids. A client that could
 * send one could take it in advance and make the real one fail, the duress PIN included.
 */
const RESERVED_SOS_ID = /^(duress-|checkin-help-)/;

export const triggerSosSchema = z.object({
  sosId: z
    .string()
    .min(1, 'sosId is required')
    .refine((id) => !RESERVED_SOS_ID.test(id), 'This sosId is reserved.'),
  triggeredBy: z.enum(['button', 'shake', 'quiet']).default('button'),
  location: z
    .object({
      lat: z.number().min(-90).max(90),
      lng: z.number().min(-180).max(180),
    })
    .optional(),
  /** When SOS was pressed; it may have waited offline. A bad value must never block an SOS. */
  pressedAt: z.string().datetime().optional().catch(undefined),
});

/** A missing PIN is left to the service, which answers PIN_REQUIRED. */
export const cancelSosSchema = triggerSosSchema
  .pick({ sosId: true, location: true })
  .extend({ pin: verifyPinSchema.shape.pin.optional() });

/** Stops an SOS on a normal trip and keeps the trip going. stopId is made by the app, for retries. */
export const stopSosSchema = triggerSosSchema
  .pick({ location: true })
  .extend({ stopId: z.string().min(1, 'stopId is required').max(100), pin: verifyPinSchema.shape.pin.optional() });
