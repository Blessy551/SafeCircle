import cors from 'cors';
import express from 'express';
import rateLimit from 'express-rate-limit';
import helmet from 'helmet';
import mongoose from 'mongoose';
import pinoHttpModule from 'pino-http';
const pinoHttp = (pinoHttpModule as unknown as { default?: typeof pinoHttpModule }).default ?? pinoHttpModule;
import { env } from './config/env.js';
import { corsOptions } from './lib/cors.js';
import { errorHandler } from './lib/errors.js';
import { requestIdFrom } from './lib/ids.js';
import { logger } from './lib/logger.js';
import { isSafetyRoute, limiterKey } from './lib/rateLimitRules.js';
import { appConfigRouter } from './modules/app/app.routes.js';
import { authRouter, meRouter } from './modules/auth/auth.routes.js';
import { checkinsRouter } from './modules/checkins/checkins.routes.js';
import { circlesRouter } from './modules/circles/circles.routes.js';
import { contactsRouter } from './modules/contacts/contacts.routes.js';
import { demoRouter } from './modules/demo/demo.routes.js';
import { devicesRouter } from './modules/devices/devices.routes.js';
import { familyRouter, notificationsRouter } from './modules/family/family.routes.js';
import { locationsRouter } from './modules/locations/locations.routes.js';
import { placesRouter } from './modules/places/places.routes.js';
import { routesRouter } from './modules/routes/routes.routes.js';
import { sharePublicRouter, tripShareLinksRouter } from './modules/share/share.routes.js';
import { emergencySosRouter, sosRecipientsRouter, sosRouter } from './modules/sos/sos.routes.js';
import { tripsRouter } from './modules/trips/trips.routes.js';

export function createApp(): express.Express {
  const app = express();

  app.use(helmet());
  app.set('trust proxy', 1);
  app.use(cors(corsOptions));
  app.use(express.json({ limit: '1mb' }));

  app.use(
    (pinoHttp as unknown as (opts: Record<string, unknown>) => express.RequestHandler)({
      logger,
      genReqId: (req: express.Request) => requestIdFrom(req.headers['x-request-id']),
      redact: {
        paths: [
          'req.headers.authorization',
          'req.headers["x-share-pin"]',
          '*.token',
          '*.refreshToken',
          '*.password',
          '*.pin',
        ],
        censor: '[REDACTED]',
      },
      serializers: {
        req(req: { method?: string; url?: string; id?: string }) {
          const safeUrl = req.url?.replace(/\/share\/[^/?]+/, '/share/[REDACTED]');
          return { id: req.id, method: req.method, url: safeUrl };
        },
      },
    }),
  );

  if (env.NODE_ENV !== 'test') {
    app.use(
      rateLimit({
        windowMs: 60 * 1000,
        limit: 100,
        standardHeaders: 'draft-7',
        legacyHeaders: false,
        skip: isSafetyRoute,
        keyGenerator: limiterKey,
        message: {
          error: {
            code: 'RATE_LIMITED',
            message: 'Too many requests. Please wait a minute and try again.',
          },
        },
      }),
    );
  }

  app.get('/health', async (_req, res) => {
    let mongoStatus = 'disconnected';
    if (mongoose.connection.readyState === 1 && mongoose.connection.db) {
      try {
        await mongoose.connection.db.command({ ping: 1 });
        mongoStatus = 'ok';
      } catch (err) {
        // A failed ping must answer, not hang or crash: the deploy check reads this.
        logger.warn({ err }, 'Health check: Mongo ping failed');
        res.status(503).json({ status: 'error', mongo: 'error', ts: new Date().toISOString() });
        return;
      }
    }
    res.json({
      status: 'ok',
      mongo: mongoStatus,
      ts: new Date().toISOString(),
    });
  });

  if (env.NODE_ENV !== 'test') {
    // Slows password guessing and family-code guessing far below the general limit.
    const strict = (limit: number) =>
      rateLimit({
        windowMs: 15 * 60 * 1000,
        limit,
        standardHeaders: 'draft-7',
        legacyHeaders: false,
        message: {
          error: { code: 'RATE_LIMITED', message: 'Too many attempts. Please wait 15 minutes and try again.' },
        },
      });
    // Per IP, and campus Wi-Fi puts many students behind one public IP, so this is looser than
    // a per-person limit would be while still slowing password guessing.
    app.use(['/auth/login', '/auth/register'], strict(50));
    app.use(['/auth/verify-email', '/auth/resend-code'], strict(30));
    app.use(['/me/pin/forgot', '/me/pin/reset'], strict(30));
    app.use(['/auth/forgot-password', '/auth/reset-password'], strict(30));
    // Join codes join at once, so guessing them must stay slow.
    app.use('/circles/join', strict(10));
    // Name search is a directory lookup, so cap how fast anyone can sweep it.
    app.use('/contacts/search', rateLimit({ windowMs: 60 * 1000, limit: 20, standardHeaders: 'draft-7', legacyHeaders: false, message: { error: { code: 'RATE_LIMITED', message: 'Too many searches. Wait a minute and try again.' } } }));
    app.use('/demo/login', strict(60));
  }

  app.use('/app', appConfigRouter);
  app.use('/auth', authRouter);
  app.use('/me/sos', emergencySosRouter);
  app.use('/me/sos-recipients', sosRecipientsRouter);
  app.use('/me/devices', devicesRouter);
  app.use('/me', meRouter);
  app.use('/me/routes', routesRouter);
  app.use('/places', placesRouter);
  app.use('/circles', circlesRouter);
  app.use('/contacts', contactsRouter);
  app.use('/trips', tripsRouter);
  app.use('/trips/:id/locations', locationsRouter);
  app.use('/trips/:id/checkin', checkinsRouter);
  app.use('/trips/:id/sos', sosRouter);
  app.use('/trips/:id/share-links', tripShareLinksRouter);
  app.use('/share', sharePublicRouter);
  app.use('/family', familyRouter);
  app.use('/notifications', notificationsRouter);
  if (env.DEMO_ENABLED) {
    app.use('/demo', demoRouter);
  }

  app.use(errorHandler);
  return app;
}
