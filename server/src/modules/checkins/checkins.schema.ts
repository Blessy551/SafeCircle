import { z } from 'zod';
import { cancelSosSchema } from '../sos/sos.schema.js';

/** `pin` is needed for "safe", which ends the trip. */
export const answerCheckinSchema = cancelSosSchema.pick({ pin: true, location: true }).extend({
  checkinId: z.string().min(1, 'checkinId is required'),
  answer: z.enum(['safe', 'not_yet', 'help']),
});
