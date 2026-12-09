import { afterEach, describe, expect, it, vi } from 'vitest';
import { raceHedged } from '../src/modules/places/places.service.js';

const never = () => new Promise<string>(() => {});

describe('raceHedged', () => {
  afterEach(() => vi.useRealTimers());

  it('asks only the first two when one answers in time', async () => {
    vi.useFakeTimers();
    const third = vi.fn(async () => 'mirror');
    const p = raceHedged([never, async () => 'main', third], { initial: 2, hedgeMs: 2500 });
    await expect(p).resolves.toBe('main');
    await vi.advanceTimersByTimeAsync(10_000);
    expect(third).not.toHaveBeenCalled();
  });

  it('starts the next one at once when one fails', async () => {
    const p = raceHedged(
      [async () => Promise.reject(new Error('busy')), never, async () => 'mirror'],
      { initial: 2, hedgeMs: 60_000 },
    );
    await expect(p).resolves.toBe('mirror');
  });

  it('starts the next one after the hedge delay when nobody answers', async () => {
    vi.useFakeTimers();
    const third = vi.fn(async () => 'mirror');
    const p = raceHedged([never, never, third], { initial: 2, hedgeMs: 2500 });
    await vi.advanceTimersByTimeAsync(2400);
    expect(third).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(200);
    await expect(p).resolves.toBe('mirror');
  });

  it('rejects with every error when all fail', async () => {
    const fail = (m: string) => async () => Promise.reject(new Error(m));
    const p = raceHedged([fail('a'), fail('b'), fail('c')], { initial: 2, hedgeMs: 2500 });
    await expect(p).rejects.toBeInstanceOf(AggregateError);
    await p.catch((e: AggregateError) => expect(e.errors).toHaveLength(3));
  });
});
