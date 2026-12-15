import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { Schema, type SchemaTypeOptions } from 'mongoose';
import { env } from '../config/env.js';

const key = Buffer.from(env.LOCATION_KEY, 'hex');

export function seal(field: string, value: unknown) {
  if (value == null) return value;
  const nonce = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, nonce);
  cipher.setAAD(Buffer.from(field));
  const bytes = Buffer.concat([cipher.update(JSON.stringify(value)), cipher.final()]);
  return { encryptedV1: Buffer.concat([nonce, cipher.getAuthTag(), bytes]).toString('base64') };
}

export function unseal(field: string, value: unknown): unknown {
  // Previous releases stored numbers, strings or coordinate objects directly.
  if (!value || typeof value !== 'object' || !('encryptedV1' in value)) return value;
  if (typeof value.encryptedV1 !== 'string') throw new Error('Invalid encrypted field');
  const bytes = Buffer.from(value.encryptedV1, 'base64');
  const decipher = createDecipheriv('aes-256-gcm', key, bytes.subarray(0, 12));
  decipher.setAAD(Buffer.from(field));
  decipher.setAuthTag(bytes.subarray(12, 28));
  return JSON.parse(Buffer.concat([decipher.update(bytes.subarray(28)), decipher.final()]).toString());
}

export function privateField<T>(field: string, required = false): SchemaTypeOptions<T> {
  return {
    type: Schema.Types.Mixed,
    required,
    set: (value: unknown) => seal(field, value),
    get: (value: unknown) => unseal(field, value),
  } as unknown as SchemaTypeOptions<T>; // Mongoose types describe the decrypted property.
}
