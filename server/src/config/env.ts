import dotenv from 'dotenv';
import path from 'node:path';
import { z } from 'zod';

dotenv.config({ path: path.resolve(process.cwd(), '.env') });
dotenv.config({ path: path.resolve(process.cwd(), '../.env') });

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(4000),
  LOCATION_KEY: z.string().regex(/^[a-fA-F0-9]{64}$/),
  MONGO_URI: z.string().min(1).default('mongodb://localhost:27017/safecircle'),
  JWT_SECRET: z.string().min(16).default('dev-access-secret-change-me-32-chars'),
  JWT_REFRESH_SECRET: z.string().min(16).default('dev-refresh-secret-change-me-32-chars'),
  APP_BASE_URL: z.string().url().default('http://localhost:4000'),
  WEB_BASE_URL: z.string().url().default('http://localhost:5173'),
  // Extra browser origins allowed by CORS, comma separated (e.g. the deployed Flutter website).
  CORS_ORIGINS: z.string().default(''),
  // Without an override, retain the original email/SMS pairing.
  SMS_PROVIDER: z.enum(['console', 'sns']).optional(),
  ALERT_PROVIDER: z.enum(['console', 'smtp', 'aws']).default('console'),
  SMTP_HOST: z.string().default(''),
  SMTP_PORT: z.coerce.number().int().positive().default(587),
  SMTP_USER: z.string().default(''),
  SMTP_PASS: z.string().default(''),
  SMTP_FROM: z.string().default(''),
  AWS_REGION: z.string().default('ap-south-1'),
  SES_FROM: z.string().default('alerts@safecircle.local'),
  SNS_SENDER_ID: z.string().default('SafeCircle'),
  // Firebase service-account JSON as one line of base64. Empty: push notifications are off.
  FIREBASE_SERVICE_ACCOUNT_B64: z.string().default(''),
  LLM_ENABLED: z
    .string()
    .default('false')
    .transform((v) => v === 'true'),
  GEMINI_API_KEY: z.string().default(''),
  // Demo personas and test scenarios (/demo), for local development and tests only. Off unless
  // set to exactly "true", and always off in production (see loadEnv).
  DEMO_ENABLED: z
    .string()
    .default('false')
    .transform((v) => v === 'true'),
  OVERPASS_URL: z.string().url().default('https://overpass-api.de/api/interpreter'),
  // Android builds with a lower versionCode must update before use (GET /app/config). 0: none.
  MIN_ANDROID_VERSION_CODE: z.coerce.number().int().min(0).default(0),
});

export type Env = ReturnType<typeof loadEnv>;

const DEV_SECRETS = new Set(['dev-access-secret-change-me-32-chars', 'dev-refresh-secret-change-me-32-chars']);

function loadEnv() {
  const parsed = envSchema.parse(process.env);
  if (parsed.NODE_ENV === 'production') {
    // The dev defaults are public in this repo: anyone could forge a session with them.
    for (const key of ['JWT_SECRET', 'JWT_REFRESH_SECRET'] as const) {
      if (DEV_SECRETS.has(parsed[key]) || parsed[key].length < 32) {
        throw new Error(`${key} must be set to a private random value of at least 32 characters in production.`);
      }
    }
    if (parsed.JWT_SECRET === parsed.JWT_REFRESH_SECRET) {
      throw new Error('JWT_SECRET and JWT_REFRESH_SECRET must be different.');
    }
  }
  if (parsed.ALERT_PROVIDER === 'smtp') {
    for (const key of ['SMTP_HOST', 'SMTP_USER', 'SMTP_PASS', 'SMTP_FROM'] as const) {
      if (!parsed[key]) throw new Error(`${key} must be set when ALERT_PROVIDER=smtp.`);
    }
  }
  return {
    ...parsed,
    DEMO_ENABLED: parsed.DEMO_ENABLED && parsed.NODE_ENV !== 'production',
  };
}

export const env = loadEnv();
