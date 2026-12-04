import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { nearbyPlacesQuerySchema } from './places.schema.js';
import * as placesService from './places.service.js';

export const placesRouter = Router();

placesRouter.use(requireAuth);

placesRouter.get('/nearby', async (req: AuthRequest, res, next) => {
  try {
    const query = nearbyPlacesQuerySchema.parse(req.query);
    const result = await placesService.findNearbyPlaces(query);
    res.json(result);
  } catch (err) {
    next(err);
  }
});
