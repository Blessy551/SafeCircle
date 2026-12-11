# Manual test: live site

Site: https://safecircle-app.duckdns.org. You need two accounts, **A** and **B** (two browsers, or one normal and one private window), and **P**, an email-only parent address whose inbox you can open. Both accounts need a safe PIN and a duress PIN set in Settings. Tick each step; note the step number of anything that fails.

## Session and navigation
1. Sign in as A in two tabs. Leave both idle for 17 minutes, then use each tab. Both still work and neither asks you to sign in.
2. From every page (Start trip, Live trip, Circles, a circle's page, Contacts, Places, Settings, Notifications, Check-in, Fake call), press the app's Back button and the browser Back button. Each one lands on Home.
3. Start a trip, then look at the times in the app (ETA, history, notifications) and in the alert emails. All of them are in IST and match your clock.
4. Open Places. No place shows opening hours.

## Circles
5. As A, create the circle "Test family". Its card shows A as Owner and a 6-character code.
6. As B, choose Join with code and type a wrong code. A message explains the problem and the dialog stays open. Type A's code: B is now in "Test family".
7. As A, open the circle and press Rotate code. The old code no longer works for a third join attempt; the new one does.
8. As A, create "Second circle", search for B by name (type at least 3 letters) and press Invite. B sees the invite on Circles, presses Accept, and is now in both circles.
9. As A, add P to "Test family" as email-only. Remove B from "Second circle" with your **safe PIN**: B disappears for A and, after a reload, for B.
10. Invite B to "Second circle" again and accept. As A, remove B with the **duress PIN**. A sees B disappear, but on B's side B is still a member. This is expected: duress only pretends.
11. As A, open the Contacts tab. B is listed with the circles you share, and Call opens the dialler.

## Trips and SOS
12. As A, start a trip shared with **"Second circle" only** (deselect "Test family"). The form says how many people will follow. The live trip shows "Shared with: Second circle".
13. B (still in "Second circle" after step 10) sees the trip on Home. P is only in "Test family", so P gets no email and has no link to this trip.
14. As A, press SOS. Live trip changes to "Shared with: All your circles". B gets the alert, and P gets an email.
15. In P's SOS email, check each button: View live trip opens the circle view; Maps opens the location; Call A dials; 112 dials 112.
16. In the circle view (from P's link), press "I am checking on them", then "I reached them". Each response appears with the right wording, and A sees it in the app.
17. End the trip with the safe PIN. Start a new trip and send a **silent SOS** (hold the SOS button, or use the quiet option). P's email has no Call button.
18. Start a trip that includes "Test family". As A, remove P from the circle (safe PIN). P's open circle view link stops working within a minute and shows that access ended.
19. Start a trip in tab 1 and keep it open. In tab 2, end the trip with the safe PIN. Back in tab 1, which still shows the old trip, press SOS. A new emergency trip opens, and B is alerted (P was removed in step 18).

## Afterwards
20. Delete "Test family" and "Second circle" with the safe PIN. As B, check that both circles are gone.
