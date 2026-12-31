import type { AlertReason } from '../alerts/alerts.model.js';
import { env } from '../config/env.js';

export interface SummaryInput {
  name: string;
  reason: AlertReason;
  destinationLabel: string;
  minutesAgo?: number;
  /** An SOS with no trip: there is no destination to name. */
  emergency?: boolean;
}

function templateSummary(input: SummaryInput): string {
  if (input.emergency) {
    if (input.reason === 'sos') return `${input.name} triggered an SOS.`;
    if (input.reason === 'all_clear') return `${input.name} ended the SOS and is marked safe.`;
    if (input.reason === 'sos_reminder') return `The SOS from ${input.name} is still open.`;
  }
  switch (input.reason) {
    case 'sos':
      return `${input.name} triggered an SOS while heading to ${input.destinationLabel}.`;
    case 'missed_checkin':
      return `${input.name} has not responded to check-ins on the way to ${input.destinationLabel}.`;
    case 'buddy_nudge':
      return `${input.name} missed a safety check-in on the way to ${input.destinationLabel}.`;
    case 'all_clear':
      return `${input.name} has arrived safely at ${input.destinationLabel}.`;
    case 'trip_started':
      return `${input.name} started a trip to ${input.destinationLabel}.`;
    case 'still_unconfirmed':
      return `${input.name} has still not confirmed they are safe on the way to ${input.destinationLabel}.`;
    case 'sos_stopped':
      return `${input.name} stopped the SOS and is safe. The trip to ${input.destinationLabel} goes on.`;
    case 'sos_reminder':
      return `The SOS from ${input.name} on the way to ${input.destinationLabel} is still open.`;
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
