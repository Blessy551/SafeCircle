# Claude Code prompts: website fixes, circles redesign, Android app

Run them **in order, one branch each**. Merge and deploy before starting the next, unless a prompt says otherwise. Every prompt assumes Claude Code follows `CLAUDE.md` (read the code first and report, new branch, smallest change, tests, summary).

Before you start: in `server/` run `npm ci` (your `node_modules` is missing `nodemailer`), and take a fresh `mongodump` of production.

Decisions these prompts are built on (change them here before running if you change your mind):
- D1. Circle and Family become one thing: **Circle**. Everyone in a circle sees the trips that are shared with that circle. Mutual, like a family.
- D2. Ways in: invite by **name search, which the invitee accepts**, or a **join code, which joins instantly**. The owner can rotate the code and remove members.
- D3. A trip is shared with **one or more circles chosen at start**. Default: the circles used last time, or all of them the first time.
- D4. **SOS reaches everyone**, meaning every circle the user is in, whatever the trip was shared with.
- D5. **Contacts** = a directory of every person you share at least one circle with. It is not a separate list you type into.
- D6. Old hand-typed contacts **without an account** keep getting alerts as "email-only" people on their circle, so no parent silently stops getting SOS emails. They only get alerts about trips of **the person who added them**, never other members' trips. New ones cannot be added. (Open question for you: drop them later, or allow adding by email again?)
- D7. Store times in UTC, **show them in IST** (Asia/Kolkata, UTC+05:30, no daylight saving).
- D8. In-app **Back always goes to /home**.

---

## Prompt 1: session refresh, live socket, rate limits (audit A1, A2, A3, A7)

```
Read docs/05-code-audit.md items A1, A2, A3 and A7, then the code they point to. Report what you find before changing anything. If the code does not match the audit, stop and tell me.

Fix four things. Nothing else.

1. Token refresh (mobile/lib/services/api/api_client.dart)
   - Only one refresh may run at a time. Concurrent 401s wait for the same in-flight refresh Future and then retry once with the new access token.
   - Before refreshing, re-read accessToken/refreshToken from SharedPreferences. Another browser tab may already have rotated them. If the stored access token differs from the one that got the 401, retry with the stored one without refreshing.
   - Give _tryRefresh a 10 s timeout.
   - When refresh finally fails (non-200, or timeout after one retry), clear tokens and notify AuthNotifier so the router sends the user to /login, and show a SnackBar: "Your session expired. Sign in again." Use a callback or stream from ApiClient, not a circular provider import.
   - The notifications poller (core/providers/family_providers.dart) must not swallow errors: log them with debugPrint, and stop polling once auth goes false.

2. Server refresh grace window (server/src/modules/auth/auth.service.ts refreshTokens)
   - When a refresh token is rotated, keep its hash with replacedAt = now for 30 seconds instead of deleting it straight away.
   - If a token that was replaced less than 30 s ago is presented again, issue a fresh pair and do NOT wipe the user's other tokens. Only a token that is unknown, or was replaced more than 30 s ago, triggers the existing "revoke everything".
   - Prune replaced entries older than 30 s on every save.
   - Tests in server/tests: (a) two parallel refreshes with the same token both succeed, (b) the same token reused after 31 s revokes all, (c) logout still works.

3. Traveller socket (mobile/lib/services/trip_socket/trip_socket.dart)
   - io.io() currently gets AppConfig.apiBaseUrl (https://<domain>/api), so socket_io_client treats "/api" as a namespace. Connect to the origin of apiBaseUrl with path '/socket.io' (Caddy proxies /socket.io/*). Locally, apiBaseUrl http://localhost:4000 must keep working.
   - On every (re)connect send the CURRENT access token, read from ApiClient at emit time, not captured once.
   - If join_trip is rejected because the token expired, trigger one refresh through ApiClient and re-join.
   - Make the server's join_trip handler reply with an ack callback { ok: true } or { ok: false, code }, so clients know the join worked. Update web/src/pages/CircleView.tsx to treat the socket as live only after ok:true. Until then keep the 10 s polling.

4. Rate limits (server/src/app.ts)
   - Exempt from the global limiter: POST /me/sos, POST /me/sos/cancel, POST /trips/:id/sos, POST /trips/:id/checkin, POST /trips/:id/locations.
   - For requests with a valid Bearer access token, key the global limiter by user id (decode with jwt.verify; on failure fall back to IP). Unauthenticated routes stay keyed by IP.
   - Login/register stay strict, but raise to 50 per 15 min per IP, because campus Wi-Fi shares IPs. Add a comment saying why.
   - Flutter: slow the notifications poll from 5 s to 15 s, and pause it while the browser tab is hidden (use web_bridge for visibility, no-op on Android).

Tests: server tests for 2 and 4 (the limiter is off in NODE_ENV=test, so unit-test the keyGenerator and the skip function directly). Run server tests and flutter analyze. Run npm run build in web/.
Manual test to list in your summary: two tabs open, wait 16 min, click in both, still signed in. Live trip on the deployed site shows a WebSocket to /socket.io with no "Invalid namespace" error.
```

