import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { answerCheckinSchema } from './checkins.schema.js';
import * as checkinsService from './checkins.service.js';

export const checkinsRouter = Router({ mergeParams: true });

checkinsRouter.use(requireAuth);

checkinsRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = answerCheckinSchema.parse(req.body);
    const result = await checkinsService.answerCheckin(req.userId!, String(req.params.id), data);
    res.json(result);
  } catch (err) {
    next(err);
  }
});
