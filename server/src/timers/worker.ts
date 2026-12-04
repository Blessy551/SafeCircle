import { logger } from '../lib/logger.js';
import { type ITimer, TimerModel, type TimerType } from './timers.model.js';

export type TimerHandler = (timer: ITimer) => Promise<void>;

const handlers = new Map<TimerType, TimerHandler>();
let pollHandle: NodeJS.Timeout | null = null;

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
      logger.error({ err, timerId: timer._id, type: timer.type }, 'Timer handler failed');
      // Leave claimed so stale recovery can retry or mark done
    }
  }

  return processed;
}

export async function startTimerWorker(pollIntervalMs = 2000): Promise<void> {
  await recoverStaleTimers();
  if (pollHandle) return;
  pollHandle = setInterval(() => {
    void processDueTimers();
  }, pollIntervalMs);
}

export function stopTimerWorker(): void {
  if (pollHandle) {
    clearInterval(pollHandle);
    pollHandle = null;
  }
}
