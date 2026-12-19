import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { verifyPinSchema } from '../auth/auth.schema.js';
import { confirmSafety } from '../trips/endTrip.service.js';
import { sosRecipientPhones } from '../trips/followers.service.js';
import { cancelSosSchema, stopSosSchema, triggerSosSchema } from './sos.schema.js';
import * as sosService from './sos.service.js';

export const sosRouter = Router({ mergeParams: true });

sosRouter.use(requireAuth);

sosRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = triggerSosSchema.parse(req.body);
    const result = await sosService.triggerTripSos(req.userId!, String(req.params.id), data);
    res.status(result.deduplicated ? 200 : 201).json(result);
  } catch (err) {
    next(err);
  }
});

/** POST /trips/:id/sos/stop: stops the SOS with the PIN; the trip keeps going. */
sosRouter.post('/stop', async (req: AuthRequest, res, next) => {
  try {
    const data = stopSosSchema.parse(req.body ?? {});
    res.json(await sosService.stopTripSos(req.userId!, String(req.params.id), data));
  } catch (err) {
    next(err);
  }
});

/** SOS with no trip running: POST /me/sos. */
export const emergencySosRouter = Router();

emergencySosRouter.use(requireAuth);

emergencySosRouter.post('/safe', async (req: AuthRequest, res, next) => {
  try {
    const { pin } = verifyPinSchema.parse(req.body);
    res.json(await confirmSafety(req.userId!, pin));
  } catch (err) {
    next(err);
  }
});

emergencySosRouter.post('/cancel', async (req: AuthRequest, res, next) => {
  try {
    const data = cancelSosSchema.parse(req.body);
    res.json(await sosService.cancelSos(req.userId!, data));
  } catch (err) {
    next(err);
  }
});

emergencySosRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = triggerSosSchema.parse(req.body);
    const result = await sosService.triggerEmergencySos(req.userId!, data);
    res.status(result.deduplicated ? 200 : 201).json(result);
  } catch (err) {
    next(err);
  }
});

/**
 * GET /me/sos-recipients: the phones an SOS reaches, for the app's SMS fallback when it has no
 * data. Only the caller's own list.
 */
export const sosRecipientsRouter = Router();

sosRecipientsRouter.get('/', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    res.json({ phones: await sosRecipientPhones(req.userId!) });
  } catch (err) {
    next(err);
  }
});
