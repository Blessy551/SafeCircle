import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { batchLocationsSchema } from './locations.schema.js';
import * as locationsService from './locations.service.js';

export const locationsRouter = Router({ mergeParams: true });

locationsRouter.use(requireAuth);

locationsRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const { points } = batchLocationsSchema.parse(req.body);
    const result = await locationsService.recordLocations(req.userId!, String(req.params.id), points);
    res.status(201).json(result);
  } catch (err) {
    next(err);
  }
});
