import { EventEmitter } from 'node:events';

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
  'sos.triggered': {
    tripId: string;
    sosId: string;
    triggeredBy: 'button' | 'shake' | 'quiet';
    location?: { lat: number; lng: number };
    ts: Date;
  };
  'alert.requested': {
    tripId: string;
    reason: 'sos' | 'missed_checkin' | 'buddy_nudge' | 'all_clear';
    contactId?: string;
    summary?: string;
    windowKey?: string;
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
}

class TypedEventBus {
  private emitter = new EventEmitter();

  constructor() {
    this.emitter.setMaxListeners(50);
  }

  emit<K extends keyof EventMap>(event: K, payload: EventMap[K]): void {
    this.emitter.emit(event, payload);
  }

  on<K extends keyof EventMap>(event: K, handler: (payload: EventMap[K]) => void | Promise<void>): void {
    this.emitter.on(event, handler);
  }

  off<K extends keyof EventMap>(event: K, handler: (payload: EventMap[K]) => void | Promise<void>): void {
    this.emitter.off(event, handler);
  }

  removeAllListeners(): void {
    this.emitter.removeAllListeners();
  }
}

export const eventBus = new TypedEventBus();
