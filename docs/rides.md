# Kim götürecek? (rides)

Who takes a child to an event (DropOff, "götüren") and who brings them back (PickUp, "getiren").

- Any timed event tagged with at least one child needs rides, unless a parent turns it off (`PUT /families/{f}/events/{id}/rides-off`, "Ulaşım gerekmiyor"). Exam events never need rides.
- `GET /families/{f}/rides?from=yyyy-MM-dd&to=...` (max 14 days) lists occurrences with both legs; `EventRide` rows are per occurrence day, so a weekly lesson can have a different driver every week.
- `PUT .../events/{id}/rides/{day}/{DropOff|PickUp}` with `{ userId }` (null = me). Caregivers and relatives can only take a leg themselves; parents can give it to anyone in the family. `DELETE` clears it. `POST .../rides/claim` takes every open leg (tomorrow by default): the "Ben alırım" button.
- Job `ride-alerts` (every 15 min): from 18:00 family time, parents get `RideMissing` for tomorrow's events with an open leg, once per event, day and parent. The push is drawn by the app with "Ben alırım" (Android data-only, iOS category `hally.ride`). Taking a leg sends `RideClaimed` ("Güler götürecek") to the parents and to the person it was given to, which also clears the alert on their phones.
- App: ride chips under child events on Today and in the calendar, a sheet to take/give/clear, and on Today an orange "Yarın … ulaşım boş" card plus "Yarın kim nerede?".
