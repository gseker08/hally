import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/token_storage.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../child_mode/child_mode_repository.dart';
import '../notifications/device_notifications.dart';
import 'calls_repository.dart';

const declineCallAction = 'call.decline';
const acceptCallAction = 'call.open';

/// "Kabul et" was tapped on the ringing notification: the call to join as soon as the app has it on screen
/// (the app may still be starting), and the controller's hook for when it already does.
String? callToAcceptOnOpen;
void Function()? onCallAcceptRequested;

/// Android: FLAG_INSISTENT, the ringtone repeats until the notification goes away.
const _insistent = 4;

/// Call pushes while the app is in the background or closed (Android draws them; iPhone shows the server's alert).
/// `CallIncoming` rings with a full-screen notification for up to 45 s; `CallEnded` takes it away. Returns true when
/// it was a call push.
Future<bool> handleCallPush(Map<String, dynamic> data, AppLocalizations l10n) async {
  final kind = data['kind'];
  final familyId = data['familyId'];
  final callId = data['callId'];
  if (kind is! String || !kind.startsWith('Call') || familyId is! String || callId is! String) return false;
  if (kIsWeb || !Platform.isAndroid) return true;
  final plugin = FlutterLocalNotificationsPlugin();
  final target = NotificationTarget(type: 'call', familyId: familyId, id: callId);
  final id = notificationIdFor('call', callId);
  switch (kind) {
    case 'CallIncoming':
      final video = data['video'] == '1';
      await plugin.show(
        id: id,
        title: '${data['title'] ?? data['callerName'] ?? ''}',
        body: '${data['body'] ?? (video ? l10n.callVideo : l10n.callVoice)}',
        payload: target.toPayload(),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            // A new id: Android keeps a channel's sound from its first creation, and "calls" was made without
            // the ringtone (it played the short notification sound).
            'call_ringing',
            l10n.callChannel,
            channelDescription: l10n.callChannelDescription,
            icon: notificationIcon,
            color: HallyColors.cherry,
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.call,
            fullScreenIntent: true,
            ongoing: true,
            autoCancel: true,
            visibility: NotificationVisibility.public,
            audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
            playSound: true,
            sound: const UriAndroidNotificationSound('content://settings/system/ringtone'),
            enableVibration: true,
            additionalFlags: Int32List.fromList([_insistent]),
            timeoutAfter: CallInfo.ringFor.inMilliseconds,
            actions: [
              AndroidNotificationAction(declineCallAction, l10n.callDecline, cancelNotification: true),
              AndroidNotificationAction(acceptCallAction, l10n.callAccept, showsUserInterface: true, cancelNotification: true),
            ],
          ),
        ),
      );
    case 'CallEnded':
    case 'CallMissed':
      await plugin.cancel(id: id);
  }
  return true;
}

/// "Reddet" on the ringing notification, with the app closed: tells the server (as the adult signed in on this
/// phone, or as the child's phone in child mode).
Future<void> declineCallFromNotification(NotificationTarget target) async {
  try {
    final child = await SecureChildSessionStorage().read();
    if (child != null) {
      await ChildCallsApi(SecureChildSessionStorage()).decline(target.id);
    } else {
      await FamilyCallsApi(ApiClient(KeepSessionTokens(SecureTokenStorage())), target.familyId).decline(target.id);
    }
  } catch (e) {
    debugPrint('call: decline from notification failed ($e)');
  }
}
