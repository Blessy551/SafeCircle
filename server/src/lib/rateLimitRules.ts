import type { Request } from 'express';
import jwt from 'jsonwebtoken';
import { env } from '../config/env.js';

// SOS, check-ins and location batches must never be refused for traffic. They are authenticated,
// idempotent by client ids, and are exactly the requests that matter in an emergency.
const SAFETY_ROUTES = [/^\/me\/sos(\/cancel)?\/?$/, /^\/trips\/[^/]+\/(sos|checkin|locations)\/?$/];

export function isSafetyRoute(req: Pick<Request, 'method' | 'path'>): boolean {
  return req.method === 'POST' && SAFETY_ROUTES.some((re) => re.test(req.path));
}

/**
 * Signed-in requests count per user, so students behind one campus IP do not share a budget.
 * Anything without a valid access token counts per IP.
 */
export function limiterKey(req: Pick<Request, 'headers' | 'ip'>): string {
  const header = req.headers.authorization;
  if (typeof header === 'string' && header.startsWith('Bearer ')) {
    try {
      const decoded = jwt.verify(header.slice(7), env.JWT_SECRET, { algorithms: ['HS256'] }) as { sub?: string; type?: string };
      if (decoded.sub && decoded.type === 'access') return `user:${decoded.sub}`;
    } catch {
      // Expired or forged token: fall through to the IP key.
    }
  }
  return `ip:${req.ip ?? 'unknown'}`;
}
