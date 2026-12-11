import { Router } from 'express';
import { env } from '../../config/env.js';

/** GET /app/config: what the installed app needs before sign-in, such as the oldest Android build allowed. */
export const appConfigRouter = Router();

appConfigRouter.get('/config', (_req, res) => {
  res.json({ minAndroidVersionCode: env.MIN_ANDROID_VERSION_CODE });
});
