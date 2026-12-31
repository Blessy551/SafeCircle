import type mongoose from 'mongoose';
import { ConsolePushProvider, type PushMessage, type PushProvider } from '../../alerts/push.provider.js';
import { logger } from '../../lib/logger.js';
import { DeviceTokenModel } from '../devices/devices.model.js';
import { TripModel } from '../trips/trips.model.js';
import { type INotification, NotificationModel, type NotificationKind, noticeStillTrue } from './family.model.js';

const HOUR_MS = 60 * 60 * 1000;
const RETRY_DELAYS_MS = [1000, 4000, 15_000];

const URGENT = new Set<NotificationKind>([
  'sos',
  'missed_checkin',
  'buddy_nudge',
  'sos_still_open',
  'sos_stopped',
  'on_the_way',
  'contact_checking',
  'contact_reached',
  'checkin_due',
]);
const ALERT_CHANNEL = new Set<NotificationKind>(['sos', 'missed_checkin', 'buddy_nudge', 'sos_still_open', 'checkin_due']);

/**
 * All a traveller's own phone says about their trip. A push shows on the lock screen, where someone
 * holding the phone could read that the circle was told.
 */
const OWN_TRIP_TEXT = 'Open SafeCircle to check your trip.';
/** A check-in question waits a few minutes. A phone that was offline for longer must not ask it. */
const CHECKIN_TTL_MS = 5 * 60 * 1000;

let provider: PushProvider = new ConsolePushProvider();
let retryDelays = RETRY_DELAYS_MS;

export function setPushProvider(next: PushProvider, retryDelaysMs: number[] = RETRY_DELAYS_MS): void {
  provider = next;
  retryDelays = retryDelaysMs;
}

type NoticeId = mongoose.Types.ObjectId;
type Content = Omit<PushMessage, 'token'>;

function contentFor(notice: INotification, ownTrip: boolean): Content {
  // The question gives nothing away, unlike everything else about the traveller's own trip.
  const question = notice.kind === 'checkin_due';
  const alert = question || (!ownTrip && ALERT_CHANNEL.has(notice.kind));
  return {
    title: 'SafeCircle',
    body: ownTrip && !question ? OWN_TRIP_TEXT : notice.text,
    data: {
      kind: ownTrip ? 'own_trip' : notice.kind,
      fromUserId: String(notice.fromUserId),
      tripId: notice.tripId ? String(notice.tripId) : '',
      noticeId: String(notice._id),
    },
    channelId: alert ? 'safecircle_alerts' : 'safecircle_updates',
    priority: ownTrip || URGENT.has(notice.kind) ? 'high' : 'normal',
    tag: ownTrip ? `own-trip-${notice.tripId}` : `notice-${notice._id}`,
    ttlMs: question ? CHECKIN_TTL_MS : alert ? HOUR_MS : 24 * HOUR_MS,
  };
}

/**
 * What to push for these notices right now, by recipient. Read again before every try, so a silent
 * SOS is never followed by an older "call them now", an SOS that was stopped is not announced, an
 * old all-clear is not sent during a new SOS, and a trip under duress puts nothing on its owner's phone.
 */
async function currentContent(noticeIds: NoticeId[]): Promise<Array<{ userId: string; content: Content }>> {
  const notices = await NotificationModel.find({ _id: { $in: noticeIds } });
  const tripIds = notices.flatMap((n) => (n.tripId ? [n.tripId] : []));
  const trips = tripIds.length ? await TripModel.find({ _id: { $in: tripIds } }).select('userId status duress') : [];
  const byId = new Map(trips.map((t) => [String(t._id), t]));
  return notices.flatMap((notice) => {
    const trip = notice.tripId ? byId.get(String(notice.tripId)) : undefined;
    if (notice.tripId && !trip) return [];
    const ownTrip = trip ? String(trip.userId) === String(notice.userId) : false;
    if ((ownTrip && trip!.duress) || !noticeStillTrue(notice.kind, trip)) return [];
    // Only for pushes: the Alerts page keeps listing it as something that happened.
    if (notice.kind === 'sos_stopped' && trip?.status === 'sos') return [];
    return [{ userId: String(notice.userId), content: contentFor(notice, ownTrip) }];
  });
}

async function deliver(noticeIds: NoticeId[]): Promise<void> {
  /** Phones that already have their answer, so a retry only goes to the others. */
  const done = new Set<string>();
  const userIds = await NotificationModel.distinct('userId', { _id: { $in: noticeIds } });
  for (let attempt = 0; ; attempt++) {
    const phones = await DeviceTokenModel.find({ userId: { $in: userIds } });
    // After the phones, so the duress check is the last thing before sending.
    const current = await currentContent(noticeIds);
    const messages = current.flatMap(({ userId, content }) =>
      phones
        .filter((d) => String(d.userId) === userId && !done.has(`${d.token} ${content.data.noticeId}`))
        .map((d) => ({ token: d.token, ...content })),
    );
    if (messages.length === 0) return;

    const outcomes = await provider.send(messages).catch((err: unknown) => {
      logger.warn({ error: err instanceof Error ? err.name : 'unknown' }, 'Push provider failed');
      return messages.map(() => 'retry' as const);
    });
    messages.forEach((m, i) => {
      if (outcomes[i] !== 'retry') done.add(`${m.token} ${m.data.noticeId}`);
    });
    const dead = messages.filter((_, i) => outcomes[i] === 'dead_token').map((m) => m.token);
    if (dead.length > 0) await DeviceTokenModel.deleteMany({ token: { $in: dead } });

    const waiting = outcomes.filter((o) => o === 'retry').length;
    if (waiting === 0) return;
    if (attempt >= retryDelays.length) {
      logger.error({ count: waiting }, 'Push given up after retries');
      return;
    }
    await new Promise((resolve) => setTimeout(resolve, retryDelays[attempt]));
  }
}

/**
 * Pushes saved notices to the phones of the people they are for. Call it only for notices that are
 * news. Returns at once: a push never delays or fails saving a notice, an SOS or an email.
 */
export function pushNotices(noticeIds: NoticeId[]): void {
  if (!provider.enabled || noticeIds.length === 0) return;
  deliver(noticeIds).catch((err: unknown) => {
    logger.error({ error: err instanceof Error ? err.name : 'unknown' }, 'Could not push notices');
  });
}