## Prompt 2: Back always goes to Home (audit B2)

```
Read docs/05-code-audit.md B2. Report before changing.

Goal: every in-app Back control goes to /home. No GoError "There is nothing to pop" anywhere.

- Add mobile/lib/core/navigation/go_home.dart with `void goHome(BuildContext context) => context.go('/home');`.
- Replace context.pop() / Navigator.pop() used as *page* Back in: sos_countdown_screen.dart (lines ~98, 180, 186), checkin_screen.dart, fake_call_screen.dart, family_person_screen.dart, notifications_screen.dart, and the circles screens. Do NOT change pops that close dialogs, bottom sheets or the PIN dialogs, or pops that return a value to a caller (pin_setup_screen returns true, keep it).
- The standalone routes outside the ShellRoute (/sos-countdown when finished, /checkin, /fake-call, /notifications, /family/person/:id) get an explicit AppBar leading back arrow that calls goHome, so it shows even after a page reload or deep link (automaticallyImplyLeading cannot know).
- Android system back (and browser back inside the shell): wrap the shell's non-home pages in PopScope(canPop: false, onPopInvokedWithResult: goHome). On /home, leave default behaviour.
- Keep SOS countdown's existing PopScope rule: you cannot leave while the countdown is running, unless sent or cancelled.
- Landing page: "Start a trip" uses context.push to /live-trip or /start-trip. Change it to context.go so Back from there goes to /home, not the landing page.

Add a widget test: open /sos-countdown with context.go (no stack), finish or cancel it, tap Back, and expect /home with no exception. Run flutter analyze and flutter test.
```

## Prompt 3: show times in IST (audit B1)

```
Read docs/05-code-audit.md B1 and the "do not convert route buckets" note in section D. Report every place that shows an absolute date or time to a person (server email/SMS/notification text, Flutter, web), before changing.

Rules:
- Storage, API payloads and timers stay UTC ISO strings. Do NOT touch routes.service.ts getUTCHours buckets.
- Server: add server/src/lib/time.ts with formatIst(date, { withDate?: boolean }) using Intl.DateTimeFormat('en-IN', { timeZone: 'Asia/Kolkata', hour: 'numeric', minute: '2-digit', hour12: true, day: 'numeric', month: 'short' }). Output like "9:42 PM IST" or "9:42 PM IST, 11 Dec". Replace dispatcherAgent.ts `toISOString().slice(11,16) + ' UTC'`. Use the date form when the event is not today in IST. Check that the server Docker base image has full ICU (official node images do). Add a test that formatIst(new Date('2026-12-11T16:12:00Z')) contains '9:42 PM' and 'IST'.
- Flutter: add mobile/lib/core/time/ist.dart: toIst(DateTime utc) = utc.toUtc().add(5h30m), plus formatIstTime / formatIstDateTime that append " IST". Use it wherever an absolute time is shown (trip_status_card "Arrive by", start trip arrival preview, live trip). Leave relative "5 min ago" text as it is, but fix agoText to show days after 24 h ("2 d ago").
- Start trip arrival picker: the TimeOfDay the user picks is an IST wall-clock time. Build the arrival as IST, convert to UTC for the API, and handle "picked time already passed today, so it means tomorrow" in IST. Unit-test arrivalFor with a device clock that is not IST.
- Web (CircleView.tsx): any absolute time (expected arrival, if shown) through Intl with timeZone 'Asia/Kolkata' and an " IST" suffix.

Run server tests, flutter analyze/test, web build.
```

## Prompt 4: hide opening hours in Places

```
Places must not show opening hours. In mobile/lib/features/places/places_screen.dart, remove the hours text from each place row (around lines 432 and 444), so the row shows the name, type and distance only. Remove the now-unused hoursNotListed string from app_strings.dart if nothing else uses it. Leave the server places API unchanged (smallest change). Update any Flutter test that asserted hours text. Run flutter analyze and flutter test.
```

## Prompt 5: HTML emails with buttons

