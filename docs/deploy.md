# Production deployment and store builds

## 1. API server

`deploy/docker-compose.prod.yml` runs everything on one Linux server with Docker:

| Service | What it does |
|---|---|
| `caddy` | The only public service (ports 80/443). Gets and renews the HTTPS certificates for `API_DOMAIN` and `SITE_DOMAIN` automatically, forwards `API_DOMAIN` to the API and serves the `site/` pages (privacy policy, KVKK, account deletion) on `SITE_DOMAIN`. Blocks `/api/v1/admin/*` from the internet. |
| `api` | The .NET API, `ASPNETCORE_ENVIRONMENT=Production`, dev sign-in off, migrations on start. |
| `postgres` | PostgreSQL 16, data in the `pgdata` volume. No published port. |
| `backup` | `pg_dump` once a day into the `backups` volume, keeps `BACKUP_KEEP_DAYS` (30) days. |

A small VPS is enough to start (2 vCPU, 4 GB RAM, for example Hetzner CX22 in Germany, about €5/month).
EU hosting keeps the data close to Türkiye and under GDPR.

### First start

1. Server: Ubuntu 24.04, then install Docker: `curl -fsSL https://get.docker.com | sh`.
2. Domain: create `A` records for the API (e.g. `api.example.com`) and the web pages (e.g. `hally.example.com`, `SITE_DOMAIN`) pointing at the server's IP. Wait until `ping api.example.com` shows that IP.
3. Firewall: allow only 22, 80, 443 (`ufw allow OpenSSH && ufw allow 80 && ufw allow 443 && ufw enable`).
4. Code and settings:
   ```bash
   git clone https://github.com/gseker08/hally.git && cd hally/deploy
   cp .env.prod.example .env && nano .env      # fill in; random values: openssl rand -base64 48
   docker compose -f docker-compose.prod.yml up -d --build
   ```
5. Check: `curl https://api.example.com/health/ready` returns `Healthy`.

Keep a copy of `deploy/.env` somewhere safe (a password manager). `STORAGE_ENCRYPTION_KEY` in particular: stored photos
cannot be decrypted without it.

### Updating

```bash
cd hally && git pull && cd deploy && docker compose -f docker-compose.prod.yml up -d --build
```

### Backups

