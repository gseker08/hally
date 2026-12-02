# Aile albümü (family album)

One shared gallery of the family's chat photos.

- **Data:** `AlbumPhoto` points at a photo message (`MessageId`, unique). There is no second copy: the album serves the message's encrypted photo. Extra fields are `Favorite` (shared by the family), `ChildIds` (who is in the photo, "Etiketle"), `Removed` ("Albümden çıkar") and `AddedByUserId`.
- **What goes in:**
  - Family-chat photos are added on their own. `GET /album` adds any that are missing.
  - A direct-chat photo goes in only when someone in that chat long-presses it and taps "Albüme ekle" (`POST /album {messageId}`). From then on everyone who sees the album sees it, but "Sohbette gör" only appears for the two people in that chat (`chatKey` is null for everyone else).
- **What goes out:**
  - "Albümden çıkar" (`DELETE /album/{id}`) sets `Removed`. The chat message stays, and the photo is not added back. A parent, the sender, or whoever added the photo can do it (`canRemove`).
  - Deleting the chat message removes the album row by cascade. Senders can now delete their own messages for everyone: `DELETE /chats/{key}/messages/{id}`, which also deletes the stored photo and sends the realtime `MessageDeleted` event. The album row also goes when its chat goes, for example a direct chat after someone leaves the family, or when the account or family is deleted.
- **Who sees it:** everyone in the family chat: parents, caregivers and relatives ("Aile üyesi"). Anyone may favourite or tag a photo. There is no child-phone endpoint, and child mode never shows it.
- **API:** `GET /families/{f}/album`, `POST /album`, `PUT /album/{id} {favorite?, childIds?}`, `DELETE /album/{id}`, and `GET /album/{id}/photo` (decrypted, `private, immutable`).
- **App:**
  - `/album` opens from Ailem → Aile albümü or from the album icon on Mesajlar. Caregivers and relatives reach it from Mesajlar.
  - The album is grouped by month with a count. It has chips for Hepsi, each child and ⭐ Favoriler.
  - The photo page has a favourite star, the caption with sender, source and tagged children, and the actions İndir (share sheet, where the phone offers "save"), Etiketle, Sohbette gör and Albümden çıkar.
  - Long-pressing a chat message offers "Albüme ekle" (direct-chat photos) and "Mesajı herkesten sil" (own messages).
