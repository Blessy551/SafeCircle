# SafeCircle: Backend Spec

Read `01-requirements-and-system-design.md` first. This file is the build detail.

## Stack
Node 20, TypeScript, Express, Mongoose, zod (validation), jsonwebtoken, bcrypt, socket.io, pino, helmet, express-rate-limit, vitest, supertest, mongodb-memory-server. Docker Compose for MongoDB in dev.

## Structure
```
server/src/
  app.ts  server.ts
  config/env.ts                 zod-validated env
  modules/{auth,circles,contacts,trips,locations,checkins,sos,share,places,routes}/
      *.routes.ts  *.service.ts  *.model.ts  *.schema.ts
  agents/{eventBus,riskAgent,checkinAgent,dispatcherAgent,messageWriter}.ts
  timers/{timerService,worker}.ts
  alerts/{provider,console.provider,ses.provider,sns.provider,templates,alertWorker}.ts
  realtime/socket.ts
  lib/{geo,geohash,logger,errors,ids}.ts
server/tests/
```

## Env
`PORT, MONGO_URI, JWT_SECRET, JWT_REFRESH_SECRET, APP_BASE_URL, WEB_BASE_URL, ALERT_PROVIDER (console|aws), AWS_REGION, SES_FROM, SNS_SENDER_ID, LLM_ENABLED (true|false), GEMINI_API_KEY, OVERPASS_URL`

## Conventions
- Every route validates with zod. Errors return `{ error: { code, message } }` with a plain-language message.
- Auth: bearer JWT (access 15 min, refresh 30 days with rotation). Share endpoints use the share token, not JWT.
- Rate limits: general 100/min/IP. Share-token and PIN endpoints 10/min/IP. Lock a link for 15 min after 5 wrong PINs.
- All timestamps are UTC ISO strings. Client-generated UUIDs for `pointId`, `sosId`, `checkinId`.
- Services hold logic. Routes stay thin. Agents only talk through the event bus.

## API

| Method and path | Auth | Purpose |
|---|---|---|
| POST /auth/register, /auth/login, /auth/refresh, /auth/logout | none or refresh | Accounts |
| GET /me, PUT /me | JWT | Profile, shake setting, duress PIN |
| GET/POST /circles, PUT/DELETE /circles/:id | JWT | Circles |
| GET/POST /circles/:id/contacts, PUT/DELETE /contacts/:id | JWT | Contacts with role |
| POST /trips | JWT | Start trip. Creates one shareLink per contact and returns link list. Needs at least one contact |
| GET /trips, GET /trips/:id | JWT | History and detail |
| POST /trips/:id/locations | JWT | Batch of `{pointId,lat,lng,accuracy,ts}`. Dedupes by pointId. Broadcasts to the trip room |
| POST /trips/:id/checkin | JWT | `{checkinId, answer: safe, not_yet, help}`. `help` fires SOS |
| POST /trips/:id/sos | JWT | `{sosId, triggeredBy: button, shake, quiet, location}`. Idempotent on sosId |
| POST /trips/:id/arrive | JWT | Ends trip, cancels timers, sends all-clear if state was alert or sos |
| POST /trips/:id/cancel | JWT | Ends trip as cancelled |
| DELETE /trips/:id | JWT | Deletes trip and all its data |
| GET /trips/:id/share-links | JWT | Per-contact status, last opened time |
| DELETE /trips/:id/share-links/:contactId | JWT | Revoke one link |
| GET /share/:token | token (+ PIN header) | Trip status text, last location, route so far, acks, role |
| POST /share/:token/ack | token | Responder only: "I am on my way" |
| GET /places/nearby?lat&lng&type&radius | JWT | Police, hospital, shop via Overpass. Cached by geohash cell. Missing hours returns `hoursListed: false` |
| GET /me/routes, DELETE /me/routes | JWT | View and clear learned route profiles |
| GET /health | none | Liveness plus Mongo ping |

## Realtime (Socket.IO)
Client joins `trip:{id}` with JWT or share token (+ PIN).
Server emits: `location {lat,lng,ts,accuracy}`, `status {state,label,updatedAt}`, `ack {contactName,at}`, `alert {reason,at}`.
If the socket is down, the client polls `GET /share/:token` every 10 s.

## Event bus
`location.received, risk.detected, checkin.requested, checkin.answered, checkin.missed, sos.triggered, alert.requested, trip.arrived, trip.ended`

## Agents (deterministic, no LLM in the decision path)
- **Risk agent** on `location.received`: apply section 6 and 9 rules. Emit `risk.detected` at most once per 5 minutes per type. Read thresholds from config.
- **Check-in agent**: owns the ladder. Creates timers for prompt, re-prompt, buddy nudge, circle alert. Handles answers: safe, not_yet (max 2, +10 min), help.
- **Dispatcher agent** on `alert.requested`: build recipients, write `alerts` docs as `pending` with `idempotencyKey = tripId:reason:contactId:window`. It does not send.
- **messageWriter**: if `LLM_ENABLED`, ask the LLM for a one-line summary with a 3 s timeout. On any failure use the template. Never block dispatch.

## Timers
`timerService.schedule(type, tripId, dueAt, payload)` and `cancelForTrip(tripId)`. Worker polls every 2 s, claims with `findOneAndUpdate({status:'pending', dueAt:{$lte:now}} -> claimed)`, runs the handler, marks done. On boot, any `claimed` older than 60 s goes back to `pending`.

## Alerts
```ts
interface AlertProvider { send(a: { channel: 'email'|'sms'; to: string; subject?: string; body: string }): Promise<{ id: string }> }
```
Implementations: console (dev default), SES (email), SNS (SMS). Worker picks `pending` or `retry` alerts, backoff 5 s, 15 s, 45 s, max 5, then `failed`. Email goes for every reason. SMS only for `sos`, `missed_checkin`, `buddy_nudge`. Every alert contains name, reason, time, last location link and that contact's own share link.

Templates (plain text, no emoji, SMS under 160 chars):
- SMS SOS: `SafeCircle: {name} pressed SOS at {time}. Live location: {link} Please call them now.`
- SMS missed check-in: `SafeCircle: {name} has not confirmed arrival. Last seen {time}. Live: {link}`
- Email all-clear: `{name} has arrived safely. You no longer need to follow this trip.`
- Quiet SOS uses the normal SOS wording.

## Retention
At trip end set `deleteAt = endedAt + 24h` on its location docs. Keep trips, checkins, alerts and sosEvents for the user's history. Learned routes keep only coarse cells.

## Tests (required, keep them focused)
1. Trip state machine transitions, including illegal ones.
2. SOS idempotency (same `sosId` twice gives one event, one alert set).
3. Ladder timing with fake timers, including buddy nudge and the not_yet cap.
4. Timer worker resumes after a simulated restart.
5. Risk agent: deviation needs 2 consecutive points, long stop, accuracy filter, learned route vs cold start.
6. Alert worker retries then marks failed, and never double-sends.
7. Share link: wrong PIN lockout, revoke, expiry at trip end.
8. Location batch dedupe.
