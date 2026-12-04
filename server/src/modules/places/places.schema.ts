import { z } from 'zod';

export const nearbyPlacesQuerySchema = z.object({
  lat: z.coerce.number().min(-90).max(90),
  lng: z.coerce.number().min(-180).max(180),
  type: z.enum(['police', 'hospital', 'shop']).default('police'),
  radius: z.coerce.number().min(200).max(5000).default(2000),
});
