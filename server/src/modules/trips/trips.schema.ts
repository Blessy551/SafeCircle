import { z } from 'zod';
import { cancelSosSchema } from '../sos/sos.schema.js';
import { TRAVEL_MODES } from './trips.model.js';

/** The PIN, and where the traveller is, which the circle needs if it was the duress PIN. */
export const endTripSchema = cancelSosSchema.pick({ pin: true, location: true });

export const createTripSchema = z.object({
  // The service answers an empty list with NO_FOLLOWERS, which the app shows as is.
  circleIds: z.array(z.string().min(1)).max(20, 'Pick at most 20 circles.').optional(),
  /**
   * Sent only by apps from before trips could have several circles. Such a request is refused
   * with UPDATE_REQUIRED (its buddy would be lost), so these are read only to recognise it.
   */
  circleId: z.string().min(1).optional().nullable(),
  buddyContactId: z.string().min(1).optional().nullable(),
  buddyUserId: z.string().min(1).optional().nullable(),
  origin: z
    .object({
      lat: z.number().min(-90).max(90),
      lng: z.number().min(-180).max(180),
    })
    .optional(),
  /** Left out for a trip started without a destination. */
  destination: z
    .object({
      lat: z.number().min(-90).max(90),
      lng: z.number().min(-180).max(180),
      label: z.string().trim().min(1, 'Destination label is required').max(200),
    })
    .nullish(),
  /** Optional only for a trip without a destination. */
  expectedArrival: z
    .string()
    .datetime({ message: 'Valid UTC ISO expectedArrival is required' })
    .refine((v) => Date.parse(v) > Date.now(), {
      message: 'Expected arrival must be in the future.',
    })
    .refine((v) => Date.parse(v) <= Date.now() + 24 * 60 * 60 * 1000, {
      message: 'Expected arrival must be within the next 24 hours.',
    })
    .nullish(),
  note: z.string().trim().max(280, 'Trip note must be 280 characters or fewer').optional(),
  travelMode: z.enum(TRAVEL_MODES).optional(),
  pin: z
    .string()
    .regex(/^\d{4,6}$/, 'Share PIN must be 4 to 6 digits')
    .optional(),
}).refine((trip) => !trip.destination || trip.expectedArrival, {
  path: ['expectedArrival'],
  message: 'A trip with a destination needs an expected arrival time.',
});

/** App versions before this one send no body. */
export const heartbeatSchema = z.object({ locationOff: z.boolean().optional() });
