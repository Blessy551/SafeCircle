import type { AlertReason } from './alerts.model.js';

export interface TemplateContext {
  name: string;
  time: string;
  link: string;
  /** Where they were last seen. Null when no position is known at all. */
  location?: { lat: number; lng: number } | null;
  /** The traveller's phone, for the Call button. */
  phone?: string | null;
  summary?: string;
  /** The duress PIN was used: a call could tell the person with them that help is coming. */
  silent?: boolean;
  /** How the trip ended, for the all-clear wording. */
  endReason?: 'arrived' | 'cancelled' | 'sos_ended';
  /** When they expect to arrive. Null when no arrival time was set. */
  arrival?: string | null;
}

/** One sentence for the end of a trip, the same in email and SMS. */
function allClearLine(ctx: TemplateContext): string {
  switch (ctx.endReason) {
    case 'cancelled':
      return `${ctx.name} has ended the trip and is marked safe. You no longer need to follow this trip.`;
    case 'sos_ended':
      return `${ctx.name} has ended the SOS and is marked safe. You do not need to do anything more.`;
    default:
      return `${ctx.name} has arrived safely. You no longer need to follow this trip.`;
  }
}

export interface EmailContent {
  subject: string;
  text: string;
  html: string;
}

function clampSms(text: string): string {
  return text.length <= 160 ? text : `${text.slice(0, 157)}...`;
}

export function renderSmsBody(reason: AlertReason, ctx: TemplateContext): string {
  switch (reason) {
    case 'sos':
      if (ctx.silent) {
        return clampSms(
          `Cove silent SOS: ${ctx.name} may be in danger. Do not call or text them. ${ctx.link}`,
        );
      }
      return clampSms(
        `Cove: ${ctx.name} pressed SOS at ${ctx.time}. Live location: ${ctx.link} Please call them now.`,
      );
    case 'missed_checkin':
      return clampSms(
        `Cove: ${ctx.name} has not confirmed arrival. Last seen ${ctx.time}. Live: ${ctx.link}`,
      );
    case 'buddy_nudge':
      return clampSms(
        `Cove: ${ctx.name} missed a check-in at ${ctx.time}. Please check on them: ${ctx.link}`,
      );
    case 'all_clear':
      return clampSms(`Cove: ${allClearLine(ctx)}`);
    case 'trip_started': {
      const full = `Cove: ${ctx.name} started a trip. Expected by ${ctx.arrival}. Follow live: ${ctx.link}`;
      // The link comes last, so a long name must cost the arrival time and never the link.
      return ctx.arrival && full.length <= 160
        ? full
        : clampSms(`Cove: ${ctx.name} started a trip at ${ctx.time}. Follow live: ${ctx.link}`);
    }
    case 'still_unconfirmed':
      return clampSms(
        `Cove final alert: ${ctx.name} is still unconfirmed at ${ctx.time}. Please call them. Live: ${ctx.link}`,
      );
    case 'sos_stopped':
      return clampSms(`Cove: ${ctx.name} stopped the SOS at ${ctx.time} and is safe. Their trip goes on: ${ctx.link}`);
    case 'sos_reminder':
      return clampSms(`Cove: the SOS from ${ctx.name} is still open at ${ctx.time}. Live: ${ctx.link}`);
  }
}

// ---------------------------------------------------------------------------------------------
// HTML email. One table layout, inline styles only, no images, no external CSS, so Gmail (app
// and web) renders it as written. Red is used for SOS only.

const COLORS = {
  page: '#EAF2F2',
  card: '#FFFFFF',
  ink: '#15263C',
  muted: '#55667A',
  line: '#D5E2E4',
  navy: '#1F3A5F',
  sos: '#B3261E',
  safe: '#2E7D57',
  warnBg: '#FDE6C4',
  warnLine: '#F5A341',
};
const FONT = "-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif";

export function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

type ButtonKind = 'sos' | 'primary' | 'secondary';
interface Button {
  label: string;
  href: string;
  kind: ButtonKind;
}

