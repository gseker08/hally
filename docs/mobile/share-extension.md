# Share into Hally (Android intent filters, iOS Share Extension)

The Dart side (`lib/features/share`) uses [`receive_sharing_intent`](https://pub.dev/packages/receive_sharing_intent).
`ShareListener` wraps the signed-in shell and routes every share:

- **Text, links, up to 6 images and PDFs** open the intake screen (`/capture/intake`, "Hally'ye gelenler"). The parent
  picks who it is for (last choice remembered on the phone), then everything goes to the API as **one** capture
  (`POST captures` with `text`, repeated `files`, repeated `childIds`, `source=Share`).

Nothing is created until a parent approves it. Video and other files are ignored.

Android reports a shared *file* with type `text/plain` as a text item whose value is a file path; `mapShared` ignores
such paths unless they are PDFs.

## Android

`android/app/src/main/AndroidManifest.xml`, main `<activity>`: `SEND` for `image/*`, `text/plain`, `application/pdf`,
and `SEND_MULTIPLE` for `image/*`, `application/pdf`.

## iOS

Done in the project (`mobile/ios/ShareExtension`): a Share Extension that subclasses `RSIShareViewController` and
opens the app right away, the App Group `group.app.hally` on Runner and the extension (`CUSTOM_GROUP_ID`), the
`ShareMedia-app.hally` URL scheme, and the `receive-sharing-intent` Swift package linked into the extension.
It accepts text, one link, up to 6 images and up to 6 files (PDF). With an Apple Developer account,
register `app.hally.ShareExtension` with the same App Group (see `ios.md`).

## Manual test

1. In a messaging app, share a school message and two screenshots to Hally. The intake screen lists them; pick a child and tap
   "Duyuruları bul". The review list shows the items tagged with that child.
2. Share a PDF (an exam schedule) the same way.
