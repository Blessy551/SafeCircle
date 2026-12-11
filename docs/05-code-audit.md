# SafeCircle code audit (11 Dec 2026)

Scope: `server/` (all modules, agents, timers, alerts, socket), `web/src/`, and the `mobile/lib/` files involved in auth, sockets, navigation, trips, circles, family, places and notifications. About 19.5k lines.

What was run:
- `tsc --noEmit` in `server/`: one error, `Cannot find module 'nodemailer'`. It is in package.json and package-lock, so your local `node_modules` is just stale. Run `npm ci` in `server/`. This is not a code bug.
- `tsc --noEmit` in `web/`: clean.
- Not run: `flutter analyze`, `flutter test` and the server vitest suite. There was no Flutter SDK in the sandbox, and the server tests need a MongoDB binary download. Run them before you trust any fix.

Labels: **[Certain]** = read in the code. **[Likely]** = strong inference that still needs one check, which is listed.

---

## A. Critical: breaks core flows or exposes location

| # | Problem | Where | Why it is wrong | Fix |
|---|---|---|---|---|
| A1 | **Random logouts about every 15 minutes** [Likely; you can reproduce it, see below] | `mobile/lib/services/api/api_client.dart:63,127`, `server/src/modules/auth/auth.service.ts:168` | The access token lasts 15 minutes. Several pollers run at once (notifications every 5 s, home every 15 s, activity 8 s, person 6 s, location batches). When the token expires they all get a 401 together, and **each one calls `/auth/refresh` with the same refresh token**. The first call rotates it. The second call then looks like token reuse, so the server **wipes every refresh token** and the user is logged out on all devices. Two browser tabs cause the same thing, because each tab keeps its own copy of the old refresh token in memory. | Run only one refresh at a time on the client, and re-read the stored tokens before refreshing. Give the server a 30 s grace window for a token that was just rotated. |
| A2 | **An expired session leaves the user stuck** [Certain] | `api_client.dart` `_tryRefresh` returns false and nothing else happens. `family_providers.dart` refresh does `catch (_) {}` | When the refresh fails, the tokens are not cleared and `authProvider` is never told. Screens keep showing errors, or keep failing silently in the notification poller. Nobody is sent to `/login`. | When the refresh finally fails, call `authNotifier.logout()`, show "Your session expired, sign in again", and let the router redirect. |
| A3 | **The traveller's live socket probably never connects in production** [Likely; check DevTools > Network > WS for `Invalid namespace`] | `mobile/lib/services/trip_socket/trip_socket.dart:53` with `SAFECIRCLE_API_URL=https://<domain>/api` | `socket_io_client` reads the URL path `/api` as the namespace `/api`. The server only has the default namespace, and Caddy serves Socket.IO at `/socket.io`, not under `/api`. So status, SOS and ack pushes to the traveller fall back to polling or never arrive. | Connect to the origin (`https://<domain>`) with path `/socket.io`. Pass the token in a way that is re-read on every reconnect. |
| A4 | **Followers see trips without accepting anything** [Certain] | `server/src/modules/family/family.service.ts:84,104` (`circleContactUserIds` inside `followersOf`) | Any account whose email matches a hand-typed contact in **any** of your circles can see **all** your trips in the app, even if they never accepted. This contradicts your decision that "the other person accepts first". | Removed by the circles redesign: only accepted members follow. |
| A5 | **Every trip goes to every follower, whichever circle you pick** [Certain] | `followersOf` is per user, not per trip. It is used by `notifyFollowers`, `startTrip`, `familyStatus`, `personTrip` and `activityFeed` | The "Circle to notify" picker only decides who gets email links. Family members, circle mates and the matched contacts from A4 still get the in-app trip, the notices and the live map. | Store `trip.circleIds[]` and compute followers per trip. That is prompts 6 and 7. |
| A6 | **A removed person keeps live access to the current trip** [Certain] | `server/src/modules/contacts/contacts.service.ts:151`, `server/src/realtime/socket.ts:43` | Deleting a contact does not revoke their share link for open trips. A socket that already joined the watcher room is never checked again, so it keeps getting location pushes until it disconnects. | On removal or leave, revoke their share links on open trips and kick their sockets out of the rooms. |
| A7 | **SOS can be rate-limited** [Certain about the config; real impact depends on traffic] | `server/src/app.ts:62` (100 requests/min per IP), `:100` (20 logins per 15 min per IP) | On campus Wi-Fi many students share one public IP. One person with two tabs open already sends about 30–50 requests a minute from polling. A `POST /me/sos` or `/trips/:id/sos` can get a 429. The login limit is shared by everyone behind that IP. | Exempt the SOS, check-in and location routes from the global limiter. Key authenticated limits by user id instead of IP. Slow the notification poll to 15 s and pause it in hidden tabs. |
| A8 | **Pressing SOS on a trip that already ended still sends SOS alerts** [Certain] | `server/src/modules/sos/sos.service.ts:35` | `triggerSos` loads the trip by id and never checks that it is still open. The alerts go out with links to a trip that shows "Arrived", and the alert worker does not skip `sos`. This happens whenever the phone has a stale active trip, for example one ended on another device. | If the trip is not open as the traveller sees it, send it through `triggerEmergencySos`, which opens a new emergency trip. |

## B. High: wrong behaviour you would notice

