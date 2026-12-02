# iPhone / iPad: Screen Time control (FamilyControls)

The Android child lock (`ChildLock.kt`, site filter, uninstall protection) can't be copied to iOS: iOS apps can't
see which app is in front, draw over other apps or run a VPN for parental control. Apple's only way is the
**Screen Time API** (FamilyControls + ManagedSettings + DeviceActivity). This file is what to do once there is an
Apple Developer account and a Mac.

## 1. Ask Apple for the entitlement (account holder, no Mac needed)

`com.apple.developer.family-controls` works in development builds at once, but App Store / TestFlight builds need
Apple's approval: <https://developer.apple.com/contact/request/family-controls-distribution>. It's asked once
for the main app and once more for each extension's bundle id (Apple approves them per bundle id).

Suggested answer for "How will your app use Family Controls?":

> Hally is a family organiser for parents. In child mode, installed on a child's own iPhone or iPad and paired by
> a parent, parents set a daily screen time limit, block or allow apps and websites, and get a full-screen
> "time is up" shield when the limit is reached. The child's device shows at all times that it is managed by the
> family. We use FamilyControls (individual authorization by the parent on the child's device), ManagedSettings
> (shields, web content filter) and DeviceActivity (daily limit). No usage data leaves the device except today's
> total minutes; app and site choices are made by the parent in Apple's own picker and are opaque tokens.

## 2. What to build (needs Xcode on a Mac)

| Android today | iOS equivalent |
| --- | --- |
| Usage access + lock overlay at the limit | `DeviceActivityMonitor` extension with a daily schedule and a `DeviceActivityEvent` threshold = the goal; at `eventDidReachThreshold` set `ManagedSettingsStore().shield.applicationCategories = .all(except: freeApps)` |
| "Süren doldu" lock page | `ShieldConfigurationDataSource` extension (title, cherry colour, "Hally'yi aç" button). The shield can't be fully custom; text + icon + two buttons |
| Kapalı / Serbest apps | Parents pick apps in `FamilyActivityPicker` **on the child's device** (tokens are device-local); store `FamilyActivitySelection` in the app group `group.app.hally` |
| Site filter | `ManagedSettingsStore().webContent.blockedByFilter = .auto(blocked, except: allowed)` (adult filter + own list) or `.specific(allowed)` for allow-only mode |
| Uninstall protection | `ManagedSettingsStore().application.denyAppRemoval = true` |
| Settings PIN guard | Not needed: with individual authorization the child can't turn off Screen Time for Hally without the parent's Apple ID / device passcode |
| "Açılmasını iste" | `ShieldActionDelegate` extension: the secondary button posts a child ask (`POST /api/v1/child/apps/ask`) through the shared keychain token |

Constraint: app names aren't visible to Hally on iOS (tokens only), so the parent's "Uygulamalar" list stays
Android-only; on iPhone the parent opens Apple's picker from the child's device in child mode ("Uygulamaları
seç", behind the exit PIN).

## 3. Steps on the Mac

1. Xcode → Runner target → Signing & Capabilities → **+ Family Controls**; add the same to the new extensions.
2. File → New → Target: **Device Activity Monitor Extension** (`HallyActivity`), **Shield Configuration
   Extension** (`HallyShield`), **Shield Action Extension** (`HallyShieldAction`); all in app group
   `group.app.hally` (already used by `HallyWidgets`).
3. Flutter side: a `hally/child_lock` MethodChannel implementation in `AppDelegate.swift` with the methods
   Android has (`status`, `start`, `stop`, `token`, `baseUrl`; `openUsageAccess` / `openOverlay` / `startWeb` /
   `requestAdmin` become no-ops), calling
   `AuthorizationCenter.shared.requestAuthorization(for: .individual)` on first start.
4. Test on a real device (the Screen Time API doesn't work in the Simulator), then TestFlight once Apple has
   approved the distribution entitlement for every bundle id.
