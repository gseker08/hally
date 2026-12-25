# Hally web pages (landing page, privacy policy, KVKK, account deletion)

## Landing page

`index.html` (Turkish) and `en.html` (English) are the product's landing page at https://hally.lusnikaapps.com/.
They share `assets/landing.css` and load nothing from other sites (no scripts, no web fonts from Google): fonts are
subsets of the app's own Figtree and Bricolage Grotesque in `assets/fonts` (OFL licences next to them), phone screens
are real app screenshots in `assets/img` (720 px WebP). The colours are the app's Soft Cherry tokens, with a dark palette
for `prefers-color-scheme: dark`.

The Google Play buttons link to `details?id=app.hally`. The App Store buttons say "Çok yakında" / "Coming soon" until the
Apple ID is known: then make them `<a class="store" href="https://apps.apple.com/tr/app/id<Apple ID>">` like the Play
ones (Apple ID = App Store Connect > App Information), top and bottom of both pages. The legal pages keep `style.css`.

Static pages served by the API server's Caddy (`SITE_DOMAIN`, see below). Both stores ask for these links:

| Page | Store field |
|---|---|
| `gizlilik.html` (TR) / `privacy.html` (EN) | Play Console → App content → Privacy policy; App Store Connect → App Privacy → Privacy Policy URL |
| `hesap-silme.html` | Play Console → App content → Data safety → "Delete account URL" |
| `kvkk.html` | Linked from the policy; KVKK aydınlatma metni |

The API's `PRIVACY_POLICY_URL` should point at `gizlilik.html`, so the in-app privacy screen links to it.

## Before publishing: fill in the placeholders

Every value to fill in is marked `<span class="todo">[...]</span>` (and `mailto:[E-POSTA]` in two links). Replace the whole
span with plain text, for example `<span class="todo">[E-POSTA]</span>` → `destek@hally.app`.
In Visual Studio / VS Code: Find in Files (`Ctrl+Shift+F`) for `class="todo"` in `site/`.

| Placeholder | What to write |
|---|---|
| `[AD SOYAD / ŞİRKET UNVANI]`, `[NAME / COMPANY]` | Who publishes the app (the data controller). Your own name for an individual developer account. |
| `[ADRES]`, `[ADDRESS]` | A postal address for KVKK requests. |
| `[E-POSTA]`, `[EMAIL]` | A support address you read. |
| `[AI SAĞLAYICISI]`, `[AI PROVIDER]` | The AI company in `AI_BASE_URL`, e.g. "OpenAI (ABD)". |
| `[BARINDIRMA SAĞLAYICISI, ÜLKE]` | Where the API runs, e.g. "Natro (Türkiye)". |
| `[YEDEK SAKLAMA SÜRESİ]`, `[BACKUP DAYS]` | How long database backups are kept, e.g. 30. |
| `[YAYIN TARİHİ]`, `[RELEASE DATE]` | Today's date when you publish. |

The optional Pages workflow publishes nothing (and shows a warning) while any `class="todo"` is left.

This text is a careful starting point, not legal advice. Because the app stores children's health data, a short review by a
KVKK lawyer before launch is worthwhile.

## Where the pages are published

Optional GitHub Pages copy (public repository only): Settings → Pages → Source: **GitHub Actions**, then run the Pages
workflow by hand. It appears at `https://<github-user>.github.io/hally/`.

The live pages are served by the API server itself: Caddy serves `site/` on `SITE_DOMAIN` (`hally.lusnikaapps.com`,
DNS `A hally → server IP` at Natro). After changing a page: on the server `cd /root/hally && git pull`, nothing to restart.
The API's `PRIVACY_POLICY_URL` is `https://hally.lusnikaapps.com/gizlilik.html`.
