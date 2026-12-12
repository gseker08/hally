# Security hardening

What protects the production API against floods, scrapers and common web attacks, and what to check on the server.
The full prioritised audit (2026-12-11, Turkish) lives in the project files: `hally/guvenlik/`.

## In the code

| Layer | Where | What |
|---|---|---|
| Flood protection | `Common/RateLimits.cs` | Token bucket on every request: per signed-in person (`RateLimit:UserPerMinute`, 600), otherwise per address, IPv6 /64 as one (`RateLimit:AddressPerMinute`, 300). Sign-in and refresh: `RateLimit:AuthPerMinute` (30) per address. 429 + `Retry-After`. `/health/*` is never limited. |
| Expensive or guessable calls | `Program.cs` | Demo scan 5/h per address + server cap, child pairing 10/10 min per address + global wrong-code cap, assistant 60/h per person. |
| Tokens | `Auth/TokenService.cs` | Access token 30 min (HS256, issuer/audience checked, 30 s skew), refresh 60 days, rotated on every use; reusing a spent refresh token revokes all of that person's tokens. Deleted accounts are cut off at once (`LiveAccounts`). |
| Links | `Common/Crypto.cs` | Invite, helper (`/s/`) and calendar (`/ics/`) links are 256-bit random; logs mask them (`Common/Logging.cs`). |
| Uploads | `PhotoFormat`, `AudioFormat`, vault | Type comes from the file's first bytes, not the client; size caps; files encrypted at rest; served with `nosniff`. |
| Server header | `Program.cs` | Kestrel does not send `Server:`. |

The tests switch the limits off (`RateLimit:Enabled=false`); `RateLimitTests` turns them back on.

## In Caddy (`deploy/Caddyfile`)

Every site sends HSTS (1 year), `nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, a restrictive
`Permissions-Policy` and a Content-Security-Policy (the API's HTML pages load nothing from other sites). `/api/v1/admin/*`,
`/hangfire*` and `/swagger*` answer 404 from outside.

## Development compose

`docker-compose.yml` is for development only: dev sign-in, a public LiveKit secret, Seq without a password.
Its ports listen on 127.0.0.1 unless `DEV_BIND=0.0.0.0` is set (real-phone tests on Wi-Fi). Never run it on the
server: Docker-published ports bypass `ufw`.

## Server checklist (run by hand, read-only first)

- SSH: key only (`PasswordAuthentication no`, `PermitRootLogin prohibit-password`), fail2ban for sshd.
- Firewall (provider panel and/or ufw): only 22, 80, 443, 7881/tcp, 7882/udp. `ss -tlnp` must not show 5432 or 8080 on `0.0.0.0`.
- `unattended-upgrades` on; reboot after kernel updates.
- `deploy/.env`: `chmod 600`, owned by root; a copy off the server.
- Backups: nightly `pg_dump` in the `backups` volume. Copy off the server, encrypted, and test a restore monthly.
- Monitoring: Sentry (errors + uptime on `/health/ready`), Seq (14 days).
