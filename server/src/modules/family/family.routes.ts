import { Router } from 'express';
import { z } from 'zod';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import * as familyService from './family.service.js';

export const familyRouter = Router();
export const notificationsRouter = Router();

familyRouter.use(requireAuth);
notificationsRouter.use(requireAuth);

const respondSchema = z.object({ action: z.enum(['on_my_way', 'checking', 'reached']) });

familyRouter.get('/status', async (req: AuthRequest, res, next) => {
  try {
    res.json({ people: await familyService.familyStatus(req.userId!) });
  } catch (err) {
    next(err);
  }
});

familyRouter.get('/people/:userId/trip', async (req: AuthRequest, res, next) => {
  try {
    res.json(await familyService.personTrip(req.userId!, String(req.params.userId)));
  } catch (err) {
    next(err);
  }
});

familyRouter.get('/activity', async (req: AuthRequest, res, next) => {
  try {
    res.json(await familyService.activityFeed(req.userId!));
  } catch (err) {
    next(err);
  }
});

familyRouter.post('/people/:userId/respond', async (req: AuthRequest, res, next) => {
  try {
    const { action } = respondSchema.parse(req.body);
    res.status(201).json(await familyService.respondToPerson(req.userId!, String(req.params.userId), action));
  } catch (err) {
    next(err);
  }
});

notificationsRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    res.json(await familyService.listNotifications(req.userId!));
  } catch (err) {
    next(err);
  }
});

notificationsRouter.post('/read', async (req: AuthRequest, res, next) => {
  try {
    await familyService.markAllRead(req.userId!);
    res.status(204).end();
  } catch (err) {
    next(err);
  }
});
