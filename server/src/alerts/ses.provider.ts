import { SendEmailCommand, SESClient } from '@aws-sdk/client-ses';
import { env } from '../config/env.js';
import type { AlertPayload, AlertProvider } from './provider.js';

export class SesAlertProvider implements AlertProvider {
  private client: SESClient;

  constructor() {
    this.client = new SESClient({ region: env.AWS_REGION });
  }

  async send(a: AlertPayload): Promise<{ id: string }> {
    const res = await this.client.send(
      new SendEmailCommand({
        Source: env.SES_FROM,
        Destination: { ToAddresses: [a.to] },
        Message: {
          Subject: { Data: a.subject ?? 'SafeCircle Alert', Charset: 'UTF-8' },
          Body: {
            Text: { Data: a.body, Charset: 'UTF-8' },
            ...(a.html ? { Html: { Data: a.html, Charset: 'UTF-8' } } : {}),
          },
        },
      }),
    );
    return { id: res.MessageId ?? 'ses-sent' };
  }
}
