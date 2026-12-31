# SafeCircle privacy policy

Last updated: 31 December 2026. Contact: slipstream.dev.40839@gmail.com.

SafeCircle lets you share a trip with the people in your circles and send an SOS to them. This policy says what the app collects, why, where it goes and how long it is kept. It describes the website (traveller app and live trip page) and the Android app.

## What we collect

### Your account
- Name, email address and phone number. Your name is shown to people in your circles and in alert emails. Your phone number is shown to people in your circles so they can call you, and is used for SOS text messages.
- Your password and your safe and duress PINs, stored only as one-way hashes.
- Your settings, such as whether shake-to-SOS is on.

### Your location
- During a trip: your precise location, about every 10 seconds while you move (Android), with its accuracy and time. It is sent to the people following the trip.
- When you press SOS, with or without a trip: your location at that moment.
- The start and end of a trip, and the expected arrival time.
- Places: when you look for nearby places or search for a destination, the coordinates or search text are sent to our server and from there to the map services listed below.
- Route patterns: for trips you repeat, we keep a coarse summary of the areas you pass through and at what hours, to notice when a trip goes unusually. The areas are grid cells of about 150 by 150 metres, with a count of trips through each and of the hour trips started. No times, order or exact points are kept.

The Android app asks for location only while you use it, and keeps sharing during a trip through a notification that stays visible until the trip ends. It does not ask for background location.

### Your circles and the people in them
- The circles you create or join, who is in them, and invites you send or receive.
- People without an account who still get email alerts ("email-only" people): their name, email address, phone number and relationship to you. These were added before circles were merged; new ones cannot be added.
- Responses such as "I am on my way", "checking on them" or "reached them", with the time.

### Safety events
- Check-ins you answer, SOS events (when, how it was triggered, location), and the alerts sent about your trips: who they went to (email address or phone number), when, and whether they were delivered.
- When someone opens a live trip link: the time and their browser's user agent.

### On your phone
- The app keeps your sign-in tokens, unsent locations and SOS messages (so they go out once you have signal), and the phone numbers an SOS reaches (for the offline text message fallback). All of it is removed from the phone when you sign out. If an SOS has not been sent yet, the app warns you first that signing out cancels it.

## Who we share it with

- People in your circles: trips you share with their circle, your live location during those trips, and every SOS. An SOS goes to everyone in all your circles.
- Email-only people: alerts about your own trips only.
- Service providers that run SafeCircle:
  - Amazon Web Services (AWS), Mumbai region (ap-south-1): hosts the server and database. If AWS email and text messages are turned on, alerts are sent through Amazon SES and SNS.
  - Brevo (SMTP): sends alert and verification emails. TODO: confirm which provider is live in production (Brevo SMTP or Amazon SES).
  - Google Firebase Cloud Messaging (Android app only): delivers notifications to your phone. Google receives a device token that identifies the app on your phone, and the text of each notification. We delete the token when you sign out or delete your account.
  - Google Gemini: only if turned on, the one-line alert summary (your name, the kind of alert and the destination name) is sent to Google to be reworded. TODO: confirm whether this is enabled in production.
  - Map services, which receive coordinates or search text from our server: OpenStreetMap Nominatim, Photon (komoot), the FOSSGIS routing service (routing.openstreetmap.de), and public Overpass API servers (overpass-api.de, overpass.private.coffee, overpass.kumi.systems, maps.mail.ru).
  - Your device loads map images directly from OpenStreetMap's tile servers and fonts from Google Fonts, which see your IP address.

We do not sell your data and do not use it for advertising.

## How long we keep it

- Locations from a trip: deleted 24 hours after the trip ends.
- In-app notifications: deleted after 30 days.
- Live trip links: stop working when the trip ends (at most 12 hours after the last activity while it runs).
- Nearby places lookups: cached for 7 days, by area, not by person.
- Sign-in sessions: 30 days unless you sign out.
- Trips, check-ins, SOS events and alert records: deleted 90 days after the trip ends, or sooner if you delete the trip or your account.
- Server logs: kept without passwords, PINs, tokens or live trip links, and only for a few days. Each service keeps at most 30 MB of logs; older lines are overwritten.

## Your choices

- Delete a past trip from your trip history.
- Leave a circle at any time; the owner can remove members.
- Delete your account in the app (Settings, Delete account) or on the website at https://safecircle-app.duckdns.org/delete-account. This deletes your account and everything tied to it: trips, locations, check-ins, SOS events, alerts, live trip links, your responses, notifications to and from you, route patterns, invites, and your place in every circle. A circle you own passes to its longest-standing member, and the people you added to it by email only are removed from it; a circle with nobody left is deleted. A trip still running is ended first, so your circle sees it end.

## Security

All traffic uses HTTPS. Passwords and PINs are hashed. Live trip links are long random tokens, stored hashed.

## Children

SafeCircle can be used by people aged 13 and over, including people under 18. We collect the same information from every user, as described above. We do not sell personal information or show ads. If you are under 18, we encourage you to use SafeCircle with a parent or guardian's knowledge.

## Changes

We will update this page when what we collect changes, and change the date at the top.
