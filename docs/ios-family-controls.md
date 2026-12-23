# iPhone / iPad: child lock with Apple's Screen Time API (FamilyControls)

The Android child lock (`ChildLock.kt`, VPN site filter, device admin) can't be copied to iOS: iOS apps can't see
which app is in front, draw over other apps or run a VPN for parental control. Apple's way is the **Screen Time API**
(FamilyControls + ManagedSettings + DeviceActivity). It is built, but switched off in release builds until Apple
approves the entitlement.

## Setup in one step (since 2026-12-23)

The parent's Apple approval is the whole setup: every app counts (`DeviceActivityEvent` without apps) and closes at the
limit (`.all(except: free)`). Picks are optional: *free* (at most 20; the sheet refuses "everything"), *blocked* (at most 50,
Apple closes none of them above that) and the names for the parents' phones. The *counted* pick of older builds is no longer
asked. Hally's own foreground minutes and the *free* apps' minutes are taken off the total (`ChildControls.recordUsed`).
"Uygulama seçimi" on the iPad shows what the lock does now or why it stays open (`ChildControls.state`).

## What is built

| Android | iPad / iPhone |
| --- | --- |
| Usage access + lock overlay at the limit | `HallyActivity` extension (`ios/HallyActivity`): daily `DeviceActivitySchedule` with an event every 5 minutes of use (every 15 after 2 h, up to 8 h, plus one at the limit; iOS 17.4+ also counts time before the schedule started). Each event saves the minutes, shields apps when the limit is reached and reports to `POST /api/v1/child/screen` |
| "Süren doldu" page | `HallyShield` extension (`ios/HallyShield`): Apple's shield with Hally's colours, cherry icon and "Süren doldu" / "Uyku vakti" / "Bu uygulama kapalı" |
| Kapalı / Serbest apps | A parent picks apps on the child's device in Apple's `FamilyActivityPicker` right after the Apple approval, later behind a parent's yes on their phone (`/api/v1/child/asks/app-picks`): *counted*, *free* (stay open when time is up) and *blocked* (always closed). Tokens stay on the device; Hally never sees app names |
| App list with time per app | A parent picks apps on the iPad and types a name for each ("Telefonunda görünecek uygulamalar", at most 15). The sheet lists every app already picked on the iPad; only those with a name are sent. Names can't be filled in: Apple gives them only to the shield and report extensions, and `FamilyActivityData` (names with `approvedWithDataAccess`) works only in the EU with an EU Apple Account. Every named app has its own `DeviceActivitySchedule` (`hally.app.<id>`, events at 1, 5, 10, 15 ... 300 minutes, so times are approximate) and is reported with `POST /api/v1/child/apps/named` as `ios:<device>:<id>`. The parents' "Uygulamalar" list then works as on Android; Kapalı / Serbest is written into the *blocked* / *free* picks on the iPad. Apps nobody named don't appear, they only count in the total |
| Site filter (VPN) | `ManagedSettingsStore.webContent.blockedByFilter` from `GET /api/v1/child/apps` → `web`: `.auto(blocked, except: allowed)` when "harmful sites" is on, `.all(except: allowed)` for allow-only, `.specific(blocked)` otherwise (Apple allows 50 domains per list). Works in every browser and in apps' web views |
| Uninstall protection | `application.denyAppRemoval = true` |
| Settings PIN guard | Not needed: with `.child` authorization only the parent's Apple ID can remove Hally's Screen Time access |
| Server lock (bedtime, parent timer, extra time) | `sync()` every minute while Hally is open, when it comes back to the front, at each extension event and on a `ChildScreen` push (content-available, `ChildLockPush`; iOS may delay it and skips it when Hally was swiped away) |

