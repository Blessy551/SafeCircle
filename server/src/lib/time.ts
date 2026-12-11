// Times are stored and sent as UTC. People read them in India Standard Time (UTC+05:30, no DST).
const IST = 'Asia/Kolkata';

const formatter = new Intl.DateTimeFormat('en-IN', {
  timeZone: IST,
  hour: 'numeric',
  minute: '2-digit',
  hour12: true,
  day: 'numeric',
  month: 'short',
});

function parts(date: Date): Record<string, string> {
  const out: Record<string, string> = {};
  for (const p of formatter.formatToParts(date)) out[p.type] = p.value;
  return out;
}

/**
 * "9:42 PM IST", or "9:42 PM IST, 11 Dec" with withDate. Without the option the date is added
 * only when the moment is not today in IST, so nobody reads yesterday's time as today's.
 */
export function formatIst(date: Date, opts: { withDate?: boolean; now?: Date } = {}): string {
  const p = parts(date);
  const time = `${p.hour}:${p.minute} ${(p.dayPeriod ?? '').toUpperCase()} IST`;
  const today = parts(opts.now ?? new Date());
  const sameDay = p.day === today.day && p.month === today.month;
  return opts.withDate || !sameDay ? `${time}, ${p.day} ${p.month}` : time;
}
