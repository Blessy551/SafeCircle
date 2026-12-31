import { type ChildProcess, spawn } from 'node:child_process';
import { generateKeyPairSync } from 'node:crypto';
import net from 'node:net';
import path from 'node:path';
import type { Message } from 'firebase-admin/messaging';
import mongoose from 'mongoose';
import { afterEach, describe, expect, it } from 'vitest';
import { createPushProvider, disableBuiltInRetries, FcmPushProvider, outcomeOf } from '../src/alerts/fcm.provider.js';
import type { PushMessage } from '../src/alerts/push.provider.js';
import { setupTestDb } from './setup.js';

setupTestDb();

const GARBAGE = 'bm90LWEta2V5-this is not a service account';
const b64 = (value: unknown) => Buffer.from(JSON.stringify(value)).toString('base64');
const message = (token: string): PushMessage => ({
  token, title: 'SafeCircle', body: 'Riya pressed SOS. Call them now.', data: { kind: 'sos' },
  channelId: 'safecircle_alerts', priority: 'high', tag: 'notice-1', ttlMs: 3_600_000,
});

describe('the Firebase key', () => {
  it('push stays off without a key or with an unusable one', () => {
    for (const value of ['', '  ', GARBAGE, b64({}), b64({ project_id: 'p', client_email: 'a@b.c', private_key: 'nope' })]) {
      expect(createPushProvider(value).enabled).toBe(false);
    }
  });

  it('a real key turns push on, with the built-in retries of firebase-admin off', () => {
    const { privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
    const key = {
      type: 'service_account',
      project_id: 'test-project',
      client_email: 'push@test-project.iam.gserviceaccount.com',
      private_key: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    };
    const provider = createPushProvider(b64(key));
    expect(provider.enabled).toBe(true);
    const { messagingRequestHandler: h } = (provider as unknown as { messaging: { messagingRequestHandler: Record<string, { retry: { maxRetries: number } }> } }).messaging;
    expect([h.httpClient.retry.maxRetries, h.http2Client.retry.maxRetries]).toEqual([0, 0]);
  });

  it('refuses a firebase-admin whose retries cannot be turned off', () => {
    expect(() => disableBuiltInRetries({} as never)).toThrow();
  });
});

describe('sending through FCM', () => {
  it('builds the Android message', async () => {
    const seen: Message[] = [];
    const fcm = new FcmPushProvider({
      sendEach: async (m) => {
        seen.push(...m);
        return { responses: m.map(() => ({ success: true })), successCount: m.length, failureCount: 0 };
      },
    });
    expect(await fcm.send([message('t1')])).toEqual(['sent']);
    expect(seen).toEqual([{
      token: 't1',
      notification: { title: 'SafeCircle', body: 'Riya pressed SOS. Call them now.' },
      data: { kind: 'sos' },
      android: { priority: 'high', ttl: 3_600_000, notification: { channelId: 'safecircle_alerts', tag: 'notice-1' } },
    }]);
  });

  it('stays within 500 per call, and one failed batch does not lose the others', async () => {
    const sizes: number[] = [];
    const fcm = new FcmPushProvider({
      sendEach: async (m) => {
        sizes.push(m.length);
        if (sizes.length === 2) throw Object.assign(new Error('down'), { code: 'app/network-error' });
        return { responses: m.map(() => ({ success: true })), successCount: m.length, failureCount: 0 };
      },
    });
    const outcomes = await fcm.send(Array.from({ length: 1100 }, (_, i) => message(`t${i}`)));
    expect(sizes).toEqual([500, 500, 100]);
    expect(outcomes).toHaveLength(1100);
    expect(outcomes.filter((o) => o === 'retry')).toHaveLength(500);
    expect(outcomes[1099]).toBe('sent');
  });

  it('tells dead phones, temporary errors and lasting errors apart', () => {
    expect(outcomeOf({ code: 'messaging/registration-token-not-registered' })).toBe('dead_token');
    expect(outcomeOf({ code: 'messaging/invalid-argument', message: 'The registration token is not a valid FCM registration token' })).toBe('dead_token');
    expect(outcomeOf({ code: 'messaging/server-unavailable' })).toBe('retry');
    // Neither says the phone is gone: a wrong key or message must not empty the token list.
    expect(outcomeOf({ code: 'messaging/invalid-argument', message: 'Invalid value at message.android' })).toBe('failed');
    expect(outcomeOf({ code: 'messaging/mismatched-credential' })).toBe('failed');
  });
});

describe('server start', () => {
  const running: ChildProcess[] = [];
  afterEach(() => running.splice(0).forEach((p) => p.kill()));

  const freePort = () => new Promise<number>((resolve) => {
    const s = net.createServer().listen(0, '127.0.0.1', () => {
      const { port } = s.address() as net.AddressInfo;
      s.close(() => resolve(port));
    });
  });

  /** Starts the real server and answers with its log once /health does. */
  async function start(key: string): Promise<string> {
    const port = await freePort();
    const { host, port: dbPort } = mongoose.connection;
    const child = spawn(process.execPath, ['--import', 'tsx', path.resolve('src/server.ts')], {
      env: {
        ...process.env,
        NODE_ENV: 'development',
        PORT: String(port),
        MONGO_URI: `mongodb://${host}:${dbPort}/start${port}`,
        ALERT_PROVIDER: 'console',
        SMS_PROVIDER: 'console',
        LLM_ENABLED: 'false',
        FIREBASE_SERVICE_ACCOUNT_B64: key,
      },
    });
    running.push(child);
    let log = '';
    child.stdout.on('data', (d) => (log += d));
    child.stderr.on('data', (d) => (log += d));
    for (let i = 0; i < 200; i++) {
      const ok = await fetch(`http://127.0.0.1:${port}/health`).then((r) => r.ok, () => false);
      if (ok) return log;
      await new Promise((r) => setTimeout(r, 100));
    }
    throw new Error(`The server did not start: ${log}`);
  }

  it('works with no key and with garbage in it, and never logs the value', async () => {
    const [empty, garbage] = await Promise.all([start(''), start(GARBAGE)]);
    expect(empty).toContain('Push notifications are off: FIREBASE_SERVICE_ACCOUNT_B64 is not set');
    expect(garbage).toContain('FIREBASE_SERVICE_ACCOUNT_B64 is not a usable service account');
    expect(garbage).not.toContain(GARBAGE.slice(0, 12));
  });
});
