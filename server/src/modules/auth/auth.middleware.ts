import type { NextFunction, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { env } from '../../config/env.js';
import { AppError } from '../../lib/errors.js';

export interface AuthRequest extends Request {
  userId?: string;
}

export function requireAuth(req: AuthRequest, _res: Response, next: NextFunction): void {
  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    next(new AppError(401, 'UNAUTHORIZED', 'Please sign in to continue.'));
    return;
  }

  const token = header.slice('Bearer '.length).trim();
  try {
    const payload = jwt.verify(token, env.JWT_SECRET, { algorithms: ['HS256'] }) as { sub?: string; type?: string };
    if (!payload.sub || payload.type !== 'access') {
      next(new AppError(401, 'INVALID_TOKEN', 'Your session is invalid. Please sign in again.'));
      return;
    }
    req.userId = payload.sub;
    next();
  } catch {
    next(new AppError(401, 'INVALID_TOKEN', 'Your session has expired. Please sign in again.'));
  }
}