/** A table cell with a background colour around a link: renders as a button in every client. */
function buttonHtml(b: Button): string {
  const bg = b.kind === 'sos' ? COLORS.sos : b.kind === 'primary' ? COLORS.navy : COLORS.card;
  const fg = b.kind === 'secondary' ? COLORS.navy : '#FFFFFF';
  const border = b.kind === 'secondary' ? COLORS.navy : bg;
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 12px 0;">
<tr><td align="center" bgcolor="${bg}" style="background:${bg};border:2px solid ${border};border-radius:10px;">
<a href="${escapeHtml(b.href)}" target="_blank" style="display:block;padding:14px 18px;font-family:${FONT};font-size:17px;line-height:20px;font-weight:700;color:${fg};text-decoration:none;">${escapeHtml(b.label)}</a>
</td></tr></table>`;
}

interface Layout {
  heading: string;
  /** Colour of the band at the top. */
  tone: 'sos' | 'normal' | 'safe';
  /** Highlighted box above everything else. */
  warning?: string;
  paragraphs: string[];
  buttons: Button[];
  /** Raw HTML placed after the paragraphs (already escaped by the caller). */
  extraHtml?: string;
}

function layout(l: Layout): string {
  const band = l.tone === 'sos' ? COLORS.sos : l.tone === 'safe' ? COLORS.safe : COLORS.navy;
  const warning = l.warning
    ? `<tr><td style="padding:0 24px 16px 24px;"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td style="background:${COLORS.warnBg};border:2px solid ${COLORS.warnLine};border-radius:10px;padding:14px 16px;font-family:${FONT};font-size:16px;line-height:24px;font-weight:700;color:${COLORS.ink};">${escapeHtml(l.warning)}</td></tr></table></td></tr>`
    : '';
  const paragraphs = l.paragraphs
    .map(
      (p) =>
        `<p style="margin:0 0 14px 0;font-family:${FONT};font-size:16px;line-height:24px;color:${COLORS.ink};">${escapeHtml(p)}</p>`,
    )
    .join('');
  const buttons = l.buttons.length
    ? `<tr><td style="padding:4px 24px 12px 24px;">${l.buttons.map(buttonHtml).join('')}</td></tr>`
    : '';
  return `<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${escapeHtml(l.heading)}</title></head>
<body style="margin:0;padding:0;background:${COLORS.page};">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:${COLORS.page};">
<tr><td align="center" style="padding:16px 8px;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:560px;background:${COLORS.card};border:1px solid ${COLORS.line};border-radius:12px;">
<tr><td style="background:${band};border-radius:12px 12px 0 0;padding:18px 24px;font-family:${FONT};font-size:22px;line-height:28px;font-weight:800;color:#FFFFFF;">${escapeHtml(l.heading)}</td></tr>
<tr><td style="height:16px;line-height:16px;font-size:0;">&nbsp;</td></tr>
${warning}
<tr><td style="padding:0 24px 4px 24px;">${paragraphs}${l.extraHtml ?? ''}</td></tr>
${buttons}
<tr><td style="padding:8px 24px 20px 24px;border-top:1px solid ${COLORS.line};font-family:${FONT};font-size:13px;line-height:20px;color:${COLORS.muted};">Sent by Cove because you are in this person's circle.</td></tr>
</table></td></tr></table></body></html>`;
}

function mapsUrl(loc: { lat: number; lng: number }): string {
  return `https://www.google.com/maps/search/?api=1&query=${loc.lat.toFixed(5)},${loc.lng.toFixed(5)}`;
}

/** tel: needs digits and a leading plus only. */
function telUrl(phone: string): string {
  return `tel:${phone.replace(/[^\d+]/g, '')}`;
}

function callable(phone: string | null | undefined): phone is string {
  return Boolean(phone && phone.replace(/[^\d]/g, '').length >= 3);
}