- List: `docker compose -f docker-compose.prod.yml exec backup ls -lh /backups`
- Copy one to your computer: `scp root@SERVER:/var/lib/docker/volumes/hally_backups/_data/hally-2026-12-01.sql.gz .`
- Restore (into an empty database): `gunzip -c hally-….sql.gz | docker compose -f docker-compose.prod.yml exec -T postgres psql -U hally -d hally`
- Copy backups off the server regularly (or enable the hosting provider's snapshots): a backup on the same disk is lost with the server.
  Photos live in the `hally_documents` volume; provider snapshots cover them too.

### Logs and metrics

Full guide: [logging.md](logging.md). In short:

- Search: Seq, through an SSH tunnel: `ssh -L 5380:127.0.0.1:5380 root@SERVER`, then open http://localhost:5380.
- Errors and alerts: Sentry (`SENTRY_DSN`), which e-mails you.
- Raw output: `docker compose -f docker-compose.prod.yml logs -f api` (5 × 10 MB per container).
- Metrics are blocked at Caddy. From the server:
  `docker compose -f docker-compose.prod.yml exec caddy wget -qO- --header "X-Admin-Key: <ADMIN_API_KEY>" http://api:8080/api/v1/admin/metrics`

## 2. Store builds

Store builds read their settings from `mobile/release.json` (git-ignored). Copy `mobile/release.example.json` and fill in
`HALLY_API_URL` (`https://` + `API_DOMAIN`) and the Google client ids. Release builds never show the developer sign-in,
even without `HALLY_DEV_SIGN_IN=false`.

### Android (Play Console)

1. Upload key, once (keep the file and passwords safe; losing them means asking Google to reset the key):
   ```
   keytool -genkey -v -keystore C:\src\keys\hally-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. `mobile/android/key.properties` (git-ignored):
   ```
   storeFile=C:\\src\\keys\\hally-upload.jks
   storePassword=...
   keyAlias=upload
   keyPassword=...
   ```
3. Build: `cd mobile && flutter build appbundle --release --dart-define-from-file=release.json`
   → `build/app/outputs/bundle/release/app-release.aab`
4. Raise `version:` in `pubspec.yaml` (the number after `+` must grow with every upload).

### iOS

Needs an Apple Developer account and a Mac or a cloud build service (Codemagic). See `docs/mobile/ios.md`.

## 3. Store listing checklist

Keep this list in step with the privacy texts (`site/gizlilik.html`, `site/privacy.html`, `site/kvkk.html` and the
`privacyPoint*` strings in the app). When a feature starts collecting something new, update all of them together.

- Privacy policy URL: `https://<SITE_DOMAIN>/gizlilik.html` (served by Caddy from `site/`). Same URL in
  `PRIVACY_POLICY_URL`. Account deletion URL: `https://<SITE_DOMAIN>/hesap-silme.html`.

### Play → Target audience and content

Child mode runs on the child's own phone, so the app is used by children too. Do **not** answer "18+ only".
Pick the adult age groups **and** the children's groups the child mode is meant for (e.g. 6–8, 9–12). This puts
Hally under the [Families policy](https://support.google.com/googleplay/android-developer/answer/9893335):

- every SDK must comply with the policy, and any ads SDK must be Families self-certified. Hally has no ads SDK;
  Firebase Cloud Messaging, Google Maps, Sentry and LiveKit are used without ads or advertising IDs. Keep it that
  way (no `firebase_analytics`, no ad networks);
- no advertising ID: `com.google.android.gms.permission.AD_ID` must not be in the merged manifest;
- the store listing, screenshots and the child screens must suit children;
- "Teacher Approved" / Families programme listing is optional; the policy applies anyway.

### Play → Data safety

All of it is optional except the account. Encrypted in transit: yes. Users can request deletion: yes (in the app and
by the deletion URL). Sold: no. Used for ads: no. Service providers (Hetzner, OpenAI, Firebase, Sentry) count as
"not shared".

| Play category | Data type | What it is in Hally | Notes |
| --- | --- | --- | --- |
| Personal info | Name, Email address, User IDs | Account, family members | Required |
| Personal info | Other info | Children's and relatives' first names, birth year, kinship ("Babaanne", "Annem") | |
| Personal info | Phone number | Emergency card contacts of a relative (name, relation, phone) | Entered by the family |
| Financial info | Other financial info | Pocket money and allowance records ("Ödedim"), shared expenses | Hally moves no money |
| Health and fitness | Health info | Medication and doses, vaccines, height/weight, sleep, feeding, health card; for relatives: medicine plan and "Taken", readings (blood pressure, pulse, sugar, weight, temperature, oxygen), daily "I'm fine", appointment questions and notes | Sensitive; explicit consent when a relative is added |
| Messages | Other in-app messages | Family chat, assistant messages, child "Bir şey iste" requests | |
| Photos and videos | Photos | Captures, chat photos, child and family photos, caregiver report photos | Stored encrypted |
| Photos and videos | Videos | Video calls | Processed ephemerally, never stored |
| Audio | Voice or sound recordings | Voice messages in chats (up to 2 minutes, also from child-mode phones); "Metne çevir" sends one to OpenAI for a transcript, kept with the message | Stored encrypted, deleted with the message, account or family. Not ephemeral. Shared with OpenAI (service provider) only when transcribed |
| Audio | Other audio files | Voice calls (sound of the call) | Processed ephemerally, never stored. Voice commands are turned into text on the phone, so no audio from them reaches us |
| Files and docs | Files and docs | PDFs you share to Hally | Stored encrypted, deleted after 30 days |
| Calendar | Calendar events | Phone calendars shared as "Ailem" | |
| Location | Precise location, Approximate location | Family map (last position only, arrive/leave for 30 days); weather city (~10 km); Easy mode "Help" (one position when pressed, kept 30 days); a relative on the family map only after their own "Yes" on the Easy mode phone | Only while the app is open |
| App activity | App interactions, Other user-generated content | Usage metrics without names; tasks, events, lists | |
| App activity | Installed apps | Child mode: launcher apps on the child's device with today's time in each, so parents allow or close them | Child devices only |
| App info and performance | Crash logs, Diagnostics | Sentry, if `SENTRY_DSN` is set | |
| Device or other IDs | Device or other IDs | Push token, child-phone device key (hashed) | |

### Play → Permission declarations

Each needs a short declaration (and often a video) in Play Console → App content:

| Permission | Why Hally needs it | Declaration |
| --- | --- | --- |
| `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` | Family map, only while the app is open | Location permissions form; no background location |
| `CAMERA`, `RECORD_AUDIO` | Photo capture, voice command, voice and video calls | Explained in the store description and in the permission prompt |
| `USE_FULL_SCREEN_INTENT` | Incoming-call screen; a relative's "Help" call rings like an alarm | "Calling" use case (Android 14+ grants it only to calling and alarm apps); mention the help call in the declaration |
| `PACKAGE_USAGE_STATS` | Child mode: today's screen time and the app in front on the child's device (time limit, blocked apps) | Usage access declaration: parental control |
| `SYSTEM_ALERT_WINDOW` | Child mode: lock page over other apps when the limit is reached | Parental control |
| `FOREGROUND_SERVICE_SPECIAL_USE` | Child mode screen-time service (`ChildLockService`) | Foreground service declaration, special use: parental control, with a short video |
| `BIND_VPN_SERVICE` (`ChildWebFilterService`) | Child mode site filter: a local VPN that only answers DNS lookups on the device | VpnService declaration: "parental control", core functionality; no traffic leaves through Hally, nothing logged |
| `BIND_DEVICE_ADMIN` (`ChildAdminReceiver`, no policies) | Child mode uninstall protection: removing Hally needs the parent PIN | Device admin is allowed for parental control apps; mention it in the description |
| `READ_CALENDAR`, `WRITE_CALENDAR` | Calendar sync | No form; must match Data safety (Calendar events) |
| `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED` | Reminders, child lock after restart | None |

Play also checks child-mode monitoring against the stalkerware rules: the child's phone must always show that
location and screen time are shared (it does), and the app must not hide its icon. The manifest declares `<meta-data android:name="isMonitoringTool" android:value="child_monitoring" />`
(required by Play for parental-control apps in every version code); Play Protect then tells users that a monitoring app
is installed, so say so in the store description.

Health apps declaration (App content → Health apps): Hally tracks medicines and readings for children and relatives, so
tick "Medication and treatment management" and "Health and fitness tracking"; it makes no diagnosis and is not a medical
device (the family sets every range). Easy mode phones are the relatives' own; the "Help" location is taken once when
pressed, never in the background.

### App Store → App Privacy

The same data types as the Data safety table, "not used for tracking", "linked to the user". Calls: Audio Data and
Photos or Videos, used for App Functionality. Age rating: answer the questionnaire for the children's mode as well.
Apple's Kids category is not required; if chosen, the stricter Kids rules apply.

### Both

A reviewer account. Sign-in is Google or Apple only, so create a separate Google account for review, sign in with it
once, add a sample family (with a paired child phone if possible), and put its email and password in the review notes.

## Calls

Voice and video calls need the optional LiveKit service (`COMPOSE_PROFILES=calls`), a DNS record for `RTC_DOMAIN` and ports 7881/tcp + 7882/udp open. See [calls.md](calls.md).
