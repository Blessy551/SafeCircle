# SafeCircle Android release kit

Package `dev.slipstream.safecircle`, target API 36. Build steps and signing: `mobile/README.md`. What the app collects: `PRIVACY.md`. Anything marked TODO is a guess or needs your decision.

## 1. Data safety form

Play counts data as "shared" only when it goes to a third party. Sending a trip to the people the user picked is a user-initiated transfer, and AWS, Brevo and the map services act as service providers, so none of those count as sharing. TODO: confirm the map services (Nominatim, Photon, Overpass, FOSSGIS routing) qualify as service providers for you; if not, mark precise location as shared.

| Data type | Collected | Shared | Why | Required? | Code |
|---|---|---|---|---|---|
| Precise location | Yes | No | App functionality: live trip sharing and SOS | Required to start a trip; optional otherwise (SOS works without it) | `mobile/lib/services/location/location_service.dart`, `server/src/modules/locations/locations.model.ts`, `server/src/modules/sos/sosEvents.model.ts` |
| Approximate location | Yes (part of the above) | No | Nearby places, route patterns | Optional | `server/src/modules/places/`, `server/src/modules/routes/routes.model.ts` |
| Name | Yes | No | Account; shown to your circles and in alerts | Required | `server/src/modules/auth/auth.model.ts` |
| Email address | Yes | No | Account sign-in and verification; alerts to circle members | Required | same |
| Phone number | Yes | No | Shown to your circles; SOS text fallback | Required | same, `server/src/modules/sos/sos.routes.ts` (`/me/sos-recipients`) |
| User IDs | Yes | No | Account and circle membership | Required | `server/src/modules/circles/circles.model.ts` |
| Other info: names, emails and phones of email-only people | Yes (legacy only, no new ones) | No | Send them alerts about your trips | Optional | `server/src/modules/circles/circles.model.ts` (`emailOnly`). TODO: pick the Play category ("Other info" is my guess) |
| App activity: check-ins, SOS events, responses | Yes | No | App functionality | Required for those features | `server/src/modules/checkins/`, `server/src/modules/share/responderAck.model.ts` |
| Device or other IDs | Yes: the Firebase Cloud Messaging token (Android) | No (Google delivers the notifications for us, as a service provider) | App functionality: notifications about SOS, trips and circles | Required while signed in | `mobile/lib/services/push/push_service.dart`, `server/src/modules/devices/devices.model.ts` |

All of it: encrypted in transit (HTTPS through Caddy, `infra/Caddyfile`). Users can ask for deletion: yes, in the app (Settings, Delete account) and on the web at `https://safecircle-app.duckdns.org/delete-account` (`server/src/modules/auth/accountDeletion.service.ts`). Data is not used for ads or analytics.

TODO before submitting: if `LLM_ENABLED=true` in production, the alert summary (name, alert kind, destination name) goes to Google Gemini. Either turn it off or declare it.

## 2. Foreground service declaration (Android 14+)

- Type: `location` (`mobile/android/app/src/main/AndroidManifest.xml`, service `com.pravera.flutter_foreground_task.service.ForegroundService`).
- User-facing feature: live trip sharing that the user starts, shown with an ongoing notification ("SafeCircle trip active, sharing your location on the way to DESTINATION") until the trip ends.
- Why it cannot wait or be deferred: the people following the trip need the location while it happens, including with the screen off; a delayed position is useless in an emergency.
- Started only from the visible app, at trip start (or when an open trip is restored on app start), and stopped when the trip ends.

Demo video (Play asks for a link, for example an unlisted YouTube video). Record on one phone, about 60 to 90 seconds:
1. Open SafeCircle, go to Start a trip, pick a circle and a destination, tap Start trip.
2. Show the location explanation screen, tap Continue, choose "While using the app".
3. Show the trip running, then pull down the notification shade: "SafeCircle trip active".
4. Lock the screen, wait a few seconds, then show a second phone or the website following the trip and the position moving.
5. Unlock, end the trip with the PIN, and show that the notification is gone.

## 3. Permissions (from AndroidManifest.xml)

| Permission | Why |
|---|---|
| INTERNET | Talk to the SafeCircle server |
| ACCESS_FINE_LOCATION | Precise position during a trip and for SOS |
| ACCESS_COARSE_LOCATION | Requested together with fine location, as Android requires |
| FOREGROUND_SERVICE | Keep the trip running with the screen off |
| FOREGROUND_SERVICE_LOCATION | The foreground service type for the above (Android 14+) |
| POST_NOTIFICATIONS | The trip notification, check-ins, and notifications about SOS, trips and circles (Android 13+) |
| VIBRATE | SOS countdown, check-ins and alerts |
| WAKE_LOCK | Keep the CPU awake during a trip so locations and shake detection keep running |
| ACCESS_NETWORK_STATE | Notice when the phone is back online, to send queued locations and SOS (connectivity_plus) |
| com.google.android.c2dm.permission.RECEIVE | Receive push notifications (added by Firebase Cloud Messaging) |

