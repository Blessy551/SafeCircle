import { type ITimer, TimerModel, type TimerType } from './timers.model.js';

export async function scheduleTimer(
  type: TimerType,
  tripId: string,
  dueAt: Date,
  payload: Record<string, unknown> = {},
): Promise<ITimer> {
  return TimerModel.create({
    type,
    tripId,
    dueAt,
    status: 'pending',
    payload,
  });
}

export async function cancelTimersForTrip(
  tripId: string,
  types?: TimerType[],
): Promise<void> {
  const filter: Record<string, unknown> = {
    tripId,
    status: 'pending',
  };
  if (types && types.length > 0) {
    filter.type = { $in: types };
  }
  await TimerModel.updateMany(filter, { $set: { status: 'cancelled' } });
}
