import { z } from 'zod';

export const createCircleSchema = z.object({
  name: z.string().trim().min(1, 'Circle name is required').max(80),
});

export const updateCircleSchema = z.object({
  name: z.string().trim().min(1, 'Circle name is required').max(80),
});
