import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import * as directions from './directions.service.js';
import { nearbyPlacesQuerySchema, reverseQuerySchema, routeQuerySchema, searchQuerySchema } from './places.schema.js';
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

placesRouter.get('/search', async (req: AuthRequest, res, next) => {
  try {
    res.json({ results: await directions.searchPlaces(searchQuerySchema.parse(req.query)) });
  } catch (err) {
    next(err);
  }
});

placesRouter.get('/reverse', async (req: AuthRequest, res, next) => {
  try {
    res.json({ place: await directions.reverseGeocode(reverseQuerySchema.parse(req.query)) });
  } catch (err) {
    next(err);
  }
});

placesRouter.get('/route', async (req: AuthRequest, res, next) => {
  try {
    res.json(await directions.walkingRoute(routeQuerySchema.parse(req.query)));
  } catch (err) {
    next(err);
  }
});