```
Read server/src/alerts/templates.ts, smtp.provider.ts, ses.provider.ts, console.provider.ts, provider.ts, alerts.model.ts and agents/dispatcherAgent.ts. Report before changing.

Goal: every email is HTML with real buttons, and still has a plain-text part.

- AlertPayload and AlertModel get an optional `html` field. SMTP sends { text, html }, SES sends Html and Text bodies, console logs the text only. SMS is unchanged.
- templates.ts: renderEmailContent returns { subject, text, html }. Build the HTML from one layout function:
  - table-based layout, all styles inline, max-width 560px, system font stack, no images, no external CSS, works in Gmail app and web.
  - "Bulletproof" buttons (a table cell with background colour plus an <a>), at least 44px tall, full width on mobile.
  - Colours from 03-ui-spec.md. Red ONLY for SOS. Navy for normal primary buttons. No emoji.
  - HTML-escape every dynamic value (user names, destination labels, the LLM summary). Names are user input. Add a test that a name like `<script>` comes out escaped.
- Buttons per email:
  - SOS: [Open live trip] primary, [Open location in Google Maps] (https://www.google.com/maps/search/?api=1&query=LAT,LNG), [Call NAME] as a tel: link with the traveller's phone, [Call 112] tel:112.
  - Silent SOS (duress): same, but NO "Call NAME" button. Keep the existing "do not call or text them" warning as a highlighted box at the top.
  - Missed check-in and still unconfirmed: [Open live trip], [Open location in Google Maps], [Call NAME].
  - Buddy nudge: [Open live trip], [Call NAME].
  - Trip started: [Follow live trip].
  - All-clear: no button. Fix the wording: "arrived safely" only when the trip ended as arrived. A trip cancelled after an SOS says "NAME has ended the trip and is marked safe." (audit C2). Pass the end reason into the template.
  - Verification code: the code large and spaced out in a box. No button.
- Leave out the Maps button when there is no location at all (do not link WEB_BASE_URL as a "location").
- dispatcherAgent: load the traveller's phone (select 'name phone'). For the location, use the same lastKnownLocation logic as family.service.ts, newest of tracked point and SOS position (audit B4). Export it from one place, do not copy it.
- Keep a plain-text part with the same content and the full URLs written out.

Tests: snapshot-free assertions in server tests. The SOS html contains the live link, the maps link and tel:112. The silent SOS html contains no tel: link to the traveller. Escaping works. The all-clear wording is right for arrived and for cancelled. Run server tests. Then send one real test email of each kind to me (use a dev script, not production data) and list how to run it.
```

## Prompt 6: one Circle model (server + migration)

```
Read docs/05-code-audit.md A4, A5, A6, B8, C1, C3, and the decisions D1, D2, D5, D6 at the top of docs/07-claude-code-prompts.md. Read every file in server/src/modules/circles, contacts, family, and anything that imports them (grep). Report the current model and every caller before changing anything.

Build ONE Circle concept on the server. Family groups and hand-typed circle contacts go away as separate ideas. Do not use the word "admin" anywhere (CLAUDE.md forbids admin roles). The creator is the "owner".

Data model (server/src/modules/circles/circles.model.ts):
  Circle {
    name (1-60), ownerId,
    code: unique 6 chars from the existing no-0/O/1/I alphabet,
    members: [{ userId, joinedAt, via: 'owner'|'invite'|'code' }]   // owner is also a member
    emailOnly: [{ _id, name, email, phone, relationship }]           // migrated legacy contacts only (D6)
    timestamps
  }
  Index members.userId and code. Keep CircleInvite as it is (circleId, inviterId, inviteeId, status).

Endpoints (thin routes, logic in circles.service.ts, zod schemas):
  GET    /circles                     circles I am a member of: id, name, isOwner, code (members can see it), members [{userId, name, isYou, isOwner}], emailOnly [{id, name, relationship}] (owner only), pendingInvites count (owner)
  POST   /circles                     { name } creates with me as owner and a fresh code
  PATCH  /circles/:id                 { name } owner only
  DELETE /circles/:id                 owner only, body { pin }, requirePin. The duress PIN returns 204 and changes nothing (same pattern as deleteContact today)
  POST   /circles/:id/code/rotate     owner only, returns the new code
  POST   /circles/join                { code } joins INSTANTLY (D2), idempotent. Strict rate limit stays (move the /family/groups/join limiter here)
  POST   /circles/:id/invites         { userId } from /contacts/search. Any member may invite. Only verified accounts (C3). No self-invite. Already member gives 409
  GET    /circles/invites             (existing behaviour)
  POST   /circles/invites/:id/accept  adds to members with via 'invite'. Check the circle still exists and the invite is pending. Drop the "still a contact" check
  POST   /circles/invites/:id/decline
  DELETE /circles/:id/members/:userId owner only, body { pin }, duress = fake success. Owner cannot remove themself
  POST   /circles/:id/leave           a member leaves. If the owner leaves, ownership passes to the longest-standing member. If nobody is left, delete the circle
  DELETE /circles/:id/email-only/:entryId  owner only, body { pin }
  GET    /contacts                    D5 directory: every user sharing >= 1 circle with me: { userId, name, phone, circles: [{id, name}] }, sorted by name
  GET    /contacts/search?name=       keep as is
Remove: /family/groups*, /circles/:id/contacts*, PUT/DELETE /contacts/:id. Keep /family/status, /family/activity, /family/people/:userId/* and /notifications paths for now (the Flutter app uses them). Their logic changes in prompt 7.

Events: keep circle.invited, circle.joined, circle.left, and add circle.member_removed { circleId, userId }. Joining by code also emits circle.joined. Notification texts stay plain, no emoji.

When someone leaves or is removed (A6): emit an event that prompt 7 will use to revoke their share links. Here, just emit it and add a TODO test placeholder that prompt 7 fills in.

Migration: server/scripts/migrate-circles.mjs, idempotent, with --dry-run that prints counts. Run with the same env as the server.
  - FamilyGroup becomes Circle: same name and code (keep the code if it does not collide, otherwise generate one), owner = first memberId, members via 'code'.
  - Old Circle (ownerId, memberIds, contacts):
      owner becomes owner member; memberIds become members via 'invite';
      each Contact: email matches a member, skip. Matches a VERIFIED account that is not a member, create a pending CircleInvite if none exists. No account, push to emailOnly (D6).
      Generate a code if missing.
  - Mark migrated docs (migratedFrom field) so a second run does nothing.
  - Do NOT delete the old collections in this prompt. Print what could be dropped later.
  - Trip, ShareLink and Alert migration happens in prompt 7. Do not touch trips here.

Keep the server working during deploy: until prompt 7 ships, startTrip and dispatcher still read Trip.circleId. Make sure they still work against migrated circles (the old circle _id is kept as the new circle _id so trips keep pointing to it, and contacts for alerts come from emailOnly + members). Explain in your summary exactly how you kept this working.

Tests (server/tests/circles_unified.test.ts): create, join by code (instant, idempotent), rotate code (old code fails), invite + accept, invite to an unverified account rejected, remove member (safe PIN removes, duress PIN fakes success, wrong PIN 403), owner leaves so ownership passes, last member leaves so the circle is deleted, /contacts directory dedupes people in two circles, migration dry-run and real run on fixture data, and a second run changes nothing.
Delete or rewrite the old family.test.ts / circle_members.test.ts cases that test removed behaviour. List every test you deleted and why.
Run all server tests.
```

