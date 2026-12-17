import { SNSClient } from '@aws-sdk/client-sns';
import { afterEach, expect, it, vi } from 'vitest';
import { createDefaultProviders } from '../src/alerts/alertWorker.js';
import { ConsoleAlertProvider } from '../src/alerts/console.provider.js';
import { SmtpAlertProvider } from '../src/alerts/smtp.provider.js';
import { SnsAlertProvider } from '../src/alerts/sns.provider.js';
import { env } from '../src/config/env.js';

const original = { ALERT_PROVIDER: env.ALERT_PROVIDER, SMS_PROVIDER: env.SMS_PROVIDER };
afterEach(() => {
  Object.assign(env, original);
  vi.restoreAllMocks();
});

it('routes SMS to SNS independently of SMTP without making a delivery', () => {
  env.ALERT_PROVIDER = 'smtp';
  env.SMS_PROVIDER = 'sns';
  const providers = createDefaultProviders();
  expect(providers.email).toBeInstanceOf(SmtpAlertProvider);
  expect(providers.sms).toBeInstanceOf(SnsAlertProvider);
});

it('preserves existing defaults without an SMS override', () => {
  env.SMS_PROVIDER = undefined;
  env.ALERT_PROVIDER = 'smtp';
  expect(createDefaultProviders().sms).toBeInstanceOf(ConsoleAlertProvider);
  env.ALERT_PROVIDER = 'aws';
  expect(createDefaultProviders().sms).toBeInstanceOf(SnsAlertProvider);
});

it('sends a formatted international number through SNS without guessing missing country codes', async () => {
  const send = vi.spyOn(SNSClient.prototype, 'send').mockResolvedValue({ MessageId: 'test' });
  const provider = new SnsAlertProvider();
  await provider.send({ channel: 'sms', to: '+91 98765-43210', body: 'Test' });
  expect(send).toHaveBeenCalledWith(expect.objectContaining({
    input: expect.objectContaining({ PhoneNumber: '+919876543210' }),
  }));
  await expect(provider.send({ channel: 'sms', to: '9876543210', body: 'Test' })).rejects.toThrow('country code');
  expect(send).toHaveBeenCalledTimes(1);
});
