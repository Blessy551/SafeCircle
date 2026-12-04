import crypto from 'node:crypto';
import { env } from '../config/env.js';

// Share tokens are stored hashed for lookup (tokenHash). Alert emails and SMS sent
// later by background workers also need the raw token to build each contact's link,
// so a second copy is kept encrypted with a key derived from the server secret.
// A database leak alone therefore does not expose usable links.
const key = crypto.createHash('sha256').update(`share-token:${env.JWT_SECRET}`).digest();

export function encryptToken(plain: string): string {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const enc = Buffer.concat([cipher.update(plain, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return [iv, tag, enc].map((b) => b.toString('base64url')).join('.');
}

export function decryptToken(payload: string): string | null {
  try {
    const [iv, tag, enc] = payload.split('.').map((p) => Buffer.from(p, 'base64url'));
    const decipher = crypto.createDecipheriv('aes-256-gcm', key, iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(enc), decipher.final()]).toString('utf8');
  } catch {
    return null;
  }
}
