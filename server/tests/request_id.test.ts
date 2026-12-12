import { describe, expect, it } from 'vitest';
import { requestIdFrom } from '../src/lib/ids.js';

describe('requestIdFrom', () => {
  it('keeps a short plain id', () => {
    expect(requestIdFrom('abc-123_X')).toBe('abc-123_X');
  });

  it('replaces anything that could forge or flood log lines', () => {
    for (const bad of ['a\nfake log line', 'x'.repeat(65), '', undefined, ['a', 'b']]) {
      const id = requestIdFrom(bad);
      expect(id).not.toBe(bad);
      expect(id).toMatch(/^[0-9a-f-]{36}$/);
    }
  });
});