/** Plain-text part: the same lines, with every URL written out. */
function textPart(lines: Array<string | null | false | undefined>, buttons: Button[]): string {
  const body = lines.filter(Boolean) as string[];
  const links = buttons.map((b) => `${b.label}: ${b.href.startsWith('tel:') ? b.href.slice(4) : b.href}`);
  return [...body, '', ...links].join('\n').trim();
}

function email(subject: string, l: Layout, textLines: Array<string | null | false | undefined>): EmailContent {
  return { subject, html: layout(l), text: textPart(textLines, l.buttons) };
}

function codeEmail(subject: string, code: string, purpose: string, ignore: string): EmailContent {
  const spaced = code.split('').join(' ');
  const box = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:4px 0 18px 0;"><tr><td align="center" style="background:${COLORS.page};border:1px solid ${COLORS.line};border-radius:10px;padding:18px 12px;font-family:'Courier New', Courier, monospace;font-size:32px;line-height:40px;font-weight:800;letter-spacing:6px;color:${COLORS.ink};">${escapeHtml(spaced)}</td></tr></table>`;
  return email(
    subject,
    {
      heading: subject,
      tone: 'normal',
      paragraphs: [`Enter this code in Cove to ${purpose}. It expires in 10 minutes.`],
      extraHtml:
        box +
        `<p style="margin:0 0 14px 0;font-family:${FONT};font-size:14px;line-height:22px;color:${COLORS.muted};">${ignore}</p>`,
      buttons: [],
    },
    [
      'Hello from Cove.',
      '',
      `Your code is ${code}`,
      '',
      `Enter it in Cove to ${purpose}. It expires in 10 minutes.`,
      '',
      ignore,
    ],
  );
}

export function renderVerificationEmail(code: string): EmailContent {
  return codeEmail(
    'Your Cove code',
    code,
    'verify your email address',
    'If you did not sign up for Cove, ignore this email.',
  );
}

export function renderPasswordResetEmail(code: string): EmailContent {
  return codeEmail(
    'Your Cove password code',
    code,
    'choose a new password',
    'If you did not ask for this, ignore this email. Your password stays the same. Never share this code.',
  );
}

export function renderPinResetEmail(code: string): EmailContent {
  return codeEmail(
    'Your Cove PIN code',
    code,
    'choose a new safe PIN',
    'If you did not ask for this, someone may be using your account. Your PIN stays the same. Never share this code.',
  );
}

