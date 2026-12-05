import dotenv from 'dotenv';
import path from 'node:path';
import { z } from 'zod';

dotenv.config({ path: path.resolve(process.cwd(), '.env') });
dotenv.config({ path: path.resolve(process.cwd(), '../.env') });

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(4000),
  MONGO_URI: z.string().min(1).default('mongodb://localhost:27017/safecircle'),
  JWT_SECRET: z.string().min(16).default('dev-access-secret-change-me-32-chars'),
  JWT_REFRESH_SECRET: z.string().min(16).default('dev-refresh-secret-change-me-32-chars'),
  APP_BASE_URL: z.string().url().default('http://localhost:4000'),
  WEB_BASE_URL: z.string().url().default('http://localhost:5173'),
  // Extra browser origins allowed by CORS, comma separated (e.g. the deployed Flutter website).
  CORS_ORIGINS: z.string().default(''),
  ALERT_PROVIDER: z.enum(['console', 'aws']).default('console'),
  AWS_REGION: z.string().default('ap-south-1'),
  SES_FROM: z.string().default('alerts@safecircle.local'),
  SNS_SENDER_ID: z.string().default('SafeCircle'),
  LLM_ENABLED: z
    .string()
    .default('false')
    .transform((v) => v === 'true'),
  GEMINI_API_KEY: z.string().default(''),
  // Demo personas and test scenarios (/demo). Never served when NODE_ENV is production.
  DEMO_ENABLED: z
    .string()
    .default('true')
    .transform((v) => v === 'true'),
  OVERPASS_URL: z.string().url().default('https://overpass-api.de/api/interpreter'),
});

export type Env = z.infer<typeof envSchema>;

export const env: Env = envSchema.parse(process.env);
