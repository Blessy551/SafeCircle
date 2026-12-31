import http from 'node:http';
import mongoose from 'mongoose';
import { registerAgents } from './agents/index.js';
import { startAlertWorker } from './alerts/alertWorker.js';
import { createPushProvider } from './alerts/fcm.provider.js';
import { createApp } from './app.js';
import { env } from './config/env.js';
import { logger } from './lib/logger.js';
import { markExistingUsersVerified } from './modules/auth/emailCode.service.js';
import { dropOldNoticeIndexes } from './modules/family/family.model.js';
import { setPushProvider } from './modules/family/noticePush.service.js';
import { startRetentionJob } from './modules/trips/retention.service.js';
import { initSocket } from './realtime/socket.js';
import { startTimerWorker } from './timers/worker.js';

async function main(): Promise<void> {
  await mongoose.connect(env.MONGO_URI);
  // Unique indexes (alert idempotency keys, SOS ids, location point ids) must exist before
  // the first request, or duplicate alerts can slip in on a fresh database.
  await Promise.all(mongoose.modelNames().map((name) => mongoose.model(name).init()));
  logger.info('Connected to MongoDB');
  const dropped = await dropOldNoticeIndexes();
  if (dropped.length > 0) logger.info({ indexes: dropped }, 'Dropped old notification indexes');
  const migrated = await markExistingUsersVerified();
  if (migrated > 0) logger.info({ users: migrated }, 'Marked existing accounts as email verified');
  if (env.NODE_ENV === 'production' && env.ALERT_PROVIDER === 'console') {
    logger.warn('ALERT_PROVIDER=console: no email is sent, so new accounts cannot get their verification code');
  }

  setPushProvider(createPushProvider(env.FIREBASE_SERVICE_ACCOUNT_B64));
  registerAgents();
  await startTimerWorker();
  startAlertWorker();
  startRetentionJob();

  const app = createApp();
  const server = http.createServer(app);
  initSocket(server);

  server.listen(env.PORT, () => {
    logger.info({ port: env.PORT }, 'SafeCircle server listening');
  });
}

process.on('unhandledRejection', (reason) => {
  logger.error({ err: reason }, 'Unhandled promise rejection');
});

process.on('uncaughtException', (err) => {
  // State may be corrupt after an uncaught exception; exit so the supervisor restarts us.
  logger.error({ err }, 'Uncaught exception, exiting');
  process.exit(1);
});

main().catch((err) => {
  logger.error({ err }, 'Failed to start server');
  process.exit(1);
});
