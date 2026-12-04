import { z } from 'zod';

export const createTripSchema = z.object({
  circleId: z.string().min(1, 'Circle is required'),
  buddyContactId: z.string().min(1).optional().nullable(),
  origin: z
    .object({
      lat: z.number().min(-90).max(90),
      lng: z.number().min(-180).max(180),
    })
    .optional(),
  destination: z.object({
    lat: z.number().min(-90).max(90),
    lng: z.number().min(-180).max(180),
    label: z.string().trim().min(1, 'Destination label is required').max(200),
  }),
  expectedArrival: z.string().datetime({ message: 'Valid UTC ISO expectedArrival is required' }),
  pin: z
    .string()
    .regex(/^\d{4,6}$/, 'Share PIN must be 4 to 6 digits')
    .optional(),
});
