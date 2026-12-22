# SafeCircle

## Heads up after this merge

- **main is ahead of production** until the deploy and the two database migrations have run. Only Shritan deploys; do not run `infra/deploy.ps1` or `infra/deploy.sh` yourself.
- **Local development:** if your local database has data from before this merge, run both migrations from `server/`, in this order, with your `server/.env`:
  `node --env-file=.env scripts/migrate-circles.mjs`, then `node --env-file=.env scripts/migrate-trips-circles.mjs` (add `--dry-run` first to preview). Or start with a fresh, empty database.
- **App changes:** the family screens are gone. Circles and Contacts are now tabs, and each circle has its own page (members, join code, invites, email-only people).

A safety companion for students. Start a trip, share it live with the people you trust, and if something goes wrong, SafeCircle tells them for you.

SafeCircle runs as a **website** (Flutter web) with a lightweight **circle view** that your trusted people open from an alert link. No install and no account are needed on their side.

**Live app: https://safecircle-app.duckdns.org/**

## Features

- **Live trip sharing** on OpenStreetMap. Your circle follows you in real time.
- **One-tap SOS** and **shake-to-SOS**, with a short countdown so accidental triggers can be cancelled. SOS works with or without a trip: without one, the server opens an emergency trip so your circle can follow you. It never waits more than 3 seconds for GPS, and it tells you who was alerted. If you are offline, it says so and opens a text message to your contacts as a backup.
- **Fake call** that looks and sounds real: a looping ringtone, vibration, a caller voice with natural pauses, a call timer, and a Quiet SOS that sends silently.
- **Family.** Link family members by circle email or a family group with an invite code. See everyone's trip status on the home screen. When a family member starts a trip, sends an SOS, misses a check-in or arrives, everyone gets an in-app notice plus email or SMS.
- **Check-ins.** If you haven't arrived by your ETA, SafeCircle asks if you're safe. Answer "safe", "not yet" or "help".
- **Escalation ladder.** No answer means a re-prompt, then an in-app notice to your circle (and one email to contacts with no account).
- **Trusted circle.** Watchers get a link to follow your trip. Responders can acknowledge an SOS.
- **Share links** with hashed tokens, an optional PIN, and lockout after repeated wrong PINs.
- **Email and SMS alerts** through AWS SES and SNS. A console provider is used for local development.
- **Offline-safe SOS.** The client queues SOS, check-ins and location points and retries them until they go through.
- **Live GPS tracking** with your path drawn on the map and the GPS status in words.
- **Safe places nearby** (police, hospitals, pharmacies) from several OpenStreetMap servers at once, with the last saved list shown if they are all down.
- **Learned routes** to flag deviations.

SafeCircle is for personal safety between a student and the people they choose. It has no admin, warden or hostel features, by design.

## Try it live

Open **https://safecircle-app.duckdns.org/** in a browser. It works on a phone or a laptop, and it needs location permission.

| Address | What it is |
| --- | --- |
| https://safecircle-app.duckdns.org/ | The student app |
| `https://safecircle-app.duckdns.org/circle/t/<token>` | The circle view. Watchers get this link in an alert, so there is nothing to open by hand |
| https://safecircle-app.duckdns.org/api/health | API health check |

### Trying it with your own account

1. Create an account and add a trusted contact.
2. Start a trip with an ETA a few minutes away. The site is served over HTTPS, so the browser can share your real location.
3. On a laptop, you can fake movement in Chrome DevTools under **Sensors**.
4. Let the ETA pass without answering to see the check-in and escalation flow, or press SOS.

## Architecture

| Part | Folder | Stack |
| --- | --- | --- |
| API and agents | `server/` | Node, Express, TypeScript, MongoDB, Socket.IO |
| Student app (website) | `mobile/` | Flutter, built for web |
| Circle view | `web/` | React, Vite, Leaflet |
| Local database | `docker-compose.yml` | MongoDB 7 |

How the server stays reliable:

- **Typed in-process event bus.** The risk, check-in and dispatcher agents react to events. A handler that throws is logged and never takes the server down.
- **Durable timers in MongoDB.** Check-in reminders and escalations survive restarts. A timer is claimed atomically, retried with backoff, and stale ones are recovered.
- **Alert outbox with a worker.** Alerts are retried with backoff. They are deduplicated by an idempotency key. Alerts that no longer matter (the trip already ended) are skipped.
- **Trip state machine** with atomic transitions: `active`, `checkin_due`, `alert`, `sos`, `arrived`, `cancelled`, `expired`.
- **Idempotent writes.** SOS, check-in answers and location points can be safely resent.

## Limits of a website

- A browser can't track location while the screen is locked or the tab is in the background. The page asks the browser to keep the screen on while a trip is active, and it re-syncs when you come back to it.
- If the page goes quiet, the server still escalates on its own and your circle sees your last known location.
- Shake-to-SOS needs motion sensors. On iPhone, Safari asks for motion permission once, after a tap in Settings.
- Vibration is not available on iOS Safari. An alert tone is played instead.
- The fake call's voice uses the browser's built-in speech. It needs the sound on, and on iOS the phone must not be on silent.

