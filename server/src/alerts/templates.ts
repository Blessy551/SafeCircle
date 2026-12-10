import type { AlertReason } from './alerts.model.js';

export interface TemplateContext {
  name: string;
  time: string;
  link: string;
  locationLink: string;
  summary?: string;
  /** The duress PIN was used: a call could tell the person with them that help is coming. */
  silent?: boolean;
}

function clampSms(text: string): string {
  return text.length <= 160 ? text : `${text.slice(0, 157)}...`;
}

export function renderSmsBody(reason: AlertReason, ctx: TemplateContext): string {
  switch (reason) {
    case 'sos':
      if (ctx.silent) {
        return clampSms(
          `SafeCircle silent SOS: ${ctx.name} may be in danger. Do not call or text them. ${ctx.link}`,
        );
      }
      return clampSms(
        `SafeCircle: ${ctx.name} pressed SOS at ${ctx.time}. Live location: ${ctx.link} Please call them now.`,
      );
    case 'missed_checkin':
      return clampSms(
        `SafeCircle: ${ctx.name} has not confirmed arrival. Last seen ${ctx.time}. Live: ${ctx.link}`,
      );
    case 'buddy_nudge':
      return clampSms(
        `SafeCircle: ${ctx.name} missed a check-in at ${ctx.time}. Please check on them: ${ctx.link}`,
      );
    case 'all_clear':
      return clampSms(`${ctx.name} has arrived safely. You no longer need to follow this trip.`);
    case 'trip_started':
      return clampSms(`SafeCircle: ${ctx.name} started a trip at ${ctx.time}. Follow live: ${ctx.link}`);
    case 'still_unconfirmed':
      return clampSms(
        `SafeCircle final alert: ${ctx.name} is still unconfirmed at ${ctx.time}. Please call them. Live: ${ctx.link}`,
      );
  }
}

export function renderVerificationEmail(code: string): { subject: string; body: string } {
  return {
    subject: 'Your SafeCircle code',
    body: [
      'Hello from SafeCircle.',
      '',
      `Your code is ${code}`,
      '',
      'Enter it in SafeCircle to verify your email address. It expires in 10 minutes.',
      '',
      'If you did not sign up for SafeCircle, ignore this email.',
    ].join('\n'),
  };
}

export function renderEmailContent(
  reason: AlertReason,
  ctx: TemplateContext,
): { subject: string; body: string } {
  switch (reason) {
    case 'sos':
      if (ctx.silent) {
        return {
          subject: `SafeCircle silent SOS: ${ctx.name} may be in danger`,
          body: [
            `SafeCircle: ${ctx.name} used their duress PIN at ${ctx.time}. Someone may be forcing them to say they are safe.`,
            'Do not call or text them: their phone shows nothing unusual, and a call could put them at risk.',
            `Last known location: ${ctx.locationLink}`,
            `Follow live trip: ${ctx.link}`,
            'Call 112 and share this location.',
          ].join('\n'),
        };
      }
      return {
        subject: `SafeCircle SOS: ${ctx.name} needs help`,
        body: [
          `SafeCircle: ${ctx.name} pressed SOS at ${ctx.time}.`,
          ctx.summary ? `Summary: ${ctx.summary}` : null,
          `Last known location: ${ctx.locationLink}`,
          `Follow live trip: ${ctx.link}`,
          'Please call them now.',
        ]
          .filter(Boolean)
          .join('\n'),
      };
    case 'missed_checkin':
      return {
        subject: `SafeCircle Alert: ${ctx.name} has not confirmed arrival`,
        body: [
          `SafeCircle: ${ctx.name} has not confirmed arrival as of ${ctx.time}.`,
          ctx.summary ? `Summary: ${ctx.summary}` : null,
          `Last known location: ${ctx.locationLink}`,
          `Follow live trip: ${ctx.link}`,
        ]
          .filter(Boolean)
          .join('\n'),
      };
    case 'buddy_nudge':
      return {
        subject: `SafeCircle Check-in: Please check on ${ctx.name}`,
        body: [
          `SafeCircle: ${ctx.name} missed a check-in at ${ctx.time}.`,
          ctx.summary ? `Summary: ${ctx.summary}` : null,
          `Last known location: ${ctx.locationLink}`,
          `Follow live trip: ${ctx.link}`,
        ]
          .filter(Boolean)
          .join('\n'),
      };
    case 'all_clear':
      return {
        subject: `SafeCircle All-Clear: ${ctx.name} arrived safely`,
        body: `${ctx.name} has arrived safely. You no longer need to follow this trip.`,
      };
    case 'trip_started':
      return {
        subject: `SafeCircle: ${ctx.name} started a trip`,
        body: [
          `SafeCircle: ${ctx.name} started a trip at ${ctx.time} and chose you to follow along.`,
          ctx.summary ? ctx.summary : null,
          `Follow live trip: ${ctx.link}`,
          'You will get another message if they need help.',
        ]
          .filter(Boolean)
          .join('\n'),
      };
    case 'still_unconfirmed':
      return {
        subject: `SafeCircle Final Alert: ${ctx.name} is still unconfirmed`,
        body: [
          `SafeCircle: ${ctx.name} has still not confirmed they are safe as of ${ctx.time}.`,
          ctx.summary ? `Summary: ${ctx.summary}` : null,
          `Last known location: ${ctx.locationLink}`,
          `Follow live trip: ${ctx.link}`,
          'Please call them or go to them. This is the last automatic alert for this trip.',
        ]
          .filter(Boolean)
          .join('\n'),
      };
  }
}
