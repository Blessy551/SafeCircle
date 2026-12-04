import { newUuid } from '../lib/ids.js';
import { logger } from '../lib/logger.js';
import type { AlertPayload, AlertProvider } from './provider.js';

export class ConsoleAlertProvider implements AlertProvider {
  async send(a: AlertPayload): Promise<{ id: string }> {
    logger.info(
      { channel: a.channel, to: a.to, subject: a.subject, body: a.body },
      'ConsoleAlertProvider sent alert',
    );
    return { id: `console-${newUuid()}` };
  }
}
