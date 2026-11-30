# WhatsApp school groups → Hally

In Turkey school announcements arrive in WhatsApp class groups, not email. Hally does **not** connect to WhatsApp
(no bot, no Business API, no notification reading). The parent hands content over explicitly, in three ways:

| Way | Where | What is sent |
| --- | --- | --- |
| Share → Hally | WhatsApp share sheet (messages, up to 6 screenshots, PDFs) | The shared text and files, as one capture |
| Read the copied message | "Ekle" sheet, shown only when the clipboard has text | Only after the tap; same intake screen |
| WhatsApp chat export | "Ekle" → WhatsApp sohbeti, or Export chat → Hally | A trimmed, scrubbed text (see below) |

Rejected options: Android `NotificationListenerService` (sees every notification on the phone, Play restricted
permission, KVKK explicit consent, impossible on iOS) and the WhatsApp Business API (a bot cannot join a school group,
needs Meta business verification, charged per message).

## Chat export privacy (`lib/features/share/whatsapp_chat.dart`)

Everything below runs on the phone before anything is sent:

- Parses Android (`30.11.2026 09:12 - Name: …`), iPhone (`[30.11.2026 09:12:34] Name: …`) and US (`11/30/26, 9:12 AM`)
  formats; system lines, media placeholders and deleted messages are dropped.
- Keeps only the last 7/14/30 days (parent's choice) and, for a group imported before, only messages newer than the last
  import.
- Replaces every sender with "Kişi 1, Kişi 2…" (localized) wherever the name appears, and phone numbers with `[numara]`.
  Children's names are left alone so the server can still tag the right child.
- Caps the text at 19,000 characters, keeping the newest messages.

The group name → children link and the last-import time are stored only on the phone (secure storage,
`hally.capture_memory`). On the server a `ChatExport` capture's text is **cleared right after extraction**
(`Capture.ForgetText`), past-dated items are dropped, and relative dates ("yarın") are resolved from each message's own
date by the model, which writes the absolute date into `dateText`.

## API

`POST /api/v1/families/{familyId}/captures` (multipart):

- `text` (optional, ≤ 20,000 chars), `source` (`Share`, `Clipboard`, `ChatExport`, …)
- `files` (repeated, ≤ 6, each ≤ 10 MB, total ≤ 24 MB): JPEG, PNG, WebP, HEIC or **PDF** (sent to the model as a file
  part). The old single `file` field still works.
- `childIds` (repeated): tags every found item that names no child; a child named in the content wins.

The response adds `skipped` (`kind`, `title`, `date`): items already pending or approved in the family, shown in the
review list as "Bu zaten takvimde" instead of being dropped silently.
