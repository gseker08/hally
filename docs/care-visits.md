# Visit rota ("Ziyaret sırası")

For a relative (Yakınım) only. Siblings share the week: who calls on which day and who drops by.

- **Plan**: rows of `{ day (Monday..Sunday), userId (a family member), kind (Call|Visit), note? (≤ 80) }`, at most 21. Parents
  replace the whole plan. A row counts as done this week when that person logged the same kind on or after that weekday.
- **Log**: "Aradım" / "Ziyaret ettim" from anyone who sees the person (caregivers too). Your own log can be removed; parents can
  remove any.
- **Turn reminder**: at 10:00 family time on the row's day the person gets `VisitTurn` ("Bugün arama sırası sende: Ayten"),
  unless they already logged it that day. Once a day per row.
- **Overdue**: when the plan has visits and nobody visited for 7 days, the parents and in-scope caregivers get `VisitOverdue` once
  per lapse (the next visit resets it).

## API

Base: `/api/v1/families/{familyId}/children/{personId}/visits` (404 for a child).

| Method | Path | Notes |
| --- | --- | --- |
| GET | `` | `{ personId, plan (Monday first, with doneAt), lastVisitAt, lastCallAt, recent (30 days) }` |
| PUT | `/plan` | `{ items: [...] }` (parents); someone not in the family → 422 `visit.not_member` |
| POST | `/done` | `{ kind, note? }` |
| DELETE | `/log/{id}` | |

App: `/visits?person=`, from the relative's profile ("Daha fazla" → Ziyaret sırası) and from the notifications.
