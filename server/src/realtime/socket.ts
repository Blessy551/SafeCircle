import type http from 'node:http';
import jwt from 'jsonwebtoken';
import { Server as SocketIOServer } from 'socket.io';
import { env } from '../config/env.js';
import { corsOptions } from '../lib/cors.js';
import { AppError } from '../lib/errors.js';
import { resolveAndValidateShareLink } from '../modules/share/share.service.js';
import { type ITrip, TripModel } from '../modules/trips/trips.model.js';

let io: SocketIOServer | null = null;

// The traveller and the followers sit in separate rooms, because under duress they must not be
// told the same thing.
const ownerRoom = (tripId: unknown) => `trip:${tripId}:owner`;
const watcherRoom = (tripId: unknown) => `trip:${tripId}:watchers`;
// Each share-link socket also sits in a room of its own, so revoking the link can kick it.
const linkRoom = (linkId: unknown) => `link:${linkId}`;

type TripEvent = 'location' | 'status' | 'ack' | 'alert';
type TripRef = Pick<ITrip, '_id' | 'duress'>;
/** Answer to join_trip, so clients know whether live updates will arrive. */
export type JoinAck = { ok: true } | { ok: false; code: string };

type JoinPayload = { tripId?: string; token?: string; shareToken?: string; pin?: string } | undefined;

/** Puts the socket in the traveller's or the watchers' room and says whether that worked. */
export async function joinTrip(
  socket: { join(room: string): unknown; data: { shareLinkId?: string } },
  payload: JoinPayload,
): Promise<JoinAck> {
  try {
    if (payload?.token) {
      let decoded: { sub?: string; type?: string };
      try {
        decoded = jwt.verify(payload.token, env.JWT_SECRET, { algorithms: ['HS256'] }) as { sub?: string; type?: string };
      } catch (err) {
        return { ok: false, code: err instanceof jwt.TokenExpiredError ? 'TOKEN_EXPIRED' : 'UNAUTHORIZED' };
      }
      if (!decoded.sub || decoded.type !== 'access' || !payload.tripId) return { ok: false, code: 'UNAUTHORIZED' };
      const trip = await TripModel.findOne({ _id: payload.tripId, userId: decoded.sub });
      if (!trip) return { ok: false, code: 'TRIP_NOT_FOUND' };
      await socket.join(ownerRoom(trip._id));
      return { ok: true };
    }

    if (typeof payload?.shareToken === 'string') {
      // Same checks as the HTTP view: revoked, expired, PIN and PIN lockout.
      const link = await resolveAndValidateShareLink(
        payload.shareToken,
        typeof payload.pin === 'string' ? payload.pin : undefined,
      );
      socket.data.shareLinkId = String(link._id);
      await socket.join(linkRoom(link._id));
      await socket.join(watcherRoom(link.tripId));
      return { ok: true };
    }
    return { ok: false, code: 'BAD_REQUEST' };
  } catch (err) {
    return { ok: false, code: err instanceof AppError ? err.code : 'JOIN_FAILED' };
  }
}

export function initSocket(server: http.Server): SocketIOServer {
  io = new SocketIOServer(server, {
    cors: corsOptions,
  });

  io.on('connection', (socket) => {
    socket.on('join_trip', async (payload: JoinPayload, ack?: (res: JoinAck) => void) => {
      const res = await joinTrip(socket, payload);
      if (typeof ack === 'function') ack(res);
    });
  });

  return io;
}

/**
 * Disconnects every socket that joined through these share links. Called when a link is revoked,
 * so a removed person stops getting live updates at once; emits do not re-check links.
 */
export function disconnectShareLinks(linkIds: string[]): void {
  if (!io || linkIds.length === 0) return;
  io.in(linkIds.map(linkRoom)).disconnectSockets(true);
}

export function emitToWatchers(trip: TripRef, event: TripEvent, data: unknown): void {
  io?.to(watcherRoom(trip._id)).emit(event, data);
}

export function emitToOwner(trip: TripRef, event: TripEvent, data: unknown): void {
  io?.to(ownerRoom(trip._id)).emit(event, data);
}

/** Tells everyone on the trip, except the traveller while the trip is under duress. */
export function emitToTrip(trip: TripRef, event: TripEvent, data: unknown): void {
  emitToWatchers(trip, event, data);
  if (!trip.duress) emitToOwner(trip, event, data);
}
