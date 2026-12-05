import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { triggerSosSchema } from './sos.schema.js';
import * as sosService from './sos.service.js';

export const sosRouter = Router({ mergeParams: true });

sosRouter.use(requireAuth);

sosRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = triggerSosSchema.parse(req.body);
    const result = await sosService.triggerSos(req.userId!, String(req.params.id), data);
    res.status(result.deduplicated ? 200 : 201).json(result);
  } catch (err) {
    next(err);
  }
});

/** SOS with no trip running: POST /me/sos. */
export const emergencySosRouter = Router();

emergencySosRouter.use(requireAuth);

emergencySosRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = triggerSosSchema.parse(req.body);
    const result = await sosService.triggerEmergencySos(req.userId!, data);
    res.status(result.deduplicated ? 200 : 201).json(result);
  } catch (err) {
    next(err);
  }
});
