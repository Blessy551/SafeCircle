import { z } from 'zod';

export const nearbyPlacesQuerySchema = z.object({
  lat: z.coerce.number().min(-90).max(90),
  lng: z.coerce.number().min(-180).max(180),
  type: z.enum(['police', 'hospital', 'shop']).default('police'),
  radius: z.coerce.number().min(200).max(5000).default(2000),
});

const lat = z.coerce.number().min(-90).max(90);
const lng = z.coerce.number().min(-180).max(180);

export const searchQuerySchema = z.object({
  q: z.string().trim().min(2).max(120),
  lat: lat.optional(),
  lng: lng.optional(),
});

export const reverseQuerySchema = z.object({ lat, lng });

export const routeQuerySchema = z.object({
  fromLat: lat,
  fromLng: lng,
  toLat: lat,
  toLng: lng,
  profile: z.enum(['foot', 'car']).default('foot'),
});
