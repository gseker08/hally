# Logging, error reports and alerts

Three places, each with one job:

| Where | What | Kept | Who sees it |
| --- | --- | --- | --- |
| **Seq** (on the server, `seq` service) | Every log line of the API, searchable | 14 days (retention policy, below) | You, through an SSH tunnel |
| **Sentry** (`hally-api`, `hally-app` projects) | Errors with stack traces, app crashes, outside services failing | 30 days (free plan) | You; it e-mails on new problems |
| **Docker log files** | Raw console output of each container | 5 files × 10 MB per container | Over SSH |

Caddy writes no access log, so client IP addresses are not stored anywhere.

## What never goes into a log

The API passes every log line through `LogScrubber` (`backend/src/Hally.Api/Common/Logging.cs`) before Seq, the
console or Sentry see it:

- link tokens in paths: helper links `/s/{token}`, invitations `/i/{token}` and `/invitations/{token}`, calendar
  feeds `/ics/{token}.ics` become `[token]`;
- e-mail addresses become `[email]`, phone numbers `[phone]`;
- query strings are never logged (SignalR's `access_token` lives there).

Write log messages so there is nothing to scrub: a fixed text plus ids and counts.

```csharp
logger.LogWarning(ex, "Medication push failed for family {FamilyId}", familyId);   // yes
logger.LogInformation("Reminder for {ChildName}: {Title}", child.Name, ev.Title);   // never
```

Never log names, messages, notes, locations, health or medication details, photos, or request bodies. Ids (GUIDs)
are fine.

Sentry gets only the code error: exception type, stack trace and the log line's template (not its values), with
e-mails, phone numbers, link tokens and ids (GUIDs) masked. No user, family or child ids, no extras or tags other
than `correlation_id`, no server name, cookies, headers other than `User-Agent`/`Accept*`/`Content-Type`, request
bodies or query strings, no breadcrumbs and no performance traces. The app sends the same: no user, IP,
breadcrumbs, traces, screenshot or view hierarchy. Ids stay in our own logs (console, Seq), which never leave the
server.

## Finding one request

Every response carries `X-Correlation-Id`. The app may send its own (8–64 letters, digits, `-`, `_`, `.`); otherwise
it is the trace id. Every log line of that request has the same `CorrelationId`, and Sentry tags the event
`correlation_id`. The one-line request summary also has `UserId`, `FamilyId` and `ChildId` (ids only).

In Seq: `CorrelationId = 'abc…'`, or `UserId = '…' and @Level = 'Error'`.

## Seq

- Open: `ssh -L 5380:127.0.0.1:5380 root@SERVER`, then http://localhost:5380. Sign in as `admin` with
  `SEQ_ADMIN_PASSWORD` (only read on Seq's first start; change it in Seq afterwards).
- Retention, once: Settings → Data → Retention policies → delete all events after **14 days**.
- Licence: the free Individual licence allows one person to use the web page. A team needs a paid licence.
- Memory: limited to 1 GB in the compose file.

## Sentry

- Turn on by setting `SENTRY_DSN` in `deploy/.env` (API) and `SENTRY_DSN` in `mobile/release.json` (app; Codemagic
  reads `SENTRY_DSN_MOBILE`, GitHub beta builds the `SENTRY_DSN_MOBILE` variable). The app masks tokens, e-mails,
  phone numbers, ids and coordinates in crash messages and drops breadcrumbs (`mobile/lib/core/monitoring/error_scrubber.dart`).
- Errors (`Error` and above) are sent from every source, including background jobs: a Hangfire job that fails after
  all its retries logs `Background job … failed after all retries`.
- Warnings are sent only from the code that talks to outside services: push (`Features.Notifications`), AI
  (`Infrastructure.Ai`), calls (`Features.Calls`) and the stores (`Features.Billing`).
- Alerts (in Sentry → Alerts): e-mail on every new issue, and on an issue seen more than 20 times in an hour.
  Add an uptime monitor for `https://API_DOMAIN/health/ready`.

## Development

`docker compose up` also starts Seq without a password at http://localhost:5380 (`SEQ_PORT` to change it). The
console shows plain text with the correlation id; set `Logs__Json=true` for JSON lines.
