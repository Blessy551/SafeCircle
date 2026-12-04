import { env } from '../config/env.js';

const extraOrigins = env.CORS_ORIGINS.split(',')
  .map((s) => s.trim().replace(/\/$/, ''))
  .filter(Boolean);
const allowed = new Set([env.WEB_BASE_URL.replace(/\/$/, ''), ...extraOrigins]);
const localDev = /^http:\/\/(localhost|127\.0\.0\.1):\d+$/;

/**
 * Browsers send an Origin header. Allow the circle web view (WEB_BASE_URL), anything
 * listed in CORS_ORIGINS (for example the deployed Flutter website), and, outside
 * production only, any localhost port (flutter run picks a random one).
 * Requests with no Origin (curl, server-to-server) are not browser requests.
 */
export function isOriginAllowed(origin: string | undefined): boolean {
  if (!origin) return true;
  if (allowed.has(origin)) return true;
  return env.NODE_ENV !== 'production' && localDev.test(origin);
}

export const corsOptions = {
  origin: (
    origin: string | undefined,
    callback: (err: Error | null, allow?: boolean) => void,
  ): void => callback(null, isOriginAllowed(origin)),
  credentials: true,
};
