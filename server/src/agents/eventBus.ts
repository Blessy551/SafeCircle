import { EventEmitter } from 'node:events';
import { env } from '../config/env.js';
import { logger } from '../lib/logger.js';

export interface EventMap {
  'location.received': {
    tripId: string;
    points: Array<{
      pointId: string;
      lat: number;
      lng: number;
      accuracy: number;
      ts: Date;
    }>;
  };
  'risk.detected': {
    tripId: string;
    type: 'deviation' | 'long_stop';
    details: Record<string, unknown>;
    detectedAt: Date;
  };
  'checkin.requested': {
    tripId: string;
    checkinId: string;
    attempt: number;
    reason: string;
  };
  'checkin.answered': {
    tripId: string;
    checkinId: string;
    answer: 'safe' | 'not_yet' | 'help';
  };
  'checkin.missed': {
    tripId: string;
    checkinId: string;
  };
  /** Nobody answered: the buddy hears it first, before the rest of the circle. */
  'checkin.buddy_due': {
    tripId: string;
    buddyUserId: string;
  };
  'sos.triggered': {
    tripId: string;
    sosId: string;
    triggeredBy: 'button' | 'shake' | 'quiet';
    location?: { lat: number; lng: number };
    ts: Date;
  };
  'alert.requested': {
    tripId: string;
    reason: 'sos' | 'missed_checkin' | 'buddy_nudge' | 'all_clear' | 'trip_started' | 'still_unconfirmed' | 'sos_reminder' | 'sos_stopped';
    contactId?: string;
    summary?: string;
    windowKey?: string;
    /** Leave out everyone with an account: they hear it in the app. */
    emailOnlyPeople?: boolean;
  };
  /** The traveller stopped an SOS with the safe PIN and the trip goes on. */
  'sos.stopped': {
    tripId: string;
    stopId: string;
    /** The circles that heard the SOS; the trip may have narrowed since. */
    circleIds: string[];
  };
  'trip.started': {
    tripId: string;
    userId: string;
  };
  'trip.arrived': {
    tripId: string;
    userId: string;
    previousStatus: string;
  };
  'trip.ended': {
    tripId: string;
    reason: string;
  };
  'share.acknowledged': {
    tripId: string;
    contactId: string;
    contactName: string;
    kind: 'on_my_way' | 'checking' | 'reached';
  };
  'circle.invited': {
    circleId: string;
    inviteeId: string;
    inviterId: string;
  };
  'circle.joined': {
    circleId: string;
    userId: string;
  };
  'circle.left': {
    circleId: string;
    userId: string;
  };
  'follower.responded': {
    tripId: string;
    responderId: string;
    responderName: string;
    kind: 'on_my_way' | 'checking' | 'reached';
  };
  'circle.member_removed': {
    circleId: string;
    userId: string;
  };
  'circle.email_only_removed': {
    circleId: string;
    entryId: string;
  };
  /** An SOS has had no activity for 24 h; sent once per trip. */
  'sos.still_open': {
    tripId: string;
  };
  'circle.deleted': {
    circleId: string;
    name: string;
    deletedBy: string;
    /** Members other than the person who deleted it. */
    memberIds: string[];
    emailOnlyIds: string[];
  };
}

type Handler<K extends keyof EventMap> = (payload: EventMap[K]) => void | Promise<void>;

interface Registration {
  event: keyof EventMap;
  handler: unknown;
  listener: (...args: any[]) => void;
}

class TypedEventBus {
  private emitter = new EventEmitter();
  private registrations: Registration[] = [];

  // Demo scenarios can replace a trip while its handlers are still writing child records.
  private pending = new Map<string, Set<Promise<void>>>();

  async waitForTrip(tripId: string): Promise<void> {
    // A handler can emit another event before it finishes.
    while (this.pending.has(tripId)) await Promise.all(this.pending.get(tripId)!);
  }

  constructor() {
    this.emitter.setMaxListeners(50);
  }

  emit<K extends keyof EventMap>(event: K, payload: EventMap[K]): void {
    this.emitter.emit(event, payload);
  }

  // Handlers run fire-and-forget, so a thrown error or rejected promise must never
  // escape: an unhandled rejection would crash the whole process, including the
  // timers and alert workers that a safety app relies on.
  on<K extends keyof EventMap>(event: K, handler: Handler<K>): void {
    const listener = (payload: EventMap[K]): void => {
      try {
        const result = handler(payload);
        if (result && typeof result.catch === 'function') {
          const task = result.catch((err: unknown) => {
            logger.error({ err, event }, 'Event handler failed');
          });
          if (env.DEMO_ENABLED && 'tripId' in payload) {
            const { tripId } = payload;
            const tasks = this.pending.get(tripId) ?? new Set<Promise<void>>();
            this.pending.set(tripId, tasks);
            tasks.add(task);
            void task.then(() => {
              tasks.delete(task);
              if (!tasks.size) this.pending.delete(tripId);
            });
          }
        }
      } catch (err) {
        logger.error({ err, event }, 'Event handler failed');
      }
    };
    this.registrations.push({ event, handler, listener });
    this.emitter.on(event, listener);
  }

  off<K extends keyof EventMap>(event: K, handler: Handler<K>): void {
    const idx = this.registrations.findIndex((r) => r.event === event && r.handler === handler);
    if (idx === -1) return;
    const [reg] = this.registrations.splice(idx, 1);
    this.emitter.off(event, reg.listener);
  }

  removeAllListeners(): void {
    this.registrations = [];
    this.emitter.removeAllListeners();
  }
}

export const eventBus = new TypedEventBus();
