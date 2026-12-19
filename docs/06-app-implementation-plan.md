# SafeCircle Android app: implementation plan (final)

## Known
- Same Flutter codebase as the website (`mobile/`). Web-only code is already behind `kIsWeb` and `web_bridge`.
- Package name: `dev.slipstream.safecircle`. You have a Play developer account (personal).
- Tester phones: Nothing, Samsung, OnePlus, Poco.
- The main selling points are **trip sharing** and **SOS**.
- Moved from the website to the app: a real phone-call fake call, offline maps, data and battery savings.
- Order: fix the website first (prompts 1–9), then the app. Your teammates redesign the website UI in parallel.
- `mobile/android/` is incomplete: only the manifest and a generated registrant, no Gradle and no `MainActivity`.
- The manifest already asks for fine, coarse and background location, foreground service (location), notifications and vibrate. `flutter_foreground_task` is wired up but never started on web.
- Play rules, checked today:
  - A personal account created after 13 Nov 2023 must run a **closed test with at least 12 testers opted in for 14 days in a row** before it can apply for production access. Internal testing does not count.
  - From 31 Aug 2026, **new apps must target Android 16 (API 36)**.

## Assumptions
- Android only for now. No iOS.
- Same backend and domain (`https://safecircle-app.duckdns.org/api`).
- One build flavour (prod). Local testing uses `--dart-define=SAFECIRCLE_API_URL=http://10.0.2.2:4000`.
- The circles redesign (prompts 6–8) is merged before the app phases start, so the app ships the new model from day one.

## Open questions (they change what gets built)
1. **Who are your 12 closed testers?** Four phones are not enough. You need 12 Google accounts that stay opted in for 14 days. Start recruiting now (ACM core team). This is the critical path, not the code.
2. **Push notifications through Firebase (FCM)?** I recommend yes (phase A3), but it needs a Firebase project and `google-services.json`. Without it the app polls like the website, which costs battery and arrives late.
3. **Offline maps tile source.** The OpenStreetMap tile servers forbid bulk downloading. Offline areas need a provider that allows it (MapTiler, Stadia or similar, which usually needs an API key and has free-tier limits) or self-hosted tiles. Decide before phase A5.
4. **Real fake call.** On Android 14+, Play revokes `USE_FULL_SCREEN_INTENT` for apps without calling or alarm features [Certain, checked]. A7 uses a heads-up notification instead. Is that good enough for you?
5. **Can under-18 users sign up?** Decided: Yes, 13 and over. No age gate in the app. Parental consent is a separate, open decision.

## Recommendations (decisions I'd make)
- **Do not request `ACCESS_BACKGROUND_LOCATION`.** Track only through a foreground service (type `location`) started while the app is on screen, at trip start. That covers the whole trip and avoids Play's background-location declaration and review [Likely: Play's rules treat while-in-use plus foreground service differently; confirm in the Console's permissions declaration]. You still have to fill in the **foreground service type declaration** in the Play Console for `location` (Android 14+).
- **Fall back to an SMS intent for SOS when offline.** Do not request `SEND_SMS`, because Play restricts it to default SMS apps. When the SOS cannot reach the server, open the SMS app with a prefilled message to the circle's phone numbers. The user taps send. The outbox keeps retrying the server SOS.
- **Ask for the battery-optimisation exemption at the first trip**, with an explanation screen. OnePlus, Poco and Samsung kill background work aggressively. Link to each maker's "don't kill my app" steps.
- **Keep the website as the place watchers go.** Share links and email buttons keep opening `/circle/t/<token>`, so watchers do not need the app.

---

## Phases

| Phase | What | Done when |
|---|---|---|
| **A0** | Website fixes and the circles redesign merged (prompts 1–10) | Live site passes MANUAL_TEST.md |
| **A1** | Regenerate the Android platform, API 36, signing, versioning, APK + AAB | Release build installs and signs in on the Nothing phone |
| **A2** | One foreground service for trips, permission flow with disclosures, battery exemption, no background-location permission | 30-min screen-off trip sends points on all 4 phones |
| **A3** | Push notifications through Firebase (optional) | Phone B gets the SOS push within 5 s with the app swiped away |
| **A4** | SOS hardening: shake with the screen off, offline SMS-intent fallback, haptics | SOS in airplane mode opens a prefilled SMS and reaches the server once back online |
| **A5** | Battery and data: measure, adaptive GPS, batching, gzip, poll backoff | Before/after numbers show a real drop |
| **A6** | Offline maps (after open question 3) | Map works in airplane mode in the downloaded area |
| **A7** | Fake call v2 without full-screen intent or exact alarms | Rings on the lock screen during a trip on the 4 phones |
| **A8** | Play compliance: account deletion (in-app + web), privacy policy, secure token storage, forced update | Deletion empties every collection for that user |
| **A9** | Play Console kit: data safety, foreground service declaration, listing, closed test of 12 testers for 14 days, test matrix | Production access approved |

Start A9's closed test as soon as A2 is stable. The 14-day clock is the longest wait, and you can push fixes during the test as long as your testers stay opted in.

## Risks
- OEM battery killers on OnePlus, Poco and Samsung stopping tracking mid-trip. Mitigate with the foreground service, the battery exemption and on-device testing (A2).
- The 12-tester requirement delaying launch. Mitigate by recruiting now.
- Building push (A3) before the circles model settles. That is why A0 comes first.
