# Özel günler (special days)

Yearly birthdays, anniversaries and other days with a countdown.

- `GET/POST /api/v1/families/{f}/special-days`, `PUT/DELETE .../{id}`. Parents add and edit; caregivers and relatives can list, but never see days marked `parentsOnly` (a surprise) or days of children outside their scope.
- A day is either about a child (`childId`, the child's first name is shown; a birthday without a year takes `Child.BirthYear`) or about anyone else (`title`).
- `year` is optional and gives `turning` (age or anniversary number). 29 February falls on 28 February in other years.
- Reminders (`NotificationKind.SpecialDay`) go to parents from 09:00 family time: a week before, the day before and on the day, each switchable. Job `special-days` runs every 15 minutes; the dedup key keeps one per day, date and parent.
- The child's phone gets `specialDays` in `/api/v1/child/home` (next 30 days, never parents-only); the app shows "Doğum gününe 3 uyku kaldı!" for the child's own birthday.
- App: Ailem → Özel günler (`/special-days`), a Today card for the nearest day within 7 days, and a shortcut under "Birlikte".
