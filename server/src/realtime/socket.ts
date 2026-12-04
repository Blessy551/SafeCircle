import type http from 'node:http';
import jwt from 'jsonwebtoken';
import { Server as SocketIOServer } from 'socket.io';
import { env } from '../config/env.js';
import { sha256 } from '../lib/ids.js';
import { ShareLinkModel } from '../modules/share/share.model.js';
import { TripModel } from '../modules/trips/trips.model.js';

let io: SocketIOServer | null = null;

export function initSocket(server: http.Server): SocketIOServer {
  io = new SocketIOServer(server, {
    cors: {
      origin: env.WEB_BASE_URL,
      credentials: true,
    },
  });

  io.on('connection', (socket) => {
    socket.on('join_trip', async (payload: { tripId?: string; token?: string; shareToken?: string }) => {
      try {
        if (payload?.token) {
          const decoded = jwt.verify(payload.token, env.JWT_SECRET) as { sub?: string };
          if (!decoded.sub || !payload.tripId) return;
          const trip = await TripModel.findOne({ _id: payload.tripId, userId: decoded.sub });
          if (trip) {
            await socket.join(`trip:${trip._id}`);
          }
          return;
        }

        if (payload?.shareToken) {
          const link = await ShareLinkModel.findOne({
            tokenHash: sha256(payload.shareToken),
            revokedAt: null,
            expiresAt: { $gt: new Date() },
          });
          if (link) {
            await socket.join(`trip:${link.tripId}`);
          }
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
