# SafeCircle: UI Spec

Two clients: Flutter app (the user) and a small React web view (circle members via link). No admin UI.

## Rules
1. No emoji anywhere: screens, buttons, notifications, errors, email, SMS. Icons come from one rounded line-icon set (Lucide for React, `lucide_icons` for Flutter).
2. Theme: deep navy leads, warm tan for calls to action and highlights, sand and slate tints for tiles, on a warm cream page. Home is map-first, with a small illustrated route card instead of background decoration. Dark red is SOS only.
3. Not a default Material or Bootstrap look. Rounded shapes, own type, soft shadows.
4. Friendly, calm copy. Sentence case. Capitals only for SOS.
5. Every option is visible. No hamburger menus, no icon-only buttons, no action that depends only on a gesture or shake.
6. Status is always written in words, never color or icon alone.

## Tokens
| Token | Hex | Use |
|---|---|---|
| background | #F6F1EA | Page background (warm cream) |
| surface | #FFFFFF | Cards, inputs, secondary buttons |
| navy | #25344F | Primary buttons, bottom nav, hero cards, text and icons on tints |
| accent | #D5B893 | Tan: "Start a trip" and other warm calls to action, highlights, progress |
| accentSoft | #F3E8D8 | Notices, banners, a feature tile |
| accentDeep | #8C683D | Field error outlines (tan itself is too faint as a line) |
| sky | #617891 | Slate: route and map accents, secondary hero cards; skySoft #EAEFF4 for tiles |
| coffee | #6F4D38 | People, avatars, switches |
| mint (sand tint) | #EBE4D8 | Feature tiles, nav indicator |
| mintDeep (tan) | #D5B893 | Selected |
| mist | #D6CEC2 | Disabled buttons; mistSoft #EDE7DD for tiles |
| ink | #1F2A3D | Primary text and icons |
| inkMuted | #5A6778 | Secondary text |
| line | #E2DAD0 | Borders, dividers, decoration only, never text |
| sosRed | #632024 | SOS fill with white text, nothing else |
| sosCoral | #8C353A | SOS rings and pulse, nothing else |

Primary buttons are navy with white text; warm calls to action are accent with ink text, never tan text on a light page. Inputs and secondary buttons get a 1.5 px line outline. Offer a high-contrast mode in Settings (black text, 2 px black outlines, no shadows). Verify contrast with a checker.

## Type, shape, motion
- Nunito for headings, Atkinson Hyperlegible for body. Body 16 sp minimum, buttons and labels 18 sp, check-in and SOS text 22 sp or more, line height 1.5.
- 24 dp card radius, fully rounded buttons, no card outlines, soft navy-tinted shadow. Navy hero card at the top of a screen, tinted tiles with a white icon circle below it.
- Circle motif: circle members as ringed initials avatars, a ringed position marker, SOS with a double ring.
- Slow pulse on the live-trip ring. Off when reduce motion is on. Nothing flashes more than 3 times a second.

## Flutter screens

| Screen | Always visible |
|---|---|
| Home | SOS button, Start trip, Fake call, Find safe places, My circle, bottom nav |
| My circle | Every contact with labeled Edit and Remove, role shown as text, Add contact |
| Start trip | Destination, expected arrival, circle list (all selectable), optional buddy list, Start trip, SOS |
| Live trip | OSM map, written status ("12 minutes left, last update 5 seconds ago"), Mark arrived safe, Share links, Fake call, SOS, any responder replies as text ("Riya is on the way") |
| Check-in | "Did you reach safely?" with Yes, I am safe / Not yet, still on my way / I need help. Time left as text and bar |
| SOS countdown | 5 s countdown, large Cancel, haptics and sound. After: written list of who was alerted by email and SMS |
| Safe places | Police / Hospitals / Open shops filters, List and Map switch, distance and Navigate on each result |
| Fake call | Caller name, delay buttons (Now, 10 seconds, 30 seconds, 1 minute), Start, Quiet SOS |
| Settings | Shake on/off and sensitivity, duress PIN, learned routes (view, delete), high contrast |

Bottom nav always shows icon plus text: Home, Circle, Places, Settings.

SOS button: circle, at least 72 dp, sosRed fill, white 24 sp bold "SOS", double ring, fixed bottom center on Home and Live trip, never covered.

Status labels (text plus color plus icon): On trip, Check-in due, Check-in missed, SOS active, Arrived safe, Cancelled.

## React circle view (one page, mobile first)
Map, written trip status and last update, alert banner when state is `alert` or `sos`, last opened time. Responders also see a labeled button "I am on my way". PIN entry screen if the link has a PIN. Friendly screens for expired and revoked links ("This trip has ended. Thank you for following along.").

## Copy
- Home: `Ready when you are. Choose who follows your trip.`
- SOS sent: `Your circle has been told. Stay where you are if it is safe.`
- Check-in: `Did you reach safely?`
- Offline SOS: `No internet. Your alert will send as soon as you are back online. A message to your circle is ready to send.`
- Errors say what went wrong and how to fix it. No blame, no jokes on safety screens.

## Accessibility (WCAG 2.2 AA)
Text 4.5:1, large text and control edges 3:1, SOS and check-in aim for 7:1. Touch targets 48 dp with 8 dp spacing, SOS 72 dp. Works at 200% font size. Every control has a TalkBack and VoiceOver label. Check-in and SOS state changes are live regions. Visible labels on forms, never placeholder-only. React: full keyboard use, 3 px focus outline, real table headers. Every map has a text equivalent. Strings live in external files so Hindi and Telugu can be added.

## Flutter notes
Riverpod, go_router, `flutter_map` with OSM tiles (tile URL in config, OSM tiles are for dev and light demo use only), `geolocator`, `flutter_foreground_task` (Android foreground service), `sensors_plus` (shake: about 2.7 g, 3 shakes within 1.5 s, adjustable), `socket_io_client`, `hive` (offline outbox), `connectivity_plus`, `url_launcher` (pre-filled `sms:` composer, user taps send), `vibration`, `flutter_local_notifications`, `audioplayers` (fake call ring).
Android permissions: fine and background location, foreground service location, notifications. Guide the user to disable battery optimization for the app.
Offline outbox: entries `{id, type, payload, createdAt, attempts}`. SOS has top priority. Flush on connectivity change and every 5 s while an SOS is pending. Send in order, the server dedupes by id.
Layout: `lib/{core/theme, features/{auth,circle,trip,sos,checkin,places,fakecall,settings}, services/{api,location,shake,outbox,foreground}}`.
