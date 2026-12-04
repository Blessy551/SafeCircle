import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { createCircleSchema, updateCircleSchema } from './circles.schema.js';
import * as circlesService from './circles.service.js';

export const circlesRouter = Router();

circlesRouter.use(requireAuth);

circlesRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    const circles = await circlesService.listCircles(req.userId!);
    res.json({ circles });
  } catch (err) {
    next(err);
  }
});

circlesRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const { name } = createCircleSchema.parse(req.body);
    const circle = await circlesService.createCircle(req.userId!, name);
    res.status(201).json({ circle });
  } catch (err) {
    next(err);
  }
});

circlesRouter.put('/:id', async (req: AuthRequest, res, next) => {
  try {
    const { name } = updateCircleSchema.parse(req.body);
    const circle = await circlesService.updateCircle(req.userId!, String(req.params.id), name);
    res.json({ circle });
  } catch (err) {
    next(err);
  }
});

circlesRouter.delete('/:id', async (req: AuthRequest, res, next) => {
  try {
    await circlesService.deleteCircle(req.userId!, String(req.params.id));
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});
