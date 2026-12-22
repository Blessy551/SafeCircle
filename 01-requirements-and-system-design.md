# SafeCircle: Requirements and System Design (v1.1)

Safety companion for students. Live trip sharing, one-tap SOS, and an agent layer that notices missed check-ins and unusual routes, then alerts a trusted circle.

Design principle: no institution in the loop. Only people the user picks can see them. The v1.0 hostel/college admin dashboard was removed on purpose, because institution-level tracking of students invites misuse. Do not build any admin role, hostel model or admin routes.

## 1. Actors

| Actor | Role | Client |
|---|---|---|
| User | Starts trips, answers check-ins, triggers SOS | Flutter app |
| Watcher | Circle member who follows the live map and gets alerts | Per-person link (React web view), email, SMS |
| Responder | Circle member who can also tap "I am on my way" | Same link, extra button |

Circle members never need an account or an app install. Each gets a personal link per trip.

## 2. Functional requirements

| ID | Requirement | Priority |
|---|---|---|
| FR-1 | CRUD circles and contacts (name, relationship, email, phone, role watcher or responder). At least one contact required to start a trip. | P0 |
| FR-2 | Start trip: destination, expected arrival, circle, optional buddy (one contact). | P0 |
| FR-3 | Live location on OpenStreetMap. Each contact gets a personal link: unguessable token, view-only, revocable, expires at trip end, optional PIN. | P0 |
| FR-4 | SOS by one tap or shake. 5 second cancel window. Payload has location and tripId. Idempotent. | P0 |
| FR-5 | Quiet SOS: a duress PIN entered on the cancel screen shows "cancelled" but still alerts the circle silently. A labeled Quiet SOS button also exists on the fake call screen. | P1 |
| FR-6 | Check-in "Did you reach safely?" with 3 answers (see section 5). | P0 |
| FR-7 | Escalation ladder on missed check-in (section 6). | P0 |
| FR-8 | Risk detection: route deviation and long stop. | P0 |
| FR-9 | Learned routes: after a few trips, "unusual" is judged against the user's own history (section 9). | P1 |
| FR-10 | Responder tap "I am on my way" is shown to the user as written text. | P1 |
| FR-11 | Alerts by email (AWS SES) and SMS (AWS SNS) behind a provider interface. | P0 |
| FR-12 | Offline SOS: queue locally, retry, and open a pre-filled SMS to the circle as fallback. | P0 |
| FR-13 | Android foreground service keeps tracking and shake detection alive. | P0 |
| FR-14 | Safe-place finder (police, hospitals, open shops) from OpenStreetMap Overpass. Missing opening hours show as "Hours not listed". | P1 |
| FR-15 | Fake call with caller name and delay. Works offline. | P1 |
| FR-16 | Trip log, trip history, retention rules. | P0 |
| FR-17 | Privacy controls: delete a trip, see who opened each link, view and delete learned routes. | P2 |

Out of scope: emergency-services dispatch, wearables, paid maps, any institution or admin access. Known limit: iOS restricts background shake detection.

## 3. Non-functional requirements

| Area | Target |
|---|---|
| Latency | Location visible to circle in about 3 s. SOS alert dispatched within 10 s after the 5 s cancel window ends. |
| Reliability | SOS is recorded before sending is attempted. Alerts retry with backoff. Delivery status stored. |
| Security | HTTPS, bcrypt, JWT access and refresh tokens, share tokens stored hashed, rate limits, input validation. |
| Privacy | Location collected only during a trip. Raw points deleted 24 h after trip end. Only coarse cells kept for learned routes. |
| Battery | Adaptive sampling (section 8). |
| Cost | Free OSM, AWS low-volume tiers, console alert provider in dev. |
| Accessibility | WCAG 2.2 AA (see UI spec). |

## 4. Architecture

```
Flutter app (user)            React circle view (watcher/responder, via link)
   |  REST + Socket.IO              |  REST + Socket.IO
   +---------------+----------------+
                   v
        Express API (stateless, JWT / share-token auth)
          |-- modules: auth, circles, trips, locations, checkins, sos, share, places, routes
          |-- event bus (in process)
          |      |-- Risk agent       (location.received -> risk.detected)
          |      |-- Check-in agent   (owns the escalation ladder)
          |      |-- Dispatcher agent (alert.requested -> alert docs)
          |-- Timer worker (polls MongoDB for due timers)
          |-- Alert worker (sends pending alerts, retries)
                   v
   MongoDB          AWS SES / SNS         OpenStreetMap tiles + Overpass
```