## Prompt 7: share a trip with chosen circles, SOS to everyone (server)

```
Read docs/05-code-audit.md A4, A5, A6, A8, B3, B5, C6, and decisions D3, D4 in docs/07-claude-code-prompts.md. Prompt 6 (unified circles) is merged. Report the current trip, follower, share-link and dispatcher flow before changing.

1. Trip model: replace circleId with circleIds: ObjectId[] (min 1 for a normal trip). Replace buddyContactId with buddyUserId (must be a member of one of the chosen circles, not the traveller). createTripSchema: circleIds: string[] min 1, max 20. Validation: every circle must contain the traveller, and the union of the circles must contain at least one other member or email-only person, else 400 NO_FOLLOWERS "Pick a circle with at least one other person in it."
   Migration script server/scripts/migrate-trips-circles.mjs: circleId becomes [circleId]. An open trip with circleId null (family-only before) gets all of the user's circles. Idempotent, --dry-run.

2. Followers are per trip now. Add trips/followers.service.ts:
   - tripRecipients(trip): distinct members of trip.circleIds minus the traveller (accounts) + emailOnly entries ONLY from circles the TRAVELLER OWNS. Email-only people were one person's own contacts (a parent). They must never get emails about other members' trips. Test this.
   - sosRecipientPhones(userId): phones of all members of all the user's circles + email-only entries of circles the user owns. Expose as GET /me/sos-recipients (traveller only) for the app's offline SMS fallback (A4).
   - canView(viewerId, trip): viewer is a member of at least one of trip.circleIds.
   - Rewrite family.service familyStatus / personTrip / activityFeed / respondToPerson / notifyFollowers / notifyFamilyOfResponse / followerAlertRecipients on top of these. Someone in my directory whose current trip is NOT shared with any of my circles shows as "No trip shared with you". Never leak destination or location.
   - Delete followersOf, followedBy, circleContactUserIds, circleMateIds once nothing uses them.

3. Share links per recipient: ShareLink gets recipientUserId | emailOnlyId (one of them) in place of contactId. Keep reading contactId for old links until they expire, then remove it in a follow-up. Every account recipient AND every email-only person gets a personal link, so the email button opens the live view without logging in. Store them encrypted, same as now.

4. SOS reaches everyone (D4). In triggerSos and triggerEmergencySos: before alerting, set trip.circleIds = union(trip.circleIds, all circles the user is a member of) and create share links for the new recipients. Do it in one idempotent function, so a retried SOS does not duplicate links. Under duress the traveller must not see this change: the toJSON mask must keep showing them what they saw.
   triggerEmergencySos: no more "first circle with contacts". The emergency trip uses all circles. If the user is in no circle with anyone else in it, keep the NO_CONTACTS error and wording.

5. Audit A8: if POST /trips/:id/sos targets a trip that is not open for the traveller (isShownOpen false), route to triggerEmergencySos with the same sosId instead of alerting on the ended trip. Test it.

6. Audit A6 + C6: when a member is removed or leaves (event from prompt 6), or an email-only entry is deleted, revoke their links on every OPEN trip they were following, and remove their sockets from the watcher rooms. Track socket to shareLinkId in socket.data, and add disconnectShareLink(linkId) in realtime/socket.ts. Kick sockets when a link is revoked; do not re-check the link on every emit.

7. Audit B5: while a trip is open, share links must not expire. Push expiresAt forward on each location batch and status change, to max(current, now + 12h). Add an auto-end: a trip in checkin_due or alert with no location, check-in or status activity for 24 h moves to expired with endedReason 'stale'. Do NOT auto-end trips in sos. Instead, after 24 h of no activity, send one "SOS still open" reminder email to the recipients and an in-app notice to the traveller. Timers via the existing timer service.

8. Dispatcher: recipients = tripRecipients(trip) (accounts by email, email-only by email), deduped by lowercased email. Missed check-in, buddy nudge and still-unconfirmed go to the trip's circles (after an SOS that is everyone, because of step 4). Trip started goes to the trip's circles. The idempotency key uses the recipient id (user-<id> or eo-<id>).

Tests: share with circle A only, so a member of circle B (not in A) cannot see the trip, gets no notice and no email. Share with A+B, so a person in both gets exactly one email. SOS on an A-only trip, so B members get SOS email + in-app + a working link. Duress SOS, so the traveller's GET /trips/:id still looks unchanged. Removed member's link returns 410 and their socket stops getting events. SOS on an ended trip opens an emergency trip. Link expiry is extended while open. checkin_due goes stale after 24 h, sos does not auto-end. Run all server tests.
Deploy order note in your summary: deploy server, run migrate-circles, run migrate-trips-circles, then deploy the Flutter app from prompt 8 straight after. Say what breaks if the Flutter app is late.
```

