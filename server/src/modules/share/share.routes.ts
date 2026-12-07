import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { env } from '../../config/env.js';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import * as shareService from './share.service.js';

export const tripShareLinksRouter = Router({ mergeParams: true });
export const sharePublicRouter = Router();

tripShareLinksRouter.use(requireAuth);

tripShareLinksRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    const shareLinks = await shareService.listTripShareLinks(req.userId!, String(req.params.id));
    res.json({ shareLinks });
  } catch (err) {
    next(err);
  }
});

tripShareLinksRouter.delete('/:contactId', async (req: AuthRequest, res, next) => {
  try {
    await shareService.revokeShareLink(req.userId!, String(req.params.id), String(req.params.contactId));
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});

if (env.NODE_ENV !== 'test') {
  sharePublicRouter.use(
    rateLimit({
      windowMs: 60 * 1000,
      limit: 10,
      standardHeaders: 'draft-7',
      legacyHeaders: false,
      message: {
        error: {
          code: 'RATE_LIMITED',
          message: 'Too many attempts. Please wait a minute and try again.',
        },
      },
    }),
  );
}

sharePublicRouter.get('/:token', async (req, res, next) => {
  try {
    const pinHeader = req.headers['x-share-pin'] as string | undefined;
    const ua = (req.headers['user-agent'] as string | undefined) ?? '';
    const data = await shareService.getShareView(req.params.token, pinHeader, ua);
    res.json(data);
  } catch (err) {
    next(err);
  }
});

const respondSchema = z.object({ action: z.enum(['checking', 'reached']) });

sharePublicRouter.post('/:token/respond', async (req, res, next) => {
  try {
    const { action } = respondSchema.parse(req.body);
    const pinHeader = req.headers['x-share-pin'] as string | undefined;
    res.status(201).json(await shareService.respondToShare(req.params.token, pinHeader, action));
  } catch (err) {
    next(err);
  }
});

sharePublicRouter.post('/:token/ack', async (req, res, next) => {
  try {
    const pinHeader = req.headers['x-share-pin'] as string | undefined;
    const result = await shareService.acknowledgeShare(req.params.token, pinHeader);
    res.status(201).json(result);
  } catch (err) {
    next(err);
  }
});
