# Child mode (server)

A child's own phone runs Hally in child mode. There is no child account: a parent pairs the phone with a one-time code.

## Pairing

1. A parent: `POST /api/v1/families/{f}/children/{c}/pairing-code` → six digits, valid 10 minutes, once. A new code replaces the child's unused one.
2. The child's phone: `POST /api/v1/child/pair { code, deviceName }` (anonymous, rate limited per address: `ChildMode:PairAttemptsPer10Minutes`, default 10) → a device token, shown once; only its SHA-256 is stored (`child_devices`).
3. The phone sends the token in the `X-Hally-Child` header. A relative's Kolay mod phone pairs the same way (the code is for an Elder profile) but only reaches `/api/v1/elder/*`, its chats (`/api/v1/child/chats`, the Kolay mod "Mesajlar" inbox: children's quiet hours don't apply and its voice messages are never transcribed), calls, the push token and exit: everything for children (home, chores, screen time, asks, school, apps, sites…) needs `ChildDeviceAuth.ChildOnlyPolicy` and answers 403. This is its own authentication scheme (`ChildDeviceAuth`). The default JWT scheme never reads it, so a child phone cannot reach any parent endpoint, and a parent token cannot reach `/api/v1/child`. Each request checks the database, so unpairing (`DELETE .../children/{c}/devices/{id}`) works at once.

## Leaving child mode on the phone ("Ebeveyn çıkışı")

There is no exit button a child could find. Holding the greeting ("Merhaba Ela!", on the lock and night pages the cherry or "İyi geceler") for three seconds opens a PIN pad.

- A parent sets a four-digit family PIN on their own phone: `PUT /api/v1/families/{f}/child-mode/exit-pin { pin }` (null removes it). `GET .../child-mode` returns `hasExitPin`. Only a salted PBKDF2 hash is stored (`families.child_exit_pin_hash`).
- On an iPad the *first* PIN can also be made on the child's device, only within 10 minutes of a parent approving Screen Time access with their Apple ID: `GET /api/v1/child/pin` → `{ isSet }`, `POST /api/v1/child/pin { pin }` → 204, 422 `child.exit_pin_exists` (never replaced from a child's device) or `child.pin_not_here` (not an iPad/iPhone).
- The child's phone sends it: `POST /api/v1/child/exit { pin }` → 204, the device is unpaired (same as a parent's "Bağlantıyı kaldır"), the screen lock stops and the app returns to the start screen. Parents get a notification (`ChildDeviceExited`).
- 422 `child.exit_pin_wrong` with `triesLeft`; after five wrong PINs in a row `child.exit_blocked` for 15 minutes (per device); `child.exit_no_pin` when no PIN is set (then a parent unpairs from their own phone).

## Cherries

Cherries are the existing chore-points ledger (`point_entries`), shown as cherries in the app.

- The child marks a chore or habit done: `POST /api/v1/child/chores/{id}/done`, `.../habits/{id}/done`.
- With `families.require_child_approval` on (the default, `PUT /families/{f}/child-mode`), this creates a pending `child_claims` row and notifies the parents (not caregivers). A parent approves or rejects it: `POST /families/{f}/claims/{id}/approve|reject`. A rejected one can be tried again the same day.
- Approved: a chore adds its points, a habit adds one cherry and ticks the habit for the parents too. Something a parent already ticked is not counted twice.
- Streak: days in a row with cherries earned. Every 7th day adds a bonus of 5 (`PointKind.Bonus`, once per day).
- Rewards: `POST /api/v1/child/rewards/{id}/redeem` spends cherries. A reward with `ScreenMinutes` adds that much screen time for today at once; for any reward the parents get a note.

## Screen time on the child's phone

- The phone measures its own use and reports today's running total: `POST /api/v1/child/screen { usedSeconds }`. The stored value only grows.
- The answer has `GoalMinutes` (the child's daily limit, null = no limit), `BonusMinutes`, `LimitMinutes`, `UsedSeconds`, `Locked`. The phone locks when `Locked` is true (see Android screen lock below).
- The first report over the limit notifies the parents. The child can ask for more: `POST /api/v1/child/screen/request { minutes }` (one note per 10 minutes).
- Parents give extra minutes for today: `POST /families/{f}/children/{c}/screen-bonus { minutes }` and see the phone's numbers at `GET .../device-screen` (`devices`: paired devices, `lastReportAt`: when a device's lock last reported; the app shows "lock is on" when that was in the last 3 minutes).
- `UsedSeconds` is the larger of what the phone measured and the parents' manual timer for today (the timer can count the TV or another screen; the larger, not the sum, so a timed tablet session doesn't count twice).
- The child's own devices get a push (`kind=ChildScreen`, in the first parent's language) when a parent sets, changes or removes the daily limit and when a parent gives extra minutes (`ChildDevicePush`). The token comes from `PUT /api/v1/child/push-token`.

## Child home

`GET /api/v1/child/home`: the child's name and color, balance, this week's cherries, streak and days to the next bonus, today's chores and scheduled habits (Todo / Pending / Done), rewards and screen status.

