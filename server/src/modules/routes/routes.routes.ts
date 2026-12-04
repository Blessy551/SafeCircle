import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import * as routesService from './routes.service.js';

export const routesRouter = Router();

routesRouter.use(requireAuth);

routesRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    const routes = await routesService.listRouteProfiles(req.userId!);
    res.json({ routes });
  } catch (err) {
    next(err);
  }
});

routesRouter.delete('/', async (req: AuthRequest, res, next) => {
  try {
    const deleted = await routesService.deleteRouteProfiles(req.userId!);
    res.json({ deleted });
  } catch (err) {
    next(err);
  }
});
