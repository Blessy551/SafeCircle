import { PublishCommand, SNSClient } from '@aws-sdk/client-sns';
import { env } from '../config/env.js';
import type { AlertPayload, AlertProvider } from './provider.js';

export class SnsAlertProvider implements AlertProvider {
  private client: SNSClient;

  constructor() {
    this.client = new SNSClient({ region: env.AWS_REGION });
  }

  async send(a: AlertPayload): Promise<{ id: string }> {
    const res = await this.client.send(
      new PublishCommand({
        PhoneNumber: a.to,
        Message: a.body,
        MessageAttributes: {
          'AWS.SNS.SMS.SenderID': {
            DataType: 'String',
            StringValue: env.SNS_SENDER_ID,
          },
          'AWS.SNS.SMS.SMSType': {
            DataType: 'String',
            StringValue: 'Transactional',
          },
        },
      }),
    );
    return { id: res.MessageId ?? 'sns-sent' };
  }
}
