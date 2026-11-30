# Bakıcı ayrılırken

Bakıcı detayında **Ayrılık planla** (ebeveyn):

1. Son gün seçilir (bugün … 1 yıl). `AccessUntil` = son günün bitişi (aile saat dilimi), `Departing = true`.
   Son gün bakıcıdan istenecekler: son "Günü bitir" raporu (`AskHandoff`), "Bilmeniz gerekenler" notu (`AskNote`).
2. **Devir listesi**: bakıcının açık görevleri, haftalık okul nöbetleri ve bugünden sonraki tarih değişiklikleri.
   Her biri için kime devredileceği seçilir (ebeveyn, başka bakıcı, aile büyüğü) ya da boş bırakılır.
   Seçimler `caregiver_handovers` tablosunda durur; bakıcı son güne kadar işini yapmaya devam eder.
3. Son gün bakıcının Bugün ekranında veda kartı çıkar.
4. Erişim bitince saatlik `caregiver-expiry` işi bakıcıyı çıkarır (`AccountService.LeaveFamilyAsync`):
   devir uygulanır, kalan okul nöbetleri boşaltılır (geçmiş tarihli değişikliklerde isim yazı olarak kalır),
   bakıcı "Eski bakıcılar" listesine eklenir, diğer ebeveynlere `CaregiverLeft` bildirimi gider.

"Hemen çıkar" (DELETE `members/{userId}`) aynı temizliği hemen yapar; çıkaran ebeveyn bildirim almaz.
Okul nöbeti kimde olursa olsun (ebeveyn de) ayrılan kişinin nöbetleri artık boşaltılır.

| Yöntem | Yol | Kim |
| --- | --- | --- |
| GET | `/api/v1/families/{f}/members/{u}/handover` | Ebeveyn |
| PUT | `/api/v1/families/{f}/members/{u}/departure` `{ lastDay, askHandoff, askNote, items: [{ kind, id, toUserId }] }` | Ebeveyn |
| DELETE | `/api/v1/families/{f}/members/{u}/departure` | Ebeveyn (iptal; erişim süresiz olur) |
| GET / DELETE | `/api/v1/families/{f}/former-caregivers[/{id}]` | Ebeveyn |
| GET | `/api/v1/families/{f}/children/{c}/caregiver-notes` | Ebeveyn, çocuğun bakıcıları |
| PUT | `/api/v1/families/{f}/children/{c}/caregiver-notes/mine` `{ routines, watch, tips }` | Herkes (kendi notu) |
| DELETE | `/api/v1/families/{f}/children/{c}/caregiver-notes/{id}` | Yazan ya da ebeveyn |

- Notlar (her alan en fazla 500 karakter) aile ile kalır; yazan hesabını silerse isim ve kullanıcı bağı silinir.
  Not ekranı alerji ve ilaç bilgisinin sağlık kartında kalmasını hatırlatır.
- Eski bakıcı yeniden davetle katılınca listeden düşer. Aile büyükleri (`Kinship` dolu) listeye eklenmez.
- Birebir mesajlar ayrılınca silinir (KVKK); ayrılık ekranı ve "Hemen çıkar" onayı bunu önceden söyler.