| # | Problem | Where | Fix |
|---|---|---|---|
| B1 | **Email and SMS times say UTC** [Certain] | `server/src/agents/dispatcherAgent.ts:85` builds `HH:MM UTC` | Format as IST, for example `9:42 PM IST, 11 Dec`. Keep storing UTC. |
| B2 | **The Back button crashes or strands the user** [Certain] | `checkin_screen.dart:29` opens the countdown with `context.go('/sos-countdown')`, and then `sos_countdown_screen.dart:98,180,186` call `context.pop()` with nothing to pop, which throws a GoRouter error. `/family`, `/notifications` and `/family/person/:id` sit outside the shell, so after a reload or deep link they have no back arrow and no navigation bar. | Add one `goHome(context)` helper and use it for every in-app Back. Give the standalone routes an explicit leading back button. |
| B3 | **Emergency SOS with no trip only alerts the first circle that has contacts** [Certain] | `sos.service.ts:148` | Alert everyone, which is your SOS decision. Prompt 7. |
| B4 | **The "last known location" link in alerts ignores the SOS position** [Certain] | `dispatcherAgent.ts:80` only looks at tracked points | For an SOS without a GPS track the link falls back to `WEB_BASE_URL`, which is useless. The in-app view already uses `lastKnownLocation()` with the SOS coordinates, so reuse that. |
| B5 | **Share links expire mid-emergency, and SOS or alert trips never end** [Certain] | `trips.service.ts:153` sets link expiry to ETA + 12 h. `expireTrip` only moves trips from `active` (`:343`) | A long SOS outlives the watchers' links. A trip stuck in `checkin_due`, `alert` or `sos` stays "SOS active" on everyone's home screen forever. | Extend links while the trip is open. Add a final expiry, for example 24 h after the last activity, for `checkin_due` and `alert` (your call for `sos`). |
| B6 | **The circle view always says "is on the way"** [Certain] | `web/src/pages/CircleView.tsx:646` ignores `ack.kind`. It finds your own ack by name, and socket acks use the name as their React key | "Checking on them" and "Reached them" show as "on the way". Two contacts with the same name collide. The `/share/:token/respond` API has no buttons. | Show the kind, match by contact id, and add the two missing buttons. |
| B7 | **Start Trip and the server disagree about who can follow** [Certain] | `start_trip_screen.dart:347` blocks unless you own a circle with contacts or have family. The server also counts circle mates. The "watching" badge undercounts. | Disappears with the per-trip circle selection. |
| B8 | **Family join codes are a standing location leak** [Certain] | `family.service.ts:61` | You chose instant join, which is fine, but today the code never changes, nobody can remove a member, and anyone who sees the code once can follow everyone's trips. | Keep instant join, and add rotate code (owner) and remove member (owner, PIN). Everyone already gets a "joined" notice. |

## C. Medium

| # | Problem | Where |
|---|---|---|
| C1 | Duplicate hand-typed contacts are allowed. Removing one removes the account's circle membership even when the duplicate stays. [Certain] | `contacts.service.ts` create/update, `circles.service.ts` `removeMemberByEmail`. Goes away with the redesign. |
| C2 | The all-clear email says "has arrived safely" even when the trip was **cancelled** after a duress SOS. [Certain] | `templates.ts` `all_clear`, sent from `cancelTrip` |
| C3 | Invites go to **unverified** accounts. A typo registration can collect a pending invite. [Certain] | `circles.service.ts` `inviteContactIfUser` (no `emailVerified` filter) |
| C4 | `/health` awaits a Mongo ping with no try/catch. On Express 4 a throw leaves the request hanging. [Certain] | `app.ts:78` |
| C5 | Timer handlers schedule the next step before work that can still throw. A retry then schedules the next step twice, for example two `checkin_alert`s. [Certain; low odds] | `checkinAgent.ts` `checkin_reprompt` / `checkin_buddy` |
| C6 | Socket `join_trip` checks the share link once. If the link is revoked or expires later, the socket stays in the room. [Certain] | `socket.ts` (same fix as A6) |
| C7 | The circle view turns off polling as soon as the socket connects, even if `join_trip` failed silently. [Certain] | `CircleView.tsx`. Have the server ack the join and poll until it does. |

## D. Low or housekeeping

- `agoText` shows "50 h ago" for old items (`family_providers.dart:111`). Switch to days after 24 h.
- CORS: `WEB_BASE_URL` has the path `/circle`, so its allowed-origin entry never matches. It works only because `CORS_ORIGINS` has the domain (`server/src/lib/cors.ts`).
- `CLAUDE.md` tells the agent to read `docs/01-...`, but the spec files are at the repo root, so Claude Code will look in the wrong place.
- `mobile/android/` has no Gradle files and no `MainActivity`. `flutter build apk` will fail until the platform is regenerated (app plan, phase A1).
- `infra/safecircle-deploy.pem` and `infra/terraform.tfstate` sit in a OneDrive-synced folder. They are gitignored and not committed (I checked), but OneDrive uploads them, and the state file can contain secrets. Move the key out of OneDrive.
- Route "usual hours" buckets use `getUTCHours()` (`routes.service.ts`). That is internally consistent, so **do not** convert it to IST, or existing profiles shift by 5.5 hours.

## Not bugs, but you asked for them

- Places shows opening hours (`places_screen.dart:432,444`). Prompt 4 removes them from the UI.
- Emails are plain text with raw URLs (`templates.ts`, `smtp.provider.ts` sends `text` only). Prompt 5 adds HTML buttons.

## How to reproduce A1 (5 minutes)
1. Sign in on the website and keep the home page open in **two tabs**.
2. Wait 16 minutes, so the access token expires.
3. Click around in tab 1, then in tab 2. One of them gets "Your session is no longer valid", and from then on both are signed out.
