import { Router } from 'express';
import { z } from 'zod';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import * as familyService from './family.service.js';

export const familyRouter = Router();
export const notificationsRouter = Router();

familyRouter.use(requireAuth);
notificationsRouter.use(requireAuth);

const createSchema = z.object({ name: z.string().trim().min(1, 'Family name is required').max(60) });
const respondSchema = z.object({ action: z.enum(['on_my_way', 'checking', 'reached']) });
const joinSchema = z.object({ code: z.string().trim().min(4, 'Enter the family code').max(12) });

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

familyRouter.get('/groups', async (req: AuthRequest, res, next) => {
  try {
    res.json({ groups: await familyService.listGroups(req.userId!) });
  } catch (err) {
    next(err);
  }
});

familyRouter.post('/groups', async (req: AuthRequest, res, next) => {
  try {
    const { name } = createSchema.parse(req.body);
    res.status(201).json({ group: await familyService.createGroup(req.userId!, name) });
  } catch (err) {
    next(err);
  }
});

familyRouter.post('/groups/join', async (req: AuthRequest, res, next) => {
  try {
    const { code } = joinSchema.parse(req.body);
    res.json({ group: await familyService.joinGroup(req.userId!, code) });
  } catch (err) {
    next(err);
  }
});

familyRouter.delete('/groups/:id/members/me', async (req: AuthRequest, res, next) => {
  try {
    await familyService.leaveGroup(req.userId!, String(req.params.id));
    res.status(204).end();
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
