import { z } from 'zod';

export const answerCheckinSchema = z.object({
  checkinId: z.string().min(1, 'checkinId is required'),
  answer: z.enum(['safe', 'not_yet', 'help']),
});