## Privacy

The child's phone stores only the device token. The server keeps the device name the parent sees and the last time it was seen. Unpairing or deleting the child removes access.

## Android screen lock (app)

`ChildLock.kt` on the child's phone, started from child mode once two permissions are granted (the child home shows a setup card):

- **Usage access** (`PACKAGE_USAGE_STATS`): adds up today's foreground time since local midnight from usage events. Hally itself, the system bars, the home screen and the parents' free apps don't count. Only the total goes to the server. While child mode is open, Hally reads the service's count every few seconds (`used` on the `hally/child_lock` channel), so the ring on the child's Today counts down live and the lock page appears as soon as the count reaches the limit, without waiting for the server.
- **Display over other apps** (`SYSTEM_ALERT_WINDOW`): when the limit is used up, a full-screen lock page covers every app except Hally, the phone app and emergency calls. Its buttons open Hally (buy minutes with cherries, ask a parent) or the dialer.
- A foreground service (`specialUse`, parental control) checks every 15 seconds (every 2 seconds while locked or in the last minute) and reports to `POST /api/v1/child/screen` every 30 seconds with the device token. It locks when its own count reaches the limit or when the server says `locked` (the parents' timer, bedtime).
- Five minutes before the limit the device itself shows a "5 minutes left" notification (once per day and limit, works offline).
- The lock page hides the status and navigation bars (immersive). The notification shade can still be pulled down, but whatever opens from it is covered again within 2 seconds. At bedtime it says "Good night" instead. Offline it keeps enforcing the last limit it heard. A 401 (parent unpaired the phone) stops it. It starts again after a restart or an app update.

Not done: iPhone (needs Apple's Screen Time / FamilyControls entitlement and a Mac; see `docs/ios-family-controls.md`). Play Console needs the Usage access, special-use foreground service, VPN and device admin declarations (parental control).

## Apps on the child's device

- With the lock running, the device posts its launcher apps every 30 seconds: `POST /api/v1/child/apps { apps: [{ package, label, seconds }] }` (today's foreground seconds per app). The answer is `rules`: the apps that are not simply allowed, `Blocked` or `Free`.
- Apps found at the first report are allowed. An app installed later is `Blocked` and `pending` until a parent decides; the parents get one `ChildAppInstalled` note (target = the child, opens `/child/{id}/apps`). An uninstalled app leaves the list.
- Parents: `GET /families/{f}/children/{c}/apps`, `PUT .../apps/{package} { rule: Allowed | Blocked | Free }`. A change pushes a note to the child's device (`kind=ChildScreen`).
- On the device: a blocked app in front is covered with "Bu uygulama kapalı" (its icon, "Açılmasını iste", "Geri dön") within 2 seconds. Free apps don't count toward screen time and stay usable when the time is up.
- "Açılmasını iste": `POST /api/v1/child/apps/ask { package }` adds a child request (`ChildAsk.AppPackage`, "Roblox açılsın mı?"); a parent's yes allows the app. Asking again while it waits does nothing.

## Sites (Android)

- Parents: `GET/PUT /families/{f}/children/{c}/web { safe, allowListOnly }`, `POST .../web/sites { domain, allowed }` (the same domain again moves it between the lists), `DELETE .../web/sites/{id}`. At most `ChildSite.MaxPerChild` sites. "Zararlı siteleri engelle" is on by default.
- The device gets the rules in the `web` part of the `POST /api/v1/child/apps` answer (`safe`, `allowListOnly`, `blocked`, `allowed`).
- `ChildWebFilterService` is a local `VpnService` that only routes the DNS server address: blocked names (and subdomains) get NXDOMAIN, so the browser says the site can't be reached. Everything else is forwarded to Cloudflare for Families `1.1.1.3` (safe on: adult content + malware) or `1.1.1.1`. With safe on, Google, Bing and YouTube answer with their SafeSearch / restricted hosts. In allow-list mode only the allowed names resolve. No lookup is logged or sent to the server.
- Known gaps: an app with its own DNS-over-HTTPS (some browsers' "secure DNS", or Private DNS set to a host in Android settings) bypasses it; the Settings guard below keeps the child out of those settings. Only one VPN can run at a time.

## Settings guard and uninstall protection (Android)

- In child mode the phone's Settings and the package installer are covered by a PIN page. A parent types the family's exit PIN: `POST /api/v1/child/pin-check { pin }` (same wrong-PIN counters as the exit PIN), then Settings stay open for 5 minutes. Hally itself opens Settings for its own setup steps (3 minutes) without the PIN.
- `ChildAdminReceiver` is a device admin with no policies: Android won't uninstall Hally until it's turned off in Settings, which the guard covers.
- When the device sees the VPN or device admin turned off it calls `POST /api/v1/child/protection-off { what: web | admin }`; parents get one `ChildProtectionOff` note per kind and day (opens the Siteler tab).
- The child home setup card now has four steps: usage access, display over apps, site filter (VPN) and uninstall protection.
