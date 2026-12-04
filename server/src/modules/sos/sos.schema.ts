import { z } from 'zod';

export const triggerSosSchema = z.object({
  sosId: z.string().min(1, 'sosId is required'),
  triggeredBy: z.enum(['button', 'shake', 'quiet']).default('button'),
  location: z
    .object({
      lat: z.number().min(-90).max(90),
      lng: z.number().min(-180).max(180),
    })
    .optional(),
});