v1 is a modular monolith: one deployable, clear module boundaries, so it can be split later. Do not build microservices.

## 5. Trip state machine

States: `active`, `checkin_due`, `alert`, `sos`, `arrived`, `cancelled`, `expired`.

| From | Event | To |
|---|---|---|
| none | trip started | active |
| active | ETA passed or risk event | checkin_due |
| checkin_due | answer: safe | arrived |
| checkin_due | answer: not yet (max 2, each adds 10 min) | active |
| checkin_due | answer: help | sos |
| checkin_due | ladder finished with no answer | alert |
| active, checkin_due, alert | SOS fired | sos |
| active | user taps Mark arrived safe | arrived |
| alert, sos | user taps Mark arrived safe | arrived (circle gets an all-clear) |
| active, checkin_due | user cancels | cancelled |
| active | ETA + 12 h with no activity | expired |

Every transition is a single atomic update on the trip document, so state is never half-changed.

## 6. Escalation ladder (all values configurable)

1. Trigger (ETA passed or risk event): state `checkin_due`, prompt user with push, sound, vibration. 2 minute window.
2. No answer: re-prompt once, 2 minute window.
3. No answer and a buddy is set: tell the buddy in the app. 2 minute window.
4. No answer: state `alert`. The circle and the traveller get an in-app notice. Contacts with no account get one email. No SMS, no repeats, and never an SOS.
5. SOS skips the ladder. After the cancel window, alert the whole circle at once.

Risk thresholds: deviation over 300 m from the expected route for 2 consecutive points (ignore points with accuracy over 100 m). Long stop is over 15 minutes within a 30 m radius while farther than 100 m from the destination.

## 7. Data model (MongoDB)

| Collection | Key fields |
|---|---|
| users | name, email, phone, passwordHash, duressPinHash, shakeEnabled |
| circles | ownerId, name |
| contacts | circleId, name, relationship, email, phone, role (watcher, responder) |
| trips | userId, circleId, buddyContactId, destination {lat,lng,label}, expectedArrival, extensions, status, startedAt, endedAt, endedReason |
| locations | tripId, pointId (client uuid), lat, lng, accuracy, ts |
| checkins | tripId, promptedAt, respondedAt, result (safe, extended, help, missed), attempt |
| riskEvents | tripId, type (deviation, long_stop), detectedAt, details |
| sosEvents | sosId (client uuid), tripId, triggeredBy (button, shake, quiet), location, ts |
| alerts | tripId, reason, contactId, channel (email, sms), status (pending, sent, failed), attempts, nextAttemptAt, idempotencyKey, providerMessageId |
| shareLinks | tripId, contactId, tokenHash, pinHash, expiresAt, revokedAt, views [{at, ua}] (capped at 50) |
| responderAcks | tripId, contactId, at |
| routeProfiles | userId, originCell, destCell, cells {cell: count}, hourBuckets, tripCount |
| timers | type, tripId, dueAt, status (pending, claimed, done, cancelled), payload |
| placesCache | geohashKey, type, results, fetchedAt |

Indexes: locations (tripId, ts) plus unique (tripId, pointId) plus TTL on a `deleteAt` field set at trip end + 24 h. sosEvents unique sosId. timers (status, dueAt). alerts (status, nextAttemptAt) plus unique idempotencyKey. shareLinks unique tokenHash. trips (userId, status). placesCache TTL 7 days.

## 8. System design concepts used (learn these)

