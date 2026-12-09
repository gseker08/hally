# Calls (görüntülü ve sesli görüşme)

Voice and video calls inside a family, 1:1 or a whole-family call (up to 8 people). Media runs through our own
[LiveKit](https://livekit.io) server (open source SFU) next to the API, so audio and video never go to a third party.
Calls are never recorded. Media is encrypted in transit (DTLS-SRTP); the SFU itself can see the media, so this is not
end-to-end encryption.

## Who can call whom

| Caller | Can call |
| --- | --- |
| Parent | Everyone in the family; starts family calls |
| Caregiver | Parents; children's phones only if the parents turn on "Bakıcı çocukla görüntülü konuşabilsin" (and only children in their scope). Stops when their access ends. |
| Family member (a caregiver with a kinship: grandparent, aunt, uncle...) | Parents and the children in their scope, no setting needed. Cannot start family calls. |
| Child's phone (child mode) | Its parents and the family members who see it. It is called by them (and allowed caregivers). |

- A family call rings the other parents, family members and the children's paired phones; hired caregivers are not invited.
- Children's phones do not ring 22:00–07:00 family time unless the parents turn quiet hours off (`call-settings`).
- A child needs a paired phone (child mode) to be called.

## API

Adults, under `/api/v1/families/{familyId}`:

- `GET calls/contacts`: who the caller can call. `to` is `family`, a user id, or `child:{childId}`; `reason: quiet_hours` when a child cannot be rung now.
- `POST calls {to, video}` → 201 `CallJoinDto` `{call, url, token, room, identity}`. The app joins the LiveKit room at `url` with `token`.
- `POST calls/{id}/accept` → `CallJoinDto`; `POST calls/{id}/decline`; `POST calls/{id}/leave`.
- `GET calls/open`: calls ringing for the caller or that they are in (app resume).
- `GET calls?with=family|{userId}|child:{childId}`: history for the call cards in a chat.
- `GET|PUT call-settings {caregiverCanCallChildren, childQuietHours}` (PUT parents only).

Child's phone (`X-Hally-Child`): `GET /api/v1/child/calls/contacts`, `POST /api/v1/child/calls {to: parentUserId, video}`,
`.../open`, `.../{id}`, `.../{id}/accept|decline|leave`, and `PUT /api/v1/child/push-token {token}` so calls can ring it.

Statuses: `Ringing` → `Active` (someone answered) → `Ended`; `Missed` (nobody answered in 45 s, or the caller hung up
first); `Declined`. A direct call ends when either side leaves; a family call when the last person leaves.

Signals:

- Live channel (`/hubs/chat`): `CallChanged {familyId, call}` to every adult in the call on each change.
- Push `CallIncoming` (Android: data message, the app shows a full-screen incoming call; iPhone with a VoIP token: a
  VoIP push straight to Apple instead, see below; older iPhone apps: normal alert), `CallEnded` (silent, stops
  ringing), `CallMissed` (missed call notification; on iPhone also `content-available`, so CallKit stops ringing).
- LiveKit webhook `POST /api/v1/livekit/webhook` (signed with the API secret): `participant_left` and `room_finished`
  end calls that no app hung up. A minutely job (`call-sweep`) turns calls that rang too long into missed calls.

## Server setup (production)

1. DNS: add an A record `rtc` → the server IP (e.g. `rtc.lusnikaapps.com`).
2. Server provider's firewall (Natro panel): allow **7881/tcp** and **7882/udp** in addition to 22/80/443.
3. In `deploy/.env`:

   ```
   COMPOSE_PROFILES=calls
   RTC_DOMAIN=rtc.lusnikaapps.com
   LIVEKIT_URL=wss://rtc.lusnikaapps.com
   LIVEKIT_API_KEY=hally
   LIVEKIT_API_SECRET=<openssl rand -hex 32>
   ```

4. `git pull && docker compose -f docker-compose.prod.yml up -d --build`. Check `https://rtc.lusnikaapps.com` answers `OK`.

Sizing: a CX22 (2 vCPU) carries roughly 10–15 simultaneous small family calls. Watch CPU in the server provider's panel.

## Development

`docker compose up` also starts LiveKit with dev keys on ports 7880–7882. The API tells the app `ws://10.0.2.2:7880`
(Android emulator). For a real phone on Wi-Fi set `LIVEKIT_URL=ws://<PC LAN IP>:7880` and `LIVEKIT_NODE_IP=<PC LAN IP>`
in `.env`. Without LiveKit settings the API answers 503 `call.unavailable`.

## App

- `lib/features/calls/`: `CallController` (one call at a time: ringing, connecting, in the room, ended), `CallOverlay`
  (MaterialApp.builder, covers every screen during a call), the call screens, call cards in chats, child mode "Ara"
  tab (also on the lock page), "Kim kimi arayabilir" (Profil → Görüşmeler, parents).
- Media: `livekit_client` pinned below 2.14 (2.14 downloads a Rust library at build time).
- Ringing: live channel `CallChanged`, `GET calls/open` when the app comes to the front, and the child's phone polls
  every 4 s while open. With the app closed, Android draws a full-screen ringing notification (Reddet / Kabul et);
  iPhone rings on its own call screen (CallKit), see below.

## iPhone: CallKit + VoIP push

- `ios/Runner/CallKitBridge.swift` registers for PushKit VoIP pushes and shows each one as a CallKit call (lock
  screen, Focus rules, Kabul et / Reddet like a phone call). iOS requires every VoIP push to show a call, so only
  ringing calls go this way; "ended" and "missed" use the normal push.
- The app sends the VoIP token with its device registration: `PUT /api/v1/me/devices {platform: "ios", token, voipToken}`
  and, on a child's or Kolay mod phone, `PUT /api/v1/child/push-token {token, voipToken}` (columns `voip_token`).
- The server sends VoIP pushes itself over APNs HTTP/2 (`VoipPush.cs`, topic `app.hally.voip`, push type `voip`,
  expires after 45 s), signed with the APNs auth key (.p8) that Firebase already uses. Settings: `APNS_KEY_ID`,
  `APNS_TEAM_ID`, `APNS_PRIVATE_KEY` (base64 of the .p8 on one line) in `deploy/.env`. Empty = iPhones get the
  normal alert as before (rings only while Hally is open).
- Hally closed: iOS starts it in the background without the Flutter screen. Reddet runs in the background engine
  (`hally://call/decline`); after Kabul et the call is joined as soon as Hally opens (the Hally button on the call
  screen); nobody opens it within 60 s → the call is declined. Hally running (also in the background): Kabul et
  joins at once; a call answered on the call screen stays there until it ends.
- Dart side: `lib/features/calls/callkit.dart` (`IosCallKit`), wired into `CallController`.

## Çocuklarla ve bakıcıyla iletişim (mesaj + arama)

- Kim kime ulaşır tek kuralda: `Family.MayReachChild`. Ebeveynler her zaman; aile üyesi (kinship) kapsamındaki çocuklar;
  bakıcı kapsamındaki çocuklar yalnızca `CaregiverCanCallChildren` açıkken. Kural iki yönlü: çocuğun telefonu da aynı kişileri arar ve onlara yazar.
- Yetişkin tarafı: `GET /api/v1/families/{id}/chats` listesinde her ulaşılabilir çocuk için `kind=Child`, `key=child:{childId}`, `paired` alanıyla bir sohbet.
  Mesaj, fotoğraf, okundu uçları aynı (`/chats/child:{childId}/...`).
- Çocuk tarafı: `GET/POST /api/v1/child/chats/{userId}/messages`, `/photos`, `/messages/{id}/photo`, `/read` (X-Hally-Child). Çocuk mesaj silemez.
- Veri: `MessageThread.Kind=Child` (`UserA` yetişkin, `ChildId` çocuk, `ChildReadAt`), `FamilyMessage.SenderChildId` (çocuğun mesajında `SenderUserId` boş).
- Push: çocuğa `kind=ChildMessage` + `chatKey={userId}` (gece sessiz saatlerinde gönderilmez); yetişkine `kind=Message` + `chatKey=child:{childId}`.