export function renderEmailContent(reason: AlertReason, ctx: TemplateContext): EmailContent {
  const live = (label: string, kind: ButtonKind): Button => ({ label, href: ctx.link, kind });
  const maps: Button[] = ctx.location
    ? [{ label: 'Open location in Google Maps', href: mapsUrl(ctx.location), kind: 'secondary' }]
    : [];
  const call: Button[] = callable(ctx.phone)
    ? [{ label: `Call ${ctx.name}`, href: telUrl(ctx.phone), kind: 'secondary' }]
    : [];
  const call112: Button = { label: 'Call 112', href: 'tel:112', kind: 'secondary' };
  const summary = ctx.summary ? `Summary: ${ctx.summary}` : null;
  const noLocation = ctx.location ? null : 'No location has been shared yet.';

  switch (reason) {
    case 'sos': {
      if (ctx.silent) {
        const warning =
          'Do not call or text them. Their phone shows nothing unusual, and a call could put them at risk.';
        const buttons = [live('Open live trip', 'sos'), ...maps, call112];
        const lines = [
          `${ctx.name} used their duress PIN at ${ctx.time}. Someone may be forcing them to say they are safe.`,
          'Call 112 and share this location.',
          noLocation,
        ];
        return email(
          `Cove silent SOS: ${ctx.name} may be in danger`,
          { heading: `Silent SOS: ${ctx.name} may be in danger`, tone: 'sos', warning, paragraphs: lines.filter(Boolean) as string[], buttons },
          [`Cove: ${warning}`, ...lines],
        );
      }
      const buttons = [live('Open live trip', 'sos'), ...maps, ...call, call112];
      const lines = [`${ctx.name} pressed SOS at ${ctx.time}.`, summary, 'Please call them now.', noLocation];
      return email(
        `Cove SOS: ${ctx.name} needs help`,
        { heading: `SOS: ${ctx.name} needs help`, tone: 'sos', paragraphs: lines.filter(Boolean) as string[], buttons },
        lines,
      );
    }
    case 'missed_checkin': {
      const buttons = [live('Open live trip', 'primary'), ...maps, ...call];
      const lines = [`${ctx.name} did not answer a check-in as of ${ctx.time}. This is not an SOS.`, summary, 'You may want to call and ask if they are fine.', noLocation];
      return email(
        `Cove: ${ctx.name} did not answer a check-in`,
        { heading: `${ctx.name} did not answer a check-in`, tone: 'normal', paragraphs: lines.filter(Boolean) as string[], buttons },
        lines,
      );
    }
    case 'still_unconfirmed': {
      const buttons = [live('Open live trip', 'primary'), ...maps, ...call];
      const lines = [
        `${ctx.name} has still not confirmed they are safe as of ${ctx.time}.`,
        summary,
        'Please call them or go to them. This is the last automatic alert for this trip.',
        noLocation,
      ];
      return email(
        `Cove Final Alert: ${ctx.name} is still unconfirmed`,
        { heading: `${ctx.name} is still unconfirmed`, tone: 'normal', paragraphs: lines.filter(Boolean) as string[], buttons },
        lines,
      );
    }
    case 'buddy_nudge': {
      const buttons = [live('Open live trip', 'primary'), ...call];
      const lines = [`${ctx.name} missed a check-in at ${ctx.time}.`, summary];
      return email(
        `Cove Check-in: Please check on ${ctx.name}`,
        { heading: `Please check on ${ctx.name}`, tone: 'normal', paragraphs: lines.filter(Boolean) as string[], buttons },
        lines,
      );
    }
    case 'trip_started': {
      const buttons = [live('Follow live trip', 'primary')];
      const lines = [
        `${ctx.name} started a trip at ${ctx.time} and chose you to follow along.`,
        ctx.summary ?? null,
        ctx.arrival ? `Expected arrival: ${ctx.arrival}.` : 'They did not set an arrival time.',
        'You will get another message if they need help.',
      ];
      return email(
        `Cove: ${ctx.name} started a trip`,
        { heading: `${ctx.name} started a trip`, tone: 'normal', paragraphs: lines.filter(Boolean) as string[], buttons },
        lines,
      );
    }
    case 'sos_reminder': {
      const buttons = [live('Open live trip', 'sos'), ...maps, ...(ctx.silent ? [] : call), call112];
      const lines = [
        `The SOS from ${ctx.name} is still open at ${ctx.time}, and nothing has changed on it for 24 hours.`,
        ctx.silent ? 'Do not call or text them.' : 'Please check that they are safe.',
        noLocation,
      ];
      return email(
        `Cove: SOS from ${ctx.name} is still open`,
        { heading: `SOS from ${ctx.name} is still open`, tone: 'sos', paragraphs: lines.filter(Boolean) as string[], buttons },
        lines,
      );
    }
    case 'sos_stopped': {
      const line = `${ctx.name} stopped the SOS at ${ctx.time} and is safe. Their trip goes on, and you can still follow it live.`;
      return email(
        `Cove: ${ctx.name} stopped the SOS`,
        { heading: `${ctx.name} stopped the SOS`, tone: 'safe', paragraphs: [line], buttons: [live('Open live trip', 'primary')] },
        [line],
      );
    }
    case 'all_clear': {
      const arrived = (ctx.endReason ?? 'arrived') === 'arrived';
      const line = allClearLine(ctx);
      return email(
        arrived ? `Cove All-Clear: ${ctx.name} arrived safely` : `Cove All-Clear: ${ctx.name} is marked safe`,
        { heading: arrived ? `${ctx.name} arrived safely` : `${ctx.name} is marked safe`, tone: 'safe', paragraphs: [line], buttons: [] },
        [line],
      );
    }
  }
}
