/**
 * Dev only: sends one email of every kind, built from made-up data, to one address.
 * Uses the provider the env configures (ALERT_PROVIDER=smtp or aws; console just logs).
 * Touches no database.
 *
 *   npx tsx scripts/send-test-emails.ts you@example.com
 */
import type { AlertReason } from '../src/alerts/alerts.model.js';
import { createDefaultProviders } from '../src/alerts/alertWorker.js';
import { type EmailContent, renderEmailContent, renderPasswordResetEmail, renderVerificationEmail } from '../src/alerts/templates.js';
import { env } from '../src/config/env.js';
import { formatIst } from '../src/lib/time.js';

const to = process.argv[2];
if (!to || !to.includes('@')) {
  console.error('Usage: npx tsx scripts/send-test-emails.ts you@example.com');
  process.exit(1);
}

const ctx = {
  name: 'Test Traveller',
  time: formatIst(new Date()),
  link: `${env.WEB_BASE_URL}/t/test-token-not-real`,
  location: { lat: 12.9716, lng: 77.5946 },
  phone: '+919800000000',
  summary: 'This is a test email from SafeCircle. Nobody is in danger.',
};

const emails: Array<[string, EmailContent]> = [
  ...(['sos', 'missed_checkin', 'still_unconfirmed', 'buddy_nudge', 'trip_started'] as AlertReason[]).map(
    (r) => [r, renderEmailContent(r, ctx)] as [string, EmailContent],
  ),
  ['sos (silent)', renderEmailContent('sos', { ...ctx, silent: true })],
  ['all_clear (arrived)', renderEmailContent('all_clear', { ...ctx, endReason: 'arrived' })],
  ['all_clear (cancelled)', renderEmailContent('all_clear', { ...ctx, endReason: 'cancelled' })],
  ['verification code', renderVerificationEmail('482913')],
  ['password reset code', renderPasswordResetEmail('482913')],
];

const { email } = createDefaultProviders();
for (const [kind, e] of emails) {
  await email.send({ channel: 'email', to, subject: `[TEST] ${e.subject}`, body: e.text, html: e.html });
  console.log(`sent ${kind}`);
}
