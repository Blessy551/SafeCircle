import { logger } from '../lib/logger.js';
import { type ITimer, TimerModel, type TimerType } from './timers.model.js';

export type TimerHandler = (timer: ITimer) => Promise<void>;

const handlers = new Map<TimerType, TimerHandler>();
let pollHandle: NodeJS.Timeout | null = null;

const MAX_TIMER_ATTEMPTS = 5;
const RETRY_BACKOFF_MS = [5_000, 15_000, 45_000, 60_000];
const RECOVERY_EVERY_N_POLLS = 15;

export function registerTimerHandler(type: TimerType, handler: TimerHandler): void {
  handlers.set(type, handler);
}

export async function recoverStaleTimers(now = new Date()): Promise<number> {
  const cutoff = new Date(now.getTime() - 60_000);
  const res = await TimerModel.updateMany(
    { status: 'claimed', claimedAt: { $lte: cutoff } },
    { $set: { status: 'pending', claimedAt: null } },
  );
  return res.modifiedCount ?? 0;
}

export async function processDueTimers(now = new Date()): Promise<number> {
  let processed = 0;

  while (true) {
    const timer = await TimerModel.findOneAndUpdate(
      { status: 'pending', dueAt: { $lte: now } },
      { $set: { status: 'claimed', claimedAt: now } },
      { sort: { dueAt: 1 }, new: true },
    );

    if (!timer) break;
    processed++;

    const handler = handlers.get(timer.type);
    if (!handler) {
      logger.warn({ type: timer.type, timerId: timer._id }, 'No timer handler registered');
      await TimerModel.updateOne({ _id: timer._id }, { $set: { status: 'done' } });
      continue;
    }

    try {
      await handler(timer);
      await TimerModel.updateOne({ _id: timer._id }, { $set: { status: 'done' } });
    } catch (err) {
      // A transient failure (for example a database hiccup) must not silently drop an
      // escalation step, so retry with backoff before giving up.
      const message = err instanceof Error ? err.message : 'Unknown timer handler error';
      const attempts = (timer.attempts ?? 0) + 1;
      if (attempts >= MAX_TIMER_ATTEMPTS) {
        logger.error(
          { err, timerId: timer._id, type: timer.type, attempts },
          'Timer handler failed permanently',
        );
        await TimerModel.updateOne(
          { _id: timer._id },
          { $set: { status: 'failed', attempts, lastError: message } },
        );
      } else {
        const delayMs = RETRY_BACKOFF_MS[Math.min(attempts - 1, RETRY_BACKOFF_MS.length - 1)];
        logger.warn(
          { err, timerId: timer._id, type: timer.type, attempts },
          'Timer handler failed, will retry',
        );
        await TimerModel.updateOne(
          { _id: timer._id },
          {
            $set: {
              status: 'pending',
              claimedAt: null,
              attempts,
              lastError: message,
              dueAt: new Date(now.getTime() + delayMs),
            },
          },
        );
      }
    }
  }

  return processed;
}

export async function startTimerWorker(pollIntervalMs = 2000): Promise<void> {
  await recoverStaleTimers();
  if (pollHandle) return;
  let polls = 0;
  pollHandle = setInterval(() => {
    polls++;
    const run = async (): Promise<void> => {
      // A worker that crashed mid-handler leaves its timer claimed; recover those
      // regularly, not only at boot.
      if (polls % RECOVERY_EVERY_N_POLLS === 0) await recoverStaleTimers();
      await processDueTimers();
    };
    run().catch((err: unknown) => logger.error({ err }, 'Timer worker poll failed'));
  }, pollIntervalMs);
}

export function stopTimerWorker(): void {
  if (pollHandle) {
    clearInterval(pollHandle);
    pollHandle = null;
  }
}
