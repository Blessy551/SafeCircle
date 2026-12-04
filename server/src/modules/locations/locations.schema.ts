import { z } from 'zod';

export const locationPointSchema = z.object({
  pointId: z.string().min(1),
  lat: z.number().min(-90).max(90),
  lng: z.number().min(-180).max(180),
  accuracy: z.number().min(0),
  ts: z.string().datetime(),
});

export const batchLocationsSchema = z.object({
  points: z.array(locationPointSchema).min(1).max(200),
});