Hally itself never counts, and it should stay open when the time is up (Apple doesn't document whether `.all()` covers the app that sets it; check on a device). On iOS
the child screen shows "Ekran süren doldu" on Today instead of the full lock page (bedtime still closes it).

Shared code: `ios/HallyChild/ChildControls.swift` (app + both extensions, state in app group `group.app.hally`).
Flutter: method channel `hally/child_lock` (`ios/Runner/ChildLockChannel.swift`, `lib/features/child_mode/child_lock.dart`),
setup card `_IosLockSetup` in `kid_screens.dart`.

**Requirement:** the child's device must be signed in with a **child Apple Account in the parent's Family Sharing**.
`AuthorizationCenter.requestAuthorization(for: .child)` then asks the parent's Apple ID on the child's device. Apple says
`.individual` is not for parental control (the child could turn it off), so Hally doesn't offer it.

## Why it's off in release builds

`com.apple.developer.family-controls` works in development builds, but App Store / TestFlight signing needs Apple's
**Family Controls (Distribution)** approval for every bundle id that uses it. Until then the extensions and the
entitlement would break the Codemagic build. So:

- `ios/scripts/family_controls.rb` adds the two extension targets, the entitlement and `HallyFamilyControls = true` in
  Info.plist to the checkout. The default project doesn't have them; the Swift in Runner compiles either way and the app
  reports "not supported" without the Info.plist flag.
- CI (`.github/workflows/ci.yml`, no signing) always runs the script, so the Swift stays compiled and green.
- Codemagic runs it only when `HALLY_FAMILY_CONTROLS` is "true" (codemagic.yaml `vars`).

## Turning it on (account holder, no Mac needed)

1. developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → **+** → App IDs → App: create
   `app.hally.HallyActivity` and `app.hally.HallyShield` (description "Hally Activity" / "Hally Shield"), each with
   **App Groups** (`group.app.hally`) and **Family Controls**.
2. On `app.hally`, `app.hally.HallyActivity` and `app.hally.HallyShield`: **Capability Requests** tab → Family Controls
   (Distribution) → Request. Form text: `/mnt/project-files/hally/ipad-ekran-suresi/apple-family-controls-basvuru.md`
   in the project files.
3. When Apple has approved all three: on `app.hally` enable Family Controls in the Capabilities tab, then in Codemagic →
   Team settings → Code signing identities → iOS provisioning profiles fetch/refresh App Store profiles for the three ids.
4. `HALLY_FAMILY_CONTROLS: "true"` in codemagic.yaml `vars` (on since 2026-12-22; set "false" to build without the child lock).
5. On the child's iPad: open Hally in child mode → "Ekran kilidini aç" card → Ekran Süresi izni (parent's Apple ID),
   nothing else is required. Later changes ("Uygulama seçimi") need a parent's Evet on their phone:
   `POST /api/v1/child/asks/app-picks` makes a normal child request (Evet/Hayır on the notification), a yes opens the
   picker on the iPad for 10 minutes. No PIN.

Test on a real device (the Screen Time API doesn't work in the Simulator).

## When the lock can be bypassed

- **Offline:** the iPad keeps counting and closes the apps at the last limit it knows. Changes and minutes sync later.
- **Deleting Hally:** Apple blocks it on a child account while a parent's approval stands; `denyAppRemoval` is set too.
- `ChildSilenceJob` (server, every half hour, 7–21 family time) sends a silent push to locked devices that went quiet.
  Parents get a `ChildDeviceSilent` notice when the push service no longer knows the device (Hally removed) or after
  three hours without an answer (from 10:00, once per silence).
- `ChildControls.reportAccess()` reports Screen Time access turned off in Settings (`protection-off`, `screen`), the next
  time Hally runs.

## Extra time without internet

A parent's "Ekstra süre ver" can make a six-digit code for a device that is offline (iPad and Android).

- Both sides compute it: HMAC-SHA256 of `day|minutes|serial` with the child's key (`ScreenCodes.cs`, `offline_code.dart`).
  The key comes with `GET /child/home`, so the device must have been online once with this version.
- The device tries 15/30/60 minutes and ten serials for today, takes each code once, and waits 15 minutes after five
  wrong tries. Bedtime isn't opened by a code.
- `ChildControls.addCode` / `ChildLock.addCode` raise the limit at once and keep the code. The next `POST /child/screen`
  that gets through carries it with the seconds counted at that moment; the server then records the extra time.