## Prompt 8: Circles + Contacts UI and trip circle picker (Flutter)

```
Prompts 6 and 7 are merged (server API described in them). Read mobile/lib/features/circle/*, features/family/*, features/trip/start_trip_screen.dart, live_trip_screen.dart, core/widgets/app_shell.dart, core/providers/family_providers.dart, home_screen.dart, and 03-ui-spec.md. Report which screens and providers use the removed endpoints before changing.

Navigation: the bottom/side nav item "Circle" becomes "Circles". Inside it, a two-tab header: "Circles" | "Contacts". Remove the /family route (redirect /family to /circle). Remove family_groups_screen.dart, contact_form.dart and shared_circles_panel.dart once nothing uses them. All page Back goes through goHome (prompt 2).

Circles tab:
- Pending invites at the top as cards: "NAME invited you to CIRCLE" [Accept] [Decline].
- Each circle is a card: name, "Owner" tag if mine, member avatars (initials) + count, and the join code with [Copy] and [Share] (share text: "Join my SafeCircle circle CIRCLE with code ABC123 at https://safecircle-app.duckdns.org").
- Top actions: [New circle] and [Join with code] (dialog, 6-char code, uppercase, shows the server's error message).
- Circle detail page (push route /circle/:id): members list (You / Owner tags), email-only people under "Get email alerts only (no app)" with an info line, [Add people] which opens name search (/contacts/search, min 3 letters, shows name + masked email, Invite button, "Invited" state), [Rotate code] (owner, confirm dialog: "The old code stops working"), [Remove] per member (owner, PIN dialog via pin_gate_dialog), [Leave circle] (confirm; if owner, say who becomes owner), [Delete circle] (owner, PIN).
- Every list has loading, empty, error-with-retry and success states.

Contacts tab (D5):
- A list of everyone from GET /contacts: name, the circles you share as small chips, [Call] (tel: link), and tap opens /family/person/:userId (existing screen). Search box filters locally by name.
- Empty state: "People appear here when you share a circle with them." with buttons [New circle] and [Join with code].

Start trip (start_trip_screen.dart):
- Replace "Circle to notify" with "Share this trip with": a multi-select chip per circle, showing name and member count. Default: the circles used for the last trip (save the ids in SharedPreferences), else all.
- Under it: "N people will follow this trip". Distinct people across the selected circles, excluding me, email-only included. Tap to expand the names.
- Buddy picker: the people from the selected circles (accounts only), optional.
- Validation copy: no circle selected gives "Pick at least one circle." Selected circles have nobody else gives "These circles only have you in them. Invite someone first." with a button to the Circles tab.
- POST /trips with circleIds and buddyUserId.
- Under the selector, one line of helper text: "If you press SOS, everyone in all your circles is alerted."

Live trip: show "Shared with: CIRCLE A, CIRCLE B" under the status. After an SOS, show "All your circles", except under duress (the server masks it; just render what the server returns).

Home: the family/following cards keep working through /family/status. Rename any "Family" wording to "Circles".

Tests: widget tests for the join-code dialog (error shown), start trip validation (none selected; only-me circles), multi-select default from saved prefs, and the contacts empty state. Run flutter analyze and flutter test. Build web release locally to check nothing web-only broke.
```

## Prompt 9: remaining audit fixes

