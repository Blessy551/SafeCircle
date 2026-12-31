import type { AlertReason } from '../alerts/alerts.model.js';
import { env } from '../config/env.js';

export interface SummaryInput {
  name: string;
  reason: AlertReason;
  /** Null for a trip without a destination. */
  destinationLabel: string | null;
  minutesAgo?: number;
  /** An SOS with no trip: there is no destination to name. */
  emergency?: boolean;
}

function templateSummary(input: SummaryInput): string {
  const dest = input.destinationLabel;
  const onTheWay = dest ? `on the way to ${dest}` : 'during their trip';
  if (input.emergency) {
    if (input.reason === 'sos') return `${input.name} triggered an SOS.`;
    if (input.reason === 'all_clear') return `${input.name} ended the SOS and is marked safe.`;
    if (input.reason === 'sos_reminder') return `The SOS from ${input.name} is still open.`;
  }
  switch (input.reason) {
    case 'sos':
      return `${input.name} triggered an SOS ${dest ? `while heading to ${dest}` : 'during their trip'}.`;
    case 'missed_checkin':
      return `${input.name} has not responded to check-ins ${onTheWay}.`;
    case 'buddy_nudge':
      return `${input.name} missed a safety check-in ${onTheWay}.`;
    case 'all_clear':
      return `${input.name} ${dest ? `has arrived safely at ${dest}` : 'ended their trip safely'}.`;
    case 'trip_started':
      return `${input.name} started a trip ${dest ? `to ${dest}` : 'without a set destination'}.`;
    case 'still_unconfirmed':
      return `${input.name} has still not confirmed they are safe ${onTheWay}.`;
    case 'sos_stopped':
      return `${input.name} stopped the SOS and is safe. ${dest ? `The trip to ${dest}` : 'Their trip'} goes on.`;
    case 'sos_reminder':
      return `The SOS from ${input.name} ${onTheWay} is still open.`;
  }
}

export async function writeAlertSummary(input: SummaryInput): Promise<string> {
  const fallback = templateSummary(input);
  if (!env.LLM_ENABLED || !env.GEMINI_API_KEY) {
    return fallback;
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 3000);

  try {
    const prompt = `Write one calm, plain-text sentence (no emoji, under 140 characters) summarizing a safety alert: ${fallback}`;
    const url = `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=${encodeURIComponent(env.GEMINI_API_KEY)}`;
    const res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      signal: controller.signal,
      body: JSON.stringify({
        contents: [{ parts: [{ text: prompt }] }],
      }),
    });

    if (!res.ok) return fallback;
    const json = (await res.json()) as {
      candidates?: Array<{ content?: { parts?: Array<{ text?: string }> } }>;
    };
    const text = json.candidates?.[0]?.content?.parts?.[0]?.text?.trim();
    if (!text) return fallback;
    return text.replace(/[\r\n]+/g, ' ').slice(0, 180);
  } catch {
    return fallback;
  } finally {
    clearTimeout(timeout);
  }
}
