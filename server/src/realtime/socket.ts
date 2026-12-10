import type http from 'node:http';
import jwt from 'jsonwebtoken';
import { Server as SocketIOServer } from 'socket.io';
import { env } from '../config/env.js';
import { corsOptions } from '../lib/cors.js';
import { resolveAndValidateShareLink } from '../modules/share/share.service.js';
import { type ITrip, TripModel } from '../modules/trips/trips.model.js';

let io: SocketIOServer | null = null;

// The traveller and the followers sit in separate rooms, because under duress they must not be
// told the same thing.
const ownerRoom = (tripId: unknown) => `trip:${tripId}:owner`;
const watcherRoom = (tripId: unknown) => `trip:${tripId}:watchers`;

type TripEvent = 'location' | 'status' | 'ack' | 'alert';
type TripRef = Pick<ITrip, '_id' | 'duress'>;

export function initSocket(server: http.Server): SocketIOServer {
  io = new SocketIOServer(server, {
    cors: corsOptions,
  });

  io.on('connection', (socket) => {
    socket.on('join_trip', async (payload: { tripId?: string; token?: string; shareToken?: string; pin?: string }) => {
      try {
        if (payload?.token) {
          const decoded = jwt.verify(payload.token, env.JWT_SECRET) as { sub?: string; type?: string };
          if (!decoded.sub || decoded.type !== 'access' || !payload.tripId) return;
          const trip = await TripModel.findOne({ _id: payload.tripId, userId: decoded.sub });
          if (trip) {
            await socket.join(ownerRoom(trip._id));
          }
          return;
        }

        if (typeof payload?.shareToken === 'string') {
          // Same checks as the HTTP view: revoked, expired, PIN and PIN lockout.
          const link = await resolveAndValidateShareLink(
            payload.shareToken,
            typeof payload.pin === 'string' ? payload.pin : undefined,
          );
          await socket.join(watcherRoom(link.tripId));
        }
      } catch {
        // Ignore invalid socket auth attempts
      }
    });
  });

  return io;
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
