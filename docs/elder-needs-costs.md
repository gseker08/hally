# Yakınım: ihtiyaçlar ve bakım masrafları

## İhtiyaçlar ("Babam bir şey istedi, kim alacak?")

- A relative's needs live on the family's shopping list (`shopping_items.for_person_id`). Household lines keep `for_person_id = null`.
- Kolay mod: `GET/POST /api/v1/elder/needs` (child-device token). One push per adult (`ElderNeedAdded`, data `shoppingItemId`, app draws "Ben alırım").
- Family: `POST .../shopping/items` with `forPersonId`, `neededToday`, `health`; `POST/DELETE .../shopping/items/{id}/take` ("Ben alırım" / "Vazgeç", 409 `shopping.already_taken`).
- Taking it tells the other adults (`ElderNeedTaken`) and the relative's phone (`NeedTaken`: "Mert getiriyor").
- Job `elder-needs` (every 15 min): one orange `ElderNeedOpen` per item: "bugün lazım" after 3 hours, others from 18:00 the next day.
- Who sees: parents; a caregiver or "Aile üyesi" only for people in their scope (or what they are bringing); health items only with the health permission. Children never.

## Bakım masrafları

- `Expense.ChildId` of a relative = a care cost. Categories add `Medicine`, `CareSupplies`, `CareStaff`.
- `care_cost_settings` per relative: sharers, optional percentages, viewers. Without a row every adult shares equally (old behaviour).
- A care cost is visible to its sharers, payer and viewers only (`CostAccess`). Settlements can carry `person_id`.
- `GET .../expenses?person=all|home|{id}`, `GET .../expenses/summary?person=&month=`, `GET/PUT .../care-costs/{personId}`, `PATCH .../expenses/{id}/repeat`.
- "Her ay tekrarla": `repeat_monthly` on the first expense; job `recurring-expenses` adds one copy per month on the same day.
- Deleting a relative deletes their care costs.
- Three or more adults (siblings + spouse) need Plus: the free plan allows two adults.