```
Read docs/05-code-audit.md B6, C4, C5, C7 and the CLAUDE.md docs-path note in section D. Prompts 1-8 are merged. Report what still applies before changing.

- B6 (web/src/pages/CircleView.tsx): render each response by kind: on_my_way "is on the way", checking "is checking on NAME", reached "has reached NAME". Match "my own response" by contactId from the share view payload (add the viewer's link-recipient id to GET /share/:token, call it viewerId). Use stable React keys from the server id. Add [I am checking on them] and [I reached them] buttons that call the existing /share/:token/respond endpoint. Keep [I am on my way] as the primary button.
- C4: wrap the /health Mongo ping in try/catch. On error answer 503 with mongo: 'error'.
- C5: make checkin_reprompt and checkin_buddy idempotent. Before scheduling the next timer, check that a pending timer of that type for this trip and checkinId does not already exist.
- C7: in CircleView, keep polling until the server acks join_trip ok (already added in prompt 1; verify it).
- CLAUDE.md: change docs/01-... and docs/02-..., docs/03-... paths to the real root paths (01-requirements-and-system-design.md, etc.). Change nothing else in CLAUDE.md.
Tests for C4 and C5 in server/tests. Run server tests, web build, flutter analyze.
```

## Prompt 10: regression pass before the app work starts

```
Do not write new features. Run: server tests, flutter analyze, flutter test, web build. Fix only what fails.
Then write MANUAL_TEST.md at the repo root with a numbered checklist I can run on the live site with two accounts (A and B) and one email-only parent address:
login in two tabs past 16 min; Back from every page goes Home; times show IST in app and emails; Places shows no hours; create circle, join by code, rotate code, invite by name + accept, remove member with PIN and with duress PIN; Contacts tab lists B with shared circles; trip shared with one circle only, so a non-member cannot see it; SOS reaches everyone and the email has working buttons (live trip, Maps, call, 112); silent SOS email has no call button; removed member's open link stops working; SOS on a stale ended trip opens a new emergency trip.
Keep it under 2 pages.
```

---

## Android app prompts (after prompt 10 passes on the live site; see docs/06-app-implementation-plan.md)

Coverage check (every plan phase and Play requirement has a prompt):

| Need | Prompt |
|---|---|
| Android project exists, signed release build, API 36 | A1 |
| Tracking with the screen off, permissions, battery exemption | A2 |
| Push instead of polling | A3 (if you say no to Firebase, skip it; A5 then keeps a 15 s poll) |
| SOS works offline and in the background | A4 |
| Battery and data savings | A5 |
| Offline maps | A6 (blocked until you pick a tile provider) |
| Real fake call | A7 |
| Account deletion, privacy policy, secure tokens, forced update | A8 (Play requires these) |
| Play Console forms, closed test with 12 testers, test matrix on 4 phones | A9 |

Not included on purpose: iOS, and opening share links in the app (watchers keep using the website).

### A1: regenerate the Android platform

```
Read docs/06-app-implementation-plan.md phase A1 and mobile/android/. The folder is incomplete (no Gradle, no MainActivity). Report what exists before changing.
- From mobile/, regenerate Android only: flutter create --org dev.slipstream --project-name safecircle --platforms=android .  Keep lib/, test/, pubspec.yaml and web/ untouched. Show me the git diff of anything outside android/ before keeping it.
- applicationId and namespace dev.slipstream.safecircle, minSdk 24, targetSdk 36, compileSdk 36, app label "SafeCircle".
- Merge the existing AndroidManifest permissions back in, EXCEPT remove ACCESS_BACKGROUND_LOCATION (plan: foreground service only). Keep the flutter_foreground_task service entry with foregroundServiceType="location".
- android/local.properties must be gitignored. Check, and untrack it if it is tracked.
- Versioning: versionName from pubspec version, and versionCode = the build number after "+". Write in mobile/README.md how to bump it for every Play upload.
- Release signing: read a keystore path and passwords from android/key.properties (gitignored). Add key.properties and *.jks to .gitignore. Write the keytool command in mobile/README.md. Do NOT create the keystore inside the repo or OneDrive. Tell me where to put it, and that losing it means I can never update the app (unless I use Play App Signing, which you should recommend).
- App icon: use flutter_launcher_icons only if I approve the dependency. Ask first.
- Build both: flutter build apk --release and flutter build appbundle --release, with --dart-define=SAFECIRCLE_API_URL=https://safecircle-app.duckdns.org/api. Report paths and sizes.
- Smoke test on a phone: sign in, open every tab, start and end a trip. List anything web-only that crashes on Android (web_bridge calls, wakelock, motion permission).
```

### A2: native trip runtime and permissions

