import { describe, expect, it } from 'vitest';
import { formatIst } from '../src/lib/time.js';

describe('formatIst', () => {
  const at = new Date('2026-12-11T16:12:00Z');

  it('shows the IST wall-clock time', () => {
    const text = formatIst(at, { now: at });
    expect(text).toContain('9:42 PM');
    expect(text).toContain('IST');
    expect(text).toBe('9:42 PM IST');
  });

  it('adds the date when asked, or when the moment is not today in IST', () => {
    expect(formatIst(at, { withDate: true, now: at })).toBe('9:42 PM IST, 11 Dec');
    expect(formatIst(at, { now: new Date('2026-12-12T03:00:00Z') })).toBe('9:42 PM IST, 11 Dec');
  });

  it('uses the IST date, not the UTC date, near midnight', () => {
    // 19:00 UTC on 11 Dec is 00:30 IST on 12 Dec.
    expect(formatIst(new Date('2026-12-11T19:00:00Z'), { withDate: true })).toBe('12:30 AM IST, 12 Dec');
  });
});
