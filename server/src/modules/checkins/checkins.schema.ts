import { z } from 'zod';
import { cancelSosSchema, triggerSosSchema } from '../sos/sos.schema.js';

/** `pin` is needed for "safe", which ends the trip. */
export const answerCheckinSchema = cancelSosSchema.pick({ pin: true, location: true }).extend({
  /** When "help" was tapped; it may have waited offline. */
  pressedAt: triggerSosSchema.shape.pressedAt,
  /**
   * How long the answer waited on the phone before this send. Both ends of that are read from
   * the same clock, so a phone set to the wrong time does not matter.
   */
  queuedForMs: z.number().int().min(0).optional().catch(undefined),
  checkinId: z.string().min(1, 'checkinId is required'),
  answer: z.enum(['safe', 'not_yet', 'help']),
});
