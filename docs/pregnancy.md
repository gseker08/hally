# Bebek Bekliyorum (pregnancy)

Design boards: `/mnt/project-files/hally/design/bebek-bekliyorum/` (approved 2026-12-14).

A pregnancy is **not** a separate package. In the app it is a profile ("Bebeğimiz") in the same
"Kimin gününe bakıyorsun?" switcher as the children and each "Yakınım". A family can have all three at once.

## Rules

- A pregnancy is always the **own record of the family member who is pregnant** (`CarrierUserId`). Nobody
  records a pregnancy for someone else, and nobody outside the family (user's rule, 2026-12-14).
- Only a parent of the family can add one, for themselves, one active at a time.
- It is health data (KVKK special category): `consent = true` is required, and a `ConsentRecord`
  (`Kind = Pregnancy`) is written on create, and a withdrawal on delete.
- Default visibility: only the pregnant person. "Kimler görsün?" (`PUT …/sharing`) gives each other adult
  `Full` (parents only: week, due date, check-ups, results) or `Countdown` (days left, due month, help list).
  `ShowToChildren` lets paired child phones show "Kardeşin geliyor · N gün" (`ChildHomeDto.Sibling`).
  Kolay mod phones never see it.
- To anyone it is not shared with, it does not exist: list is empty, `GET/PUT` answer 404. Nothing goes to
  the family audit log, and the data export gives the `pregnancies` rows only to the pregnant person.
- Only the pregnant person can edit, share or delete. "Bebek doğdu" can also be done by a `Full` viewer.
- Leaving the family deletes the leaver's own pregnancy and removes them from others' sharing lists.
- "Verilerimi indir": the pregnancy and everything hanging off it (kicks, memories, check-ups and their questions,
  prep and help items, "Nasılsın?") go only to the pregnant person (`FullExport.PersonalInFamily`), never to the
  other parent even when shared with them.
- Privacy texts: site `gizlilik.html` / `kvkk.html` / `privacy.html` and the in-app points `privacyPointPregnancy`,
  `privacyPointBaby`.

## Plus

Everything built so far is free. Plus: the weekly family report (already Plus) shows each baby under a year
("{name} bu hafta": feeds and diapers per day, night wakes; `WeeklyReportDto.Babies`). Still to build for Plus:
reading a vaccine card or test result from a photo, check-ups in calendar sync.

## "Bebek doğdu"

`POST …/pregnancies/{id}/born` adds the baby as a normal child (`Family.AddChild`). An optional weight/length
goes to the health card as the first growth measurement (needs `healthConsent = true`). With
`keepRecords = true` the pregnancy stays as an archive (`BornAt`, `BornChildId`; `GET …?archived=true`),
otherwise it is deleted.

## API

| Method | Path | Who |
|---|---|---|
| GET | `/api/v1/families/{f}/pregnancies[?archived=true]` | anyone it is shared with |
| GET | `/api/v1/families/{f}/pregnancies/{id}` | anyone it is shared with |
| POST | `/api/v1/families/{f}/pregnancies` | a parent, for themselves |
| PUT | `/api/v1/families/{f}/pregnancies/{id}` | the pregnant person |
| PUT | `/api/v1/families/{f}/pregnancies/{id}/sharing` | the pregnant person |
| POST | `/api/v1/families/{f}/pregnancies/{id}/born` | the pregnant person or a `Full` viewer |
| DELETE | `/api/v1/families/{f}/pregnancies/{id}` | the pregnant person |

Week = completed weeks from `280 − daysLeft` (so 112 days left = 24+0). Hally gives no medical advice.

## Plan

1. Server (this) · 2. App: wizard, add, sharing, profile switcher, Bebeğimiz Today, week by week ·
3. Check-ups, prep templates, help list, "Nasılsın?" · 4. Role views, load balance ·
5. Birth: baby log (diaper), night rota, vaccine reminders · 6. Privacy/KVKK texts, all languages, Plus limits.

## İsim bulalım

- The name list ships with the app (`mobile/assets/pregnancy/names.json`, `reviewed: false` until a name expert reads it).
- The server keeps each person's likes/passes (`pregnancy_name_votes`, private to that person), the family's own additions and
  the decision (`Pregnancy.ChosenNames`). Matches need two of the voters (the pregnant person and Full viewers).
- "Benzer isimler" (Plus, `PaywallTriggers.NameIdeas`, AI consent): `POST .../names/ideas` sends only the caller's liked and
  seen names, the sex filter and the language to the chat model; 10 requests per person per day; ideas are not stored.

## Fotoğraftan oku (Plus)

- Vaccine cards (health card → Aşılar) and check-up results (carrier only) are read **on the device**: Android uses
  ML Kit text recognition through Play services (`TextReader.kt`), iPhone uses Apple Vision (`TextReader` in
  `AppDelegate.swift`), both behind the `hally/text_reader` method channel. The user chose this on 2026-12-17: the photo
  never leaves the phone, no AI service, no upload, not kept.
- `lib/features/health/photo_reading.dart`: rows from text boxes, `parseVaccineRows` (known Turkish vaccine names,
  dd.mm.yyyy / d/m/yy, one entry per dose column, birth date and signature lines skipped), review sheet with ticks;
  future dates are added as upcoming. Results are copied as read into the result field, never interpreted.
- Plus flag `PlanLimits.HealthPhotos`, trigger `health_photos` (checked in the app; nothing reaches the server).

## Kontroller telefon takviminde (Plus)

- "Telefon takvimime ekle" on the Kontroller screen (carrier and Full viewers only) sets `CalendarSyncSettings.exportCheckups`
  on that phone (device storage, off by default). Calendar sync then writes the check-ups into the phone's "Hally"
  calendar (title, one hour, place); family events are not switched on with it. Countdown viewers never get them.
- Check-ups never go into the family ICS link or the server's family calendar. Gated by `calendarSync` (Plus).
- Hally's own Takvim also lists the check-ups (`calendarCheckupsProvider`, `CalendarCheckupCard`): only for the carrier
  and Full viewers, never caregivers or countdown viewers; on the "Bebeğimiz" profile only that pregnancy's, hidden on a
  child's or relative's view. Tapping opens the check-up sheet. App-side only; family events are unchanged.

