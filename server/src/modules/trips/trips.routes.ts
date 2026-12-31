import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { endTripWithPin } from './endTrip.service.js';
import { createTripSchema, endTripSchema, heartbeatSchema } from './trips.schema.js';
import * as tripsService from './trips.service.js';

export const tripsRouter = Router();

tripsRouter.use(requireAuth);

tripsRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = createTripSchema.parse(req.body);
    const result = await tripsService.startTrip(req.userId!, data);
    res.status(201).json(result);
  } catch (err) {
    next(err);
  }
});

tripsRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    const trips = await tripsService.listTrips(req.userId!);
    res.json({ trips });
  } catch (err) {
    next(err);
  }
});

tripsRouter.get('/:id', async (req: AuthRequest, res, next) => {
  try {
    const trip = await tripsService.getTrip(req.userId!, String(req.params.id));
    res.json({ trip });
  } catch (err) {
    next(err);
  }
});

tripsRouter.post('/:id/heartbeat', async (req: AuthRequest, res, next) => {
  try {
    const { locationOff } = heartbeatSchema.parse(req.body ?? {});
    res.json(await tripsService.recordContact(req.userId!, String(req.params.id), locationOff));
  } catch (err) {
    next(err);
  }
});

tripsRouter.post('/:id/arrive', async (req: AuthRequest, res, next) => {
  try {
    const data = endTripSchema.parse(req.body ?? {});
    const { trip } = await endTripWithPin(req.userId!, String(req.params.id), 'arrived', data);
    res.json({ trip });
  } catch (err) {
    next(err);
  }
});

tripsRouter.post('/:id/cancel', async (req: AuthRequest, res, next) => {
  try {
    const data = endTripSchema.parse(req.body ?? {});
    const { trip } = await endTripWithPin(req.userId!, String(req.params.id), 'cancelled', data);
    res.json({ trip });
  } catch (err) {
    next(err);
  }
});

tripsRouter.delete('/:id', async (req: AuthRequest, res, next) => {
  try {
    await tripsService.deleteTrip(req.userId!, String(req.params.id));
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});
