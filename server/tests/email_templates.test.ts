import { describe, expect, it } from 'vitest';
import { renderEmailContent, renderSmsBody, renderVerificationEmail } from '../src/alerts/templates.js';

const base = {
  name: 'Riya',
  time: '9:42 PM IST',
  link: 'https://safecircle.example/circle/t/abc123',
  location: { lat: 12.9716, lng: 77.5946 },
  phone: '+91 98765 43210',
};
const MAPS = 'https://www.google.com/maps/search/?api=1&amp;query=12.97160,77.59460';

describe('HTML alert emails', () => {
  it('SOS has the live link, the Maps link, a call button and 112', () => {
    const e = renderEmailContent('sos', base);
    expect(e.html).toContain('href="https://safecircle.example/circle/t/abc123"');
    expect(e.html).toContain(MAPS);
    expect(e.html).toContain('href="tel:+919876543210"');
    expect(e.html).toContain('href="tel:112"');
    expect(e.html).toContain('#B3261E');
    // Plain text keeps every URL written out.
    expect(e.text).toContain('https://safecircle.example/circle/t/abc123');
    expect(e.text).toContain('https://www.google.com/maps/search/?api=1&query=12.97160,77.59460');
    expect(e.text).toContain('112');
  });

  it('silent SOS never links to the traveller phone and keeps the warning', () => {
    const e = renderEmailContent('sos', { ...base, silent: true });
    expect(e.html).not.toContain('tel:+91');
    expect(e.html).toContain('href="tel:112"');
    expect(e.html).toContain('Do not call or text them');
    expect(e.text).not.toContain('98765');
  });

  it('leaves the Maps button out when no location is known', () => {
    const e = renderEmailContent('sos', { ...base, location: null });
    expect(e.html).not.toContain('google.com/maps');
    expect(e.html).not.toContain('Open location');
  });

  it('missed check-in uses navy, never the SOS red', () => {
    const e = renderEmailContent('missed_checkin', base);
    expect(e.html).not.toContain('#B3261E');
    expect(e.html).toContain(MAPS);
    expect(e.html).toContain('tel:+919876543210');
  });

  it('escapes names and summaries', () => {
    const e = renderEmailContent('sos', { ...base, name: '<script>alert(1)</script>', summary: '"x" & <b>' });
    expect(e.html).not.toContain('<script>');
    expect(e.html).toContain('&lt;script&gt;alert(1)&lt;/script&gt;');
    expect(e.html).toContain('&quot;x&quot; &amp; &lt;b&gt;');
  });

  it('all-clear wording depends on how the trip ended, with no button', () => {
    const arrived = renderEmailContent('all_clear', { ...base, endReason: 'arrived' });
    expect(arrived.text).toContain('Riya has arrived safely.');
    expect(arrived.html).not.toContain('<a ');
    const sosEnded = { ...base, endReason: 'sos_ended' as const };
    expect(renderEmailContent('all_clear', sosEnded).text).toContain('has ended the SOS and is marked safe');
    expect(renderSmsBody('all_clear', sosEnded)).toMatch(/^SafeCircle: .* has ended the SOS and is marked safe/);

    const cancelled = renderEmailContent('all_clear', { ...base, endReason: 'cancelled' });
    expect(cancelled.text).toContain('Riya has ended the trip and is marked safe.');
    expect(cancelled.text).not.toContain('arrived');
  });

  it('trip started and buddy nudge have the right buttons', () => {
    expect(renderEmailContent('trip_started', base).html).toContain('Follow live trip');
    const nudge = renderEmailContent('buddy_nudge', base).html;
    expect(nudge).toContain('Open live trip');
    expect(nudge).toContain('Call Riya');
    expect(nudge).not.toContain('google.com/maps');
  });

  it('verification code is shown spaced out, with no button', () => {
    const e = renderVerificationEmail('123456');
    expect(e.html).toContain('1 2 3 4 5 6');
    expect(e.html).not.toContain('<a ');
    expect(e.text).toContain('Your code is 123456');
  });
});
