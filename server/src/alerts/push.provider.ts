import { logger } from '../lib/logger.js';

export interface PushMessage {
  token: string;
  title: string;
  body: string;
  data: Record<string, string>;
  channelId: string;
  priority: 'high' | 'normal';
  /** A later push with the same tag replaces the earlier one on the phone. */
  tag: string;
  ttlMs: number;
}

/**
 * What happened to one message: `retry` is a temporary error worth another try, `dead_token` a
 * phone that no longer exists, `failed` an error that would only repeat.
 */
export type PushOutcome = 'sent' | 'retry' | 'dead_token' | 'failed';

export interface PushProvider {
  /** False when nothing would be sent, so callers can skip the work. */
  readonly enabled: boolean;
  /** Tries each message once and answers in the same order. Retrying is up to the caller. */
  send(messages: PushMessage[]): Promise<PushOutcome[]>;
}

/** Used when no Firebase key is set. Never logs a token or the text. */
export class ConsolePushProvider implements PushProvider {
  readonly enabled = false;

  async send(messages: PushMessage[]): Promise<PushOutcome[]> {
    logger.debug({ count: messages.length }, 'Push is off, nothing sent');
    return messages.map(() => 'sent');
  }
}
