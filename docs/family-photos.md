# Family and member photos

- **Family photo**: `PUT/DELETE /api/v1/families/{f}/photo` (parents only), `GET` for every member (caregivers too).
  `FamilyDto.photoUrl` carries `?v=` so cached copies never go stale.
- **Own photo**: every adult (parent, caregiver, relative) sets their own photo per family with
  `PUT/DELETE /api/v1/families/{f}/members/me/photo`; anyone in the family reads it at
  `GET /api/v1/families/{f}/members/{userId}/photo`. `MemberDto.photoUrl` points there.
- **Invitation**: `InvitationPreviewDto.photoUrl` (`/api/v1/invitations/{token}/photo`) shows the family photo to the
  invited person only while the invitation is pending (anonymous, the token is the secret, 5 minute cache).
- Stored encrypted in the document store like child and chat photos (JPEG, PNG, WebP, HEIC, up to 5 MB; the app sends a
  384 px circle crop). A member's photo is deleted when they leave; all photos go when the family is deleted.
- App: `lib/features/family/family_photos.dart` (`FamilyPhoto`, `MemberAvatar`, `changeFamilyPhoto`, `changeMyPhoto`).
  Shown on the Family hero, member rows, Profile (+ the top-right profile button), "Ailem bugün", chats and the chat
  header, the join screen and the assignee chips.