Not requested on purpose: ACCESS_BACKGROUND_LOCATION, SEND_SMS, USE_FULL_SCREEN_INTENT, SCHEDULE_EXACT_ALARM, REQUEST_IGNORE_BATTERY_OPTIMIZATIONS (the app opens the battery settings screen instead).

The `<queries>` block (dialer, SMS app, browser) is package visibility, not a permission.

## 4. Store listing checklist

Short description (80 characters max):
> Share your trip with the people you trust, and reach them fast with SOS.

Full description draft:
> SafeCircle keeps the people you trust with you on the way home.
>
> Start a trip, pick which of your circles can follow it, and they see where you are until you arrive. If you do not check in on time, SafeCircle asks if you are safe, and tells your circle if you do not answer.
>
> Press SOS, or shake your phone during a trip, and everyone in all your circles gets an alert with your location and a live map. With no signal, SafeCircle opens a ready-made text message to them, and sends the SOS as soon as you are back online.
>
> A duress PIN looks like it cancels an SOS or ends a trip, while quietly alerting your circle.
>
> Circles are people you choose: family, friends, flatmates. Join with a code or an invite. No institution, warden or college can see your trips.
>
> Also: a fake incoming call to get out of an uncomfortable situation, and nearby places such as hospitals and police stations.
>
> Your location is shared only during a trip or an SOS. You can delete your account and all its data at any time.

Before publishing, check each claim against the build you upload. If A3 (push) is not done, do not promise instant notifications.

Assets:
- App icon 512 x 512 PNG. TODO: the launcher icon is a placeholder (navy square, white "S"). Put the real 1024 x 1024 PNG at `mobile/assets/icon/icon.png`, run `dart run flutter_launcher_icons` in mobile/, and export the Play icon from the same file.
- Feature graphic 1024 x 500 PNG or JPG.
- Phone screenshots: at least 2, up to 8, 9:16 or 16:9. Suggested: Home, Start trip with circles, Live trip, SOS countdown, Circles, Fake call.
- Privacy policy URL: `https://safecircle-app.duckdns.org/privacy`.
- Account deletion URL: `https://safecircle-app.duckdns.org/delete-account`.

Content rating: answer the IARC questionnaire honestly. The app shares the user's location with other users, and users can see each other's names (circle members). No violence, gambling or user chat. Expect a low rating, but "shares location" will be listed.

Target audience: 13 and over, including users under 18. In Play Console pick the 13–15, 16–17 and 18+ age groups. Do NOT pick any group under 13 (that brings in Google Play's Families policy). Under-18 users are covered by India's DPDP Act parental-consent rules; review those before a public release.

## 5. Closed testing

A personal developer account made after 13 Nov 2023 needs a closed test with at least 12 testers who stay opted in for 14 days in a row before it can apply for production.

1. Internal testing first: upload the AAB, add your own team (up to 100 emails), install from the opt-in link, fix crashes. This track does not count toward the 14 days.
2. Create a closed testing track. Add a Google Group or an email list with at least 12 testers. Recruit 15 to 20, so a few dropping out does not reset you below 12.
3. Send each tester the opt-in link and these instructions:
   - Open the link on your Android phone, tap "Become a tester", then install from Play.
   - Keep the app installed and stay opted in for 14 days. Do not leave the test.
   - Use it at least a few times: make a circle with another tester, start a short trip, open the app every couple of days.
   - Report problems to TODO (an email or group).
4. Check the Console's testers count every few days. If it drops below 12, the 14 days start again.
5. You can upload fixes during the test (raise the versionCode each time); testers stay opted in.
6. After 14 days, apply for production access in the Console and answer its questions about the test.

## 6. Test matrix

Fill in pass, fail or note for each phone. Use one build (write the versionCode at the top).

Build versionCode: ____

| Check | Nothing | Samsung | OnePlus | Poco |
|---|---|---|---|---|
| Install from Play (internal or closed track) | | | | |
| Sign in | | | | |
| Trip with the screen off for 30 min (no gap over 60 s in the followers' map) | | | | |
| Same, with the app swiped away from Recents | | | | |
| Shake SOS with the screen off during a trip | | | | |
| SOS push received with the app swiped away, with sound, and a tap opens the person | | | | |
| SOS push received after the phone was idle for an hour with the screen off | | | | |
| Traveller's own push on the lock screen says only "Open SafeCircle to check your trip." | | | | |
| After the duress PIN: no push on the traveller's phone, the silent text on the followers' phones | | | | |
| No push after signing out | | | | |
| Offline SOS opens a filled-in SMS (airplane mode, then the SOS arrives once back online) | | | | |
| Fake call rings on the lock screen during a trip | | | | |
| Delete account (in the app) | | | | |
| Battery setting checked (see the trip permission screen for each maker) | | | | |