```
Read docs/06-app-implementation-plan.md A2, services/location/location_service.dart, services/foreground/foreground_service.dart, core/widgets/trip_runtime.dart, services/web/web_bridge*.dart. Report how tracking works on web vs Android today.
- ONE foreground service only: flutter_foreground_task (already a dependency), type location, started from the visible activity at trip start. Its notification: "SafeCircle trip active, sharing your location on the way to DESTINATION", with an action that opens the app. Do NOT also turn on geolocator's own foregroundNotificationConfig (that would mean two services and two notifications). The geolocator stream runs in the main isolate and stays alive because the foreground service keeps the process running.
- Location settings on Android: high accuracy, distanceFilter 15 m, interval 10 s. Points keep going through the existing Hive outbox so offline batches survive.
- Permission flow at the first trip start, each step with our own explanation screen first (Play requires a prominent disclosure before asking for location): 1) while-in-use location, 2) notifications (Android 13+), 3) battery-optimisation exemption (open the system screen; never block the trip if refused; show the maker-specific steps for Samsung, OnePlus, Poco/Xiaomi, Nothing).
- If location is denied: the trip cannot start, with a clear message and a button to app settings. SOS must still work without location (it already does on the server).
- Stop the service on arrive, cancel, expired, logout, and when the server says the trip is not open. On app start, if a trip is open, restart the service.
- No ACCESS_BACKGROUND_LOCATION anywhere.
- Tests: unit-test the permission-step state machine. Manual: 30-minute walk with the screen off and the app swiped away from recents. Points must arrive with no gap over 60 s while there is network. Give me the exact steps for the Nothing, Samsung, OnePlus and Poco phones, including each maker's battery setting to check.
```

### A3: push notifications (only if you said yes to Firebase)

```
Read docs/06-app-implementation-plan.md A3. I will create the Firebase project and give you google-services.json (app) and a service-account JSON (server). The service-account JSON is a secret: load it from a file path in an env var (FCM_SERVICE_ACCOUNT_PATH), never commit it, add the variable to the infra .env template and to docker-compose.prod.yml as a mounted file.
Server: firebase-admin (say why before adding). DeviceToken model (userId, token unique, platform, lastSeenAt); POST /me/devices and DELETE /me/devices/:token. Prune tokens FCM reports as invalid. A PushProvider behind the same pattern as AlertProvider (console by default, fcm when the env var is set).
Send push to recipient ACCOUNTS (same recipient logic as emails, from prompt 7) for: SOS, missed check-in, still unconfirmed, trip started (trip's circles only), circle invite, someone responding to your trip. SOS and missed check-in at high priority on the "safecircle_alerts" channel; the rest on "safecircle_updates". A silent SOS push says "Silent SOS: NAME may be in danger. Do not call or text them." Under duress never push anything to the traveller's own devices.
App: firebase_messaging + flutter_local_notifications for showing data messages in the foreground. Register the token after login and on token refresh, delete it on logout. Ask for the notification permission in A2's flow (do not ask twice). Tapping a notification opens /family/person/:userId (or /circle for invites). Lower the notifications poll to 60 s on Android while push works; web is unchanged.
Tests: server unit tests with a fake PushProvider (right recipients, duress never pushes to the traveller, invalid tokens pruned). Manual: phone B with the app swiped away, phone A presses SOS, B gets the push within 5 s.
```

### A4: SOS hardening

```
Read docs/06-app-implementation-plan.md A4 and services/sos/sos_sender.dart, services/shake/shake_service.dart, services/outbox/outbox_service.dart. Report before changing.
- Shake SOS keeps working with the screen off while a trip runs (the foreground service from A2 keeps the process alive; check sensors keep delivering events with the screen off on the 4 phones, and say what you found).
- Offline fallback: if the SOS POST fails because there is no network, after the countdown open the SMS app (url_launcher sms: with a body) prefilled to the numbers from GET /me/sos-recipients (prompt 7): "SOS from NAME. My location: https://www.google.com/maps/search/?api=1&query=LAT,LNG. Sent from SafeCircle." Without a location, leave the link out. The outbox keeps retrying the server SOS. Do NOT add SEND_SMS.
- Cache /me/sos-recipients in Hive after login, after any circle change, and once a day, so the fallback works offline. Clear it on logout.
- Duress: a silent SOS must never open the SMS app (the person forcing them could see it).
- Strong haptic pattern when the server confirms the SOS. A different pattern if it is only queued.
- Unit tests for the fallback decision logic (online, offline, duress, no recipients cached). Manual test steps in airplane mode.
```

### A5: battery and data savings

```
Read docs/06-app-implementation-plan.md A5, location_service.dart, outbox_service.dart, family_providers.dart and every Timer.periodic in mobile/lib. First measure, then change: give me the steps to record a baseline (battery % per hour and MB per hour on a 1-hour trip, screen off) on one phone, and wait for my numbers before tuning.
Then:
- Adaptive GPS: stopped (speed < 0.5 m/s for 2 min) = 60 s interval and 50 m filter; walking = 10 s / 15 m; vehicle (speed > 6 m/s) = 5 s / 30 m. Switch on speed from the fixes themselves, no activity-recognition permission. During SOS, alert or checkin_due always use the walking settings or better.
- Batch location uploads every 30 s (SOS: send immediately), and keep idempotent pointIds.
- Server: enable gzip responses (compression middleware, say why before adding) and accept gzip request bodies from the app.
- Polling: every periodic poll pauses when the app is in the background and no trip is running, and backs off (x2 up to 2 min) after errors. Home, activity and person screens poll only while visible.
- Map tiles: set flutter_map's tile cache so tiles are reused between screens (no bulk downloading; offline areas are A6).
Repeat the measurement and report before/after numbers. Do not tune past what the numbers show.
```

