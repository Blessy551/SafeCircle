# Antigravity prompts (run in order, one per session)

## How to spend fewer credits
- Put `AGENTS.md` in the repo root and the `docs/` folder in the repo before the first prompt. The prompts point to the docs, so you never paste the spec again. If your Antigravity version does not pick up AGENTS.md, paste its text into the workspace rules.
- One phase per session. Commit after each phase. Start a fresh session for the next one so old context is not carried along.
- Use the planning mode only for phases 0, 3 and 6. Use fast mode for the rest.
- If your plan lets you pick a model, use a lighter one for CRUD and UI (phases 1, 2, 5, 6) and the strongest one for phases 3 and 4 (agents, timers).
- Do not ask it to "review everything" or "improve" anything. Ask for the next phase only.
- If a phase fails, paste the exact error, not a description.

## Phase 0: scaffold
```
Set up a monorepo: /server (Node 20, TypeScript, Express, Mongoose, zod, pino, vitest), /web (React, Vite, TypeScript, react-leaflet), /mobile (Flutter app named safecircle). Add docker-compose.yml with MongoDB, .env.example from docs/02-backend-spec.md (Env section), and a working GET /health on the server. Create the server folder structure from docs/02-backend-spec.md with empty placeholder files only where needed. Do not implement features yet. Make sure `npm run dev` works in server and web, and `flutter run` boots a blank themed screen using the tokens in docs/03-ui-spec.md.
```

## Phase 1: auth, circles, contacts
```
In /server implement: users, circles, contacts models and the endpoints /auth/*, /me, /circles, /circles/:id/contacts, /contacts/:id exactly as in docs/02-backend-spec.md. JWT access plus refresh rotation, bcrypt, zod validation, standard error format, rate limits. Contacts have a role (watcher or responder). Add vitest tests for auth and contact CRUD. Do not touch trips yet.
```

## Phase 2: trips, locations, share links, realtime
```
In /server implement trips, locations, shareLinks and responderAcks per docs/01 (sections 5 and 7) and docs/02. Endpoints: POST/GET /trips, GET /trips/:id, POST /trips/:id/locations (batch, dedupe by pointId), /arrive, /cancel, DELETE /trips/:id, share-link endpoints, GET /share/:token with PIN header and lockout, POST /share/:token/ack. Starting a trip creates one share link per contact (hashed token). Add Socket.IO rooms trip:{id} with events location, status, ack, alert. Enforce the trip state machine with atomic updates. Set deleteAt on location docs at trip end (24h TTL index). Tests: state machine, location dedupe, share link PIN, revoke, expiry.
```

## Phase 3: timers, agents, alerts, SOS (use planning mode and the strongest model)
```
In /server implement the agent layer per docs/01 sections 5, 6, 8 and docs/02 (Event bus, Agents, Timers, Alerts). Build: in-process eventBus, Mongo-backed timers with a polling worker and atomic claim, riskAgent (deviation with 2 consecutive points and accuracy filter, long stop, cold-start 500 m corridor), checkinAgent (full escalation ladder with buddy nudge and not_yet cap of 2), dispatcherAgent writing pending alerts with idempotencyKey, alertWorker with backoff 5s/15s/45s max 5, AlertProvider interface with console, SES and SNS implementations (console is default), messageWriter with optional LLM and a 3 second timeout falling back to templates, endpoints POST /trips/:id/checkin and POST /trips/:id/sos (idempotent by sosId, quiet type supported), all-clear email on arrive after alert or sos. Use the templates from docs/02. Write the tests listed in docs/02 (Tests section). Use fake timers.
```

## Phase 4: learned routes and places
```
In /server implement routeProfiles per docs/01 section 9: geohash precision 7 helper, update profiles when a trip ends as arrived, riskAgent uses the learned expected cells when tripCount >= 3 and falls back to the cold-start corridor otherwise, unusual-hour shortens the check-in interval without raising an alert. Add GET/DELETE /me/routes. Also implement GET /places/nearby using Overpass with a geohash-keyed placesCache (7 day TTL) and hoursListed false when opening_hours is missing. Add tests for the learned-route deviation logic.
```

## Phase 5: React circle view
```
In /web build the circle view per docs/03-ui-spec.md (React circle view section) and the theme tokens. Route /t/:token. Use REST GET /share/:token plus Socket.IO for live updates, falling back to polling every 10 seconds. Show react-leaflet map with OSM tiles, written status, last update time, alert banner, PIN screen, expired and revoked screens, and the "I am on my way" button for responders only. No emoji, labeled buttons only, full keyboard support, 3px focus outline. Mobile first.
```

## Phase 6a: Flutter core
```
In /mobile build the core of the Flutter app per docs/03-ui-spec.md: theme from the tokens, bottom nav (Home, Circle, Places, Settings with icon plus text), login and register, My circle (contacts with labeled Edit and Remove, role), Start trip (destination picker on flutter_map, ETA, circle, optional buddy), Live trip screen (map, written status, Mark arrived safe, share links list, responder replies as text). Use Riverpod and go_router. Location is sent in batches every 10 seconds to POST /trips/:id/locations. No emoji, no icon-only buttons.
```

## Phase 6b: Flutter safety features
```
In /mobile add: SOS button (72dp, double ring, fixed bottom center) with 5 second countdown, large Cancel, haptics and sound, duress PIN that shows cancelled but still sends; shake trigger with sensors_plus (3 shakes in 1.5s, adjustable or off in Settings); check-in prompt with the 3 answers; Android foreground service for tracking and shake; Hive outbox with priority for SOS, flush on connectivity change and every 5 seconds while SOS is pending, and a pre-filled sms: composer fallback to the circle contacts; fake call screen with delay buttons and a labeled Quiet SOS button. Follow docs/03-ui-spec.md Flutter notes exactly. Test by running with airplane mode on and confirm the SOS sends once when back online.
```

## Phase 6c: Flutter places and settings
```
In /mobile add Safe places (Police, Hospitals, Open shops filters, List and Map switch, distance, Navigate button, "Hours not listed" label) using GET /places/nearby, and Settings (shake sensitivity, duress PIN, learned routes view and delete, high contrast mode, language strings externalised). Check 200% text scaling and TalkBack labels on every screen.
```

## Phase 7: hardening and deploy
```
Run all tests and fix failures. Then: add helmet and CORS config, make sure share tokens never appear in logs, add a Dockerfile for /server and a short deploy section to the root README for a single AWS instance (or Render) with MongoDB Atlas free tier, SES in sandbox with verified emails, and ALERT_PROVIDER=console fallback. Add a script that scans the repo for emoji and for the words admin, warden and hostel, and fails if found.
```
