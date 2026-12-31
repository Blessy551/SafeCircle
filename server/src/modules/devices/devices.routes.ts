import { Router } from 'express';
import { z } from 'zod';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { registerDevice, removeDevice } from './devices.service.js';

export const devicesRouter = Router();
devicesRouter.use(requireAuth);

const deviceSchema = z.object({ token: z.string().trim().min(1).max(4096) });

devicesRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    await registerDevice(req.userId!, deviceSchema.parse(req.body).token);
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});

devicesRouter.delete('/', async (req: AuthRequest, res, next) => {
  try {
    await removeDevice(req.userId!, deviceSchema.parse(req.body).token);
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});