### A6: offline maps (run only after you choose a tile provider)

```
Tile provider: PROVIDER_NAME, key in --dart-define=MAP_TILES_KEY (never commit it). Read its terms first and quote the line that allows offline/bulk caching in your report. If it does not allow it, stop.
- Settings > "Offline map": the user downloads one area (a circle around a point they pick, radius up to 5 km, zoom 12-17). Show the estimated size first, download only on Wi-Fi unless they say otherwise, show progress, allow cancel and delete. Use a maintained flutter_map caching package (name it and say why before adding).
- Maps use the offline tiles when there is no network, and fall back to a plain grid with the route line if a tile is missing.
- Keep the OSM attribution, plus the provider's attribution.
- Website builds keep the current tile URL, unchanged.
Widget test for the size estimate, manual test in airplane mode.
```

### A7: fake call v2

```
Read features/fakecall/fake_call_screen.dart and docs/06-app-implementation-plan.md (open question 4). Constraint: on Android 14+ Play revokes USE_FULL_SCREEN_INTENT for apps without calling or alarm features, and SCHEDULE_EXACT_ALARM is not granted by default. Do not use either permission.
- Scheduling "call me in 1/2/5/10 min" works while the app is open OR a trip is running (the process is alive): a Dart timer, then a high-priority heads-up notification on its own "safecircle_fake_call" channel with the ringtone sound and vibration, that opens the fake-call screen. With the screen unlocked and the app open, go straight to the screen.
- If no trip is running and the user leaves the app, say clearly before scheduling: "Keep SafeCircle open, or start a trip, so the call can ring."
- The caller name and voice lines stay as they are now. No real phone call is placed.
- Test on the 4 phones with the screen locked during a trip. Report which ones show the heads-up notification on the lock screen.
```

### A8: Play compliance: account deletion, privacy policy, secure tokens, forced update

```
Read auth.service.ts, settings_screen.dart, api_client.dart. Play requires apps with account creation to offer account deletion in the app AND through a web link. Report before changing.
1. Server DELETE /me, body { password, pin }. Wrong password or PIN gives 403 (counts toward the PIN lockout). The duress PIN returns 204 and deletes nothing. The safe PIN deletes the user and everything tied to them: their trips, locations, check-ins, SOS events, alerts, share links, responder acks they made, notifications to and from them, device tokens, route profiles, refresh tokens; removes them from every circle (ownership passes, or an empty circle is deleted); withdraws their invites. An open trip is ended first (the circles get the normal "trip ended" status). Write one service with a test that checks every collection is empty for that user afterwards.
2. Web deletion page (Play needs a link that works without the app): a Flutter web route /delete-account that signs in and calls DELETE /me, plus a short explanation of what is deleted. Link it from the website footer and Settings.
3. App Settings > "Delete account": explanation, then password + PIN, then sign out.
4. Privacy policy: write PRIVACY.md from what the code ACTUALLY collects and where it goes (location during trips and SOS, name, email, phone, contacts' emails, device tokens if A3 is done, Brevo for email, AWS hosting in ap-south-1, retention: location deleted 24 h after a trip ends per finalizeTripRetention, notifications 30 days). Do not invent anything; mark anything you are unsure of with TODO for me. Serve it at /privacy on the website.
5. Tokens on Android: store access/refresh tokens with flutter_secure_storage (say why before adding); keep SharedPreferences on web. Migrate existing tokens once on first launch.
6. Forced update: GET /app/config returns { minAndroidVersionCode } from an env var. If the app is older, show a blocking "Update SafeCircle" screen with a Play Store button. SOS stays usable from that screen.
Run server tests, flutter analyze/test, web build.
```

### A9: Play Console release kit and test matrix

```
No feature code. Using the code, PRIVACY.md and docs/06-app-implementation-plan.md, write RELEASE.md with:
- Data safety form: each data type (precise location, name, email, phone, user IDs, device IDs if push), collected or shared, why, optional or required, encrypted in transit, deletable. Drawn from the code, with file references. Mark anything that is a guess as TODO.
- Foreground service declaration: the location type, the user-facing feature ("live trip sharing that the user starts, shown with an ongoing notification"), and the steps for the demo video Play asks for.
- Permissions list with the reason for each, from AndroidManifest.xml.
- Store listing checklist: short and long description drafts (no claims the app does not meet, no emoji), screenshots needed, feature graphic size, content rating notes, target audience (if under-18 users are allowed, list what Play's Families rules would require and flag it for me).
- Closed testing steps: internal track first, then a closed track with an email list of at least 12 testers who stay opted in for 14 days in a row; what to tell testers; don't let testers drop out.
- A test matrix: rows = Nothing, Samsung, OnePlus, Poco; columns = install, sign in, trip with the screen off 30 min, shake SOS screen off, push received with the app swiped away, offline SOS SMS fallback, fake call on the lock screen, delete account. I fill it in.
Keep it practical. No marketing copy beyond the listing drafts.
```
