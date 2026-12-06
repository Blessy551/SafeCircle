import type http from 'node:http';
import jwt from 'jsonwebtoken';
import { Server as SocketIOServer } from 'socket.io';
import { env } from '../config/env.js';
import { corsOptions } from '../lib/cors.js';
import { resolveAndValidateShareLink } from '../modules/share/share.service.js';
import { TripModel } from '../modules/trips/trips.model.js';

let io: SocketIOServer | null = null;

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
            await socket.join(`trip:${trip._id}`);
          }
          return;
        }

        if (typeof payload?.shareToken === 'string') {
          // Same checks as the HTTP view: revoked, expired, PIN and PIN lockout.
          const link = await resolveAndValidateShareLink(
            payload.shareToken,
            typeof payload.pin === 'string' ? payload.pin : undefined,
          );
          await socket.join(`trip:${link.tripId}`);
        }
      } catch {
        // Ignore invalid socket auth attempts
      }
    });
  });

  return io;
}

export function emitToTrip(
  tripId: string,
  event: 'location' | 'status' | 'ack' | 'alert',
  data: unknown,
): void {
  if (!io) return;
  io.to(`trip:${tripId}`).emit(event, data);
}
