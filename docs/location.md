# Aile konumu (aile haritası)

Life360 benzeri, isteğe bağlı konum paylaşımı. **1. aşama** bu sürümde: konum yalnızca Hally telefonda açıkken gider,
arka plan konumu yoktur, bu yüzden Play Console'da arka plan konum beyanı gerekmez.

## Nasıl çalışır

- Her yetişkin (ebeveyn, bakıcı, aile üyesi) kendi paylaşımını **Aile → Aile haritası → ⚙️ (Konumum)** ekranından açar:
  `1 saat`, `Bugün` (ailenin saat diliminde gece yarısına kadar) ya da `Hep`.
- Çocuğun paylaşımını **ebeveyn** açar (haritada çocuğun satırındaki ayar). Çocuğun telefonunda "Konumun ailenle
  paylaşılıyor" kartı her zaman görünür; çocuk kapatamaz (gizli takip yok, Play'in takip yazılımı kuralı).
- **Kim kimi görür:** ebeveynler herkesi görür. Bakıcı ve aile üyeleri (ebeveyn olmayan üyeler) yalnızca kendilerini ve
  paylaşan kişinin "Kimler görsün?" listesinde onları açtığı kişileri görür; çocuklarda ayrıca kendi çocuk listesi
  ve erişim süresi geçerlidir. Liste `LocationShare.VisibleTo` (kullanıcı id'leri).
- **Yalnızca son konum** tutulur (`location_shares`), rota geçmişi yoktur. Paylaşım kapanınca ya da süresi dolunca
  konum silinir (`location-expiry` işi, 5 dakikada bir).
- **Yerler** (`places`): ad, emoji, nokta, 50–1000 m çevre (uygulamada 100/200/400). Ebeveynler ekler. Kimin
  varış/çıkışında bildirim gideceği (`WatchIds`) ve varış/çıkış anahtarları yer başına.
- Varış/çıkış: yeni konum bir yerin çemberine girince "Varış", çember + 50 m dışına çıkınca "Çıkış". 250 m'den kötü
  doğruluktaki konumlar pini taşır ama bildirim tetiklemez. Geç gelen eski konumlar yok sayılır.
- Bildirim (`PlaceArrived`/`PlaceLeft`, push + gelen kutusu) ebeveynlere ve o kişiyi görmesine izin verilen bakıcı ya
  da aile üyelerine gider, kişinin kendisine gitmez. Başlık: "🏫 Okul: Deniz vardı", gövde: saat.
- Varış/çıkış kayıtları (`place_visits`) 30 gün sonra `RetentionJob` ile silinir.
- Aileden ayrılan ya da silinen üyenin/çocuğun konumu ve kayıtları silinir; dışa aktarma (`/me/export`) kendi
  paylaşımını, ailenin yerlerini ve kendi varış/çıkışlarını içerir.
- Canlı güncelleme: `/hubs/chat` üzerinden `LocationChanged {familyId}`.

## API

| Yöntem | Yol | Kim |
| --- | --- | --- |
| GET | `/api/v1/families/{f}/locations` | herkes (görebildiği kadarı) |
| PUT | `.../locations/me` `{enabled, duration: Hour/Today/Always, visibleTo: [userId]}` | herkes |
| POST | `.../locations/me/position` `{latitude, longitude, accuracyMeters, batteryPercent, at}` → `{sharing}` | herkes |
| PUT | `.../children/{childId}/location` `{enabled, visibleTo}` | ebeveyn |
| POST/PUT/DELETE | `.../places`, `.../places/{placeId}` | ebeveyn |
| GET/POST | `/api/v1/child/location` (çocuk telefonu, `X-Hally-Child`) | çocuk cihazı |

## Harita anahtarı (Google Maps)

Haritayı Google Maps mobil SDK'sı çizer (mobil harita gösterimi ücretsiz). Adres araması kullanılmaz, yer haritada
iğneyle seçilir; ücretli API yok. Anahtar olmadan harita boş görünür, liste çalışır.

1. Google Cloud Console'da Firebase projesini (hally-11922) seç → **APIs & Services → Library**: "Maps SDK for Android"
   ve "Maps SDK for iOS"u etkinleştir.
2. **Credentials → Create credentials → API key**. Anahtarı kısıtla: Android uygulamaları (`app.hally` + imza SHA-1
   parmak izleri) ve iOS uygulamaları (`app.hally`), API'ler: yalnız iki Maps SDK.
3. Android: `mobile/android/local.properties` içine `MAPS_API_KEY=AIza...` (git'e girmez) ya da CI'da
   `HALLY_MAPS_API_KEY` ortam değişkeni.
4. iOS: `mobile/ios/Flutter/Secrets.xcconfig` içine `HALLY_MAPS_API_KEY = AIza...`; Codemagic'te `HALLY_MAPS_API_KEY`
   değişkeni.

## 2. aşama (sonra)

Uygulama kapalıyken paylaşım ve varış/çıkış bildirimi: Android'de arka plan konum izni + konum ön plan servisi ve
geofence, iOS'ta "Her zaman" izni ve bölge izleme. Play Console'da arka plan konum beyanı ve kısa tanıtım videosu,
App Store'da gerekçe metni gerekir. Konumum ekranındaki "Arka planda da paylaş" satırı şimdilik "Yakında" olarak durur.
