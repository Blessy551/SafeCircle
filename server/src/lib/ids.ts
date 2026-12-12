import crypto from 'node:crypto';

export function randomToken(bytes = 24): string {
  return crypto.randomBytes(bytes).toString('base64url');
}

export function sha256(value: string): string {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function newUuid(): string {
  return crypto.randomUUID();
}

const SAFE_REQUEST_ID = /^[A-Za-z0-9_-]{1,64}$/;

/** Keeps a caller's X-Request-Id only if it is a short plain id, so it cannot forge log lines. */
export function requestIdFrom(header: unknown): string {
  return typeof header === 'string' && SAFE_REQUEST_ID.test(header) ? header : newUuid();
}
