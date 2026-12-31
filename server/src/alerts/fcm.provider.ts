import { cert, initializeApp } from 'firebase-admin/app';
import { getMessaging, type Message, type Messaging } from 'firebase-admin/messaging';
import { logger } from '../lib/logger.js';
import { ConsolePushProvider, type PushMessage, type PushOutcome, type PushProvider } from './push.provider.js';

/** The most messages FCM takes in one call. */
const MAX_BATCH = 500;

const TEMPORARY = new Set([
  'messaging/server-unavailable',
  'messaging/internal-error',
  'messaging/unknown-error',
  'messaging/message-rate-exceeded',
  'messaging/device-message-rate-exceeded',
  'app/network-error',
  'app/network-timeout',
]);
const DEAD_TOKEN = new Set(['messaging/registration-token-not-registered', 'messaging/invalid-registration-token']);

export function outcomeOf(error: { code?: string; message?: string } | undefined): PushOutcome {
  const code = error?.code ?? '';
  if (DEAD_TOKEN.has(code)) return 'dead_token';
  // FCM also answers "invalid argument" for a malformed message, which says nothing about the phone.
  if (code === 'messaging/invalid-argument' && /registration token/i.test(error?.message ?? '')) return 'dead_token';
  return TEMPORARY.has(code) ? 'retry' : 'failed';
}

function toFcm(m: PushMessage): Message {
  return {
    token: m.token,
    notification: { title: m.title, body: m.body },
    data: m.data,
    android: {
      priority: m.priority,
      ttl: m.ttlMs,
      notification: { channelId: m.channelId, tag: m.tag },
    },
  };
}

/**
 * firebase-admin repeats a failed request up to 4 times by itself and has no option for it. A push
 * must be checked again before every try (see noticePush.service.ts), so its own retries are off.
 */
export function disableBuiltInRetries(messaging: Messaging): void {
  const handler = (messaging as unknown as {
    messagingRequestHandler?: Record<'httpClient' | 'http2Client', { retry?: { maxRetries: number } } | undefined>;
  }).messagingRequestHandler;
  for (const client of [handler?.httpClient, handler?.http2Client]) {
    if (!client?.retry) throw new Error('firebase-admin changed: its built-in retries can no longer be turned off.');
    client.retry.maxRetries = 0;
  }
}

export class FcmPushProvider implements PushProvider {
  readonly enabled = true;

  constructor(private readonly messaging: Pick<Messaging, 'sendEach'>) {}

  async send(messages: PushMessage[]): Promise<PushOutcome[]> {
    const outcomes: PushOutcome[] = [];
    for (let i = 0; i < messages.length; i += MAX_BATCH) {
      const batch = messages.slice(i, i + MAX_BATCH);
      try {
        const { responses } = await this.messaging.sendEach(batch.map(toFcm));
        outcomes.push(...responses.map((r) => (r.success ? 'sent' : outcomeOf(r.error))));
        // Only the codes: FCM's messages can hold the token.
        const codes = [...new Set(responses.filter((r) => !r.success).map((r) => r.error?.code ?? 'unknown'))];
        if (codes.length > 0) logger.warn({ codes }, 'FCM refused some pushes');
      } catch (err) {
        // The whole batch failed. The other batches still get their try.
        const outcome = outcomeOf(err as { code?: string; message?: string });
        logger.warn({ code: (err as { code?: string })?.code ?? 'unknown' }, 'FCM batch failed');
        outcomes.push(...batch.map(() => outcome));
      }
    }
    return outcomes;
  }
}

/**
 * Push over FCM when FIREBASE_SERVICE_ACCOUNT_B64 holds a usable key, otherwise off. Never throws:
 * a bad key must not stop the server.
 */
export function createPushProvider(serviceAccountB64: string): PushProvider {
  if (!serviceAccountB64.trim()) {
    logger.info('Push notifications are off: FIREBASE_SERVICE_ACCOUNT_B64 is not set');
    return new ConsolePushProvider();
  }
  try {
    const key = JSON.parse(Buffer.from(serviceAccountB64, 'base64').toString('utf8'));
    const messaging = getMessaging(initializeApp({ credential: cert(key) }, 'safecircle-push'));
    disableBuiltInRetries(messaging);
    logger.info('Push notifications are on');
    return new FcmPushProvider(messaging);
  } catch {
    // The error is left out on purpose: a parser error quotes part of the key.
    logger.error('FIREBASE_SERVICE_ACCOUNT_B64 is not a usable service account. Push notifications are off');
    return new ConsolePushProvider();
  }
}