## Deployment

The live site runs on one AWS EC2 instance with Docker Compose: MongoDB, the API, and Caddy, which gets the HTTPS certificate from Let's Encrypt. Everything is on one domain:

| Path | Serves |
| --- | --- |
| `/` | Student app (Flutter web) |
| `/api/*` | API |
| `/socket.io/*` | Live trip updates |
| `/circle/*` | Circle view |

The setup and redeploy steps are in [`infra/DEPLOY.md`](infra/DEPLOY.md).

## Local development

You only need this to work on the code. To use SafeCircle, open the [live app](https://safecircle-app.duckdns.org/).

### Prerequisites

- Node.js 20 or newer
- Docker (for MongoDB)
- Flutter SDK (stable) with Chrome

### Run it locally

You need three terminals: the server, the website and, optionally, the circle view.

#### 1. Database

```bash
docker compose up -d
```

#### 2. Environment

```bash
cp .env.example .env     # on Windows: copy .env.example .env
```

Set `JWT_SECRET` and `JWT_REFRESH_SECRET` to long random values. Leave `ALERT_PROVIDER=console` for local work, and alerts print in the server terminal instead of being sent.

#### 3. Server

```bash
cd server
npm install
npm run dev
```

The API is at http://localhost:4000.

#### 4. Website (the student app)

The first time only, generate the web platform files:

```bash
cd mobile
flutter create . --platforms web
```

Then:

```bash
flutter pub get
flutter run -d chrome --release --web-port 5174 --dart-define=SAFECIRCLE_API_URL=http://localhost:4000
```

If you leave out `SAFECIRCLE_API_URL`, the website uses `http://localhost:4000`. Use `--release`: a debug build is several times slower and makes the app feel laggy.

#### 5. Circle view (optional)

This is the page your watchers open from an alert link.

```bash
cd web
npm install
npm run dev
```

It runs at http://localhost:5173. Alert links look like `WEB_BASE_URL/t/<token>`, and in local development you can copy them from the server terminal.

#### Test scenarios and a fake location

The app has no demo logins. For local development and tests, starting the server with `DEMO_ENABLED=true` adds the `/demo` API, which signs in sample people and runs situations such as a missed check-in or SOS. Alerts print in the server terminal. Geolocation works on `localhost`. Anywhere else it needs HTTPS. Share links are printed in the server terminal, so you can open them to watch a trip in the circle view.

### Tests

```bash
cd server && npm test        # API, agents, timers, alerts, family, demo
cd mobile && flutter test    # app smoke test
node scripts/check-repo.mjs  # no emoji, no admin, warden or hostel roles
```

The server tests run against an in-memory MongoDB and cover trip transitions, check-in and SOS idempotency, emergency SOS without a trip, family notifications, timers, alerts, share-link PIN lockout and CORS. The database's unique indexes are built before the first request, so duplicate alerts cannot slip in on a fresh database.

### Configuration

All server settings are environment variables. See `.env.example`.

| Variable | Purpose |
| --- | --- |
| `PORT` | API port, default `4000` |
| `MONGO_URI` | MongoDB connection string |
| `JWT_SECRET`, `JWT_REFRESH_SECRET` | Token signing secrets. Share-link tokens are also encrypted with a key derived from `JWT_SECRET`, so changing it breaks old alert links |
| `APP_BASE_URL` | Public URL of the API |
| `WEB_BASE_URL` | Public URL of the circle view. It is always allowed by CORS |
| `CORS_ORIGINS` | Extra browser origins allowed by CORS, comma separated. Set this to your deployed website, for example `https://safecircle.example.com` |
| `ALERT_PROVIDER` | `console` (log only), `smtp` (real email, SMS only logged) or `aws` (SES email and SNS SMS). New accounts must enter a code sent by email. With `console` the code is only in the server log, so use `smtp` or `aws` in production |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM` | Used when `ALERT_PROVIDER=smtp` |
| `AWS_REGION`, `SES_FROM`, `SNS_SENDER_ID` | Used when `ALERT_PROVIDER=aws` |
| `LLM_ENABLED`, `GEMINI_API_KEY` | Optional message wording. Off by default |
| `OVERPASS_URL` | OpenStreetMap Overpass endpoint for nearby safe places. Backup servers are tried at the same time |
| `DEMO_ENABLED` | Set to `true` to add the `/demo` API for local development and tests. Off when missing, and always off when `NODE_ENV=production` |

In development, any `http://localhost:<port>` or `http://127.0.0.1:<port>` origin is allowed by CORS. In production only `WEB_BASE_URL` and `CORS_ORIGINS` are.

## Project docs

The requirements, system design, backend spec and UI spec are in the repository root as `01-requirements-and-system-design.md`, `02-backend-spec.md` and `03-ui-spec.md`.