| Concept | Where it is used | Why |
|---|---|---|
| Modular monolith | Whole backend | Fast to build and debug, easy to split later |
| Stateless API | Express with JWT | Any instance can serve any request, so it scales horizontally |
| Durable timers | `timers` collection plus worker | `setTimeout` is lost on restart. A missed check-in must still fire after a crash |
| Atomic claim | Worker uses findOneAndUpdate to claim a timer | Two instances cannot fire the same timer twice |
| Idempotency | Client-generated `sosId`, `pointId`, `checkinId`, plus alert `idempotencyKey` | Retries and double taps cannot create duplicate SOS or duplicate SMS |
| Outbox pattern | Alert is saved as `pending`, then sent by a worker | The SOS is on record even if SES or SNS is down |
| Retry with backoff | Alert worker: 5 s, 15 s, 45 s, max 5 tries | Survives short provider outages without hammering them |
| Provider interface | `AlertProvider` (console, SES, SNS) | Swap or mock providers, develop without AWS or SMS cost |
| Offline-first client | Local outbox in Flutter, ordered flush, dedupe by id | The phone has no signal exactly when it matters |
| Event-driven agents | In-process event bus | Agents stay decoupled from HTTP code and are easy to test |
| Write batching | Client sends points in batches | Fewer requests, less battery |
| Adaptive sampling | 10 s on trip, 5 s after a risk event, 30 s when battery under 15% | Accuracy when needed, battery saved otherwise |
| Geospatial indexing | Geohash cells, Overpass cache keyed by cell | Cheap "near me" lookups and fewer calls to a free API |
| Data lifecycle | TTL indexes | Privacy by default, storage stays small |
| Rate limiting | Per IP and per user, strict on share-token and PIN attempts | Stops token guessing and abuse |
| Token hygiene | Share tokens stored as SHA-256, refresh token rotation | A database leak does not leak live links |
| Consistency | Atomic single-document trip updates. Locations are eventually consistent | Strong where it matters (state), relaxed where it does not (map points) |
| Graceful degradation | LLM text is optional with a 3 s timeout and a template fallback | A slow LLM must never delay an alert |
| Observability | Structured logs with requestId, /health, alert delivery counters | You can see why an alert did not go out |
| Scaling path (documented, not built) | Redis adapter for Socket.IO, BullMQ for timers, multiple API instances | Know the next step without paying for it now |

Failure modes to handle:

| Failure | Behaviour |
|---|---|
| Phone offline at SOS | Queue SOS, retry every 5 s, open pre-filled SMS composer |
| SES or SNS down | Alert stays pending, backoff retries, status visible |
| Server restarts mid-ladder | Timers are in MongoDB, worker resumes them |
| Duplicate SOS taps | Same `sosId`, one event |
| GPS jitter | Accuracy filter plus 2 consecutive points before a risk event |
| Share link leaked | Per-contact revoke, optional PIN, expiry at trip end |
| Socket drops | Client reconnects and fetches latest state over REST |

## 9. Learned routes (the AI part, rule-first)

1. Convert each point to a geohash of precision 7 (about 150 m cells).
2. When a trip ends as `arrived`, store origin cell, destination cell, visited cells with counts, and the hour bucket in `routeProfiles`. Increment `tripCount`.
3. On a new trip, look up a profile by origin and destination cell. If `tripCount` is 3 or more, the expected route is cells with count 2 or more plus their 8 neighbours. A deviation is the current cell and its neighbours all being outside the expected set for 2 consecutive points.
4. Cold start (no profile): a point is off the way when going through it makes the trip over 1.5 times the straight line from origin to destination, and at least 1 km longer.
5. Unusual hour for this route: shorten the check-in interval. Do not raise an alert on this alone.
6. Where an LLM is used: it writes a one-line plain-language summary for the alert ("Riya left her usual route near the metro 6 minutes ago"). Detection never depends on it. Be clear about this split in the demo.

## 10. Acceptance criteria

1. Start a trip, a watcher opens their link and sees the live map update.
2. One tap or a shake triggers SOS and the circle gets email and SMS after the 5 s window.
3. A missed check-in climbs the full ladder and ends in a circle alert.
4. Deviation and long stop each trigger a check-in.
5. With airplane mode on, SOS is queued and the SMS composer opens. When the network returns, the queued SOS is sent exactly once.
6. A duress PIN shows "cancelled" on screen and still alerts the circle.
7. A responder taps "I am on my way" and the user sees it as text.
8. The share link stops working after the trip ends, and after revoke.
9. Raw location points are gone 24 h after the trip.
10. No emoji in any string, email or SMS. No admin or hostel code anywhere.
