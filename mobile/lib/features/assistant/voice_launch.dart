import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:quick_actions/quick_actions.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/locale/app_language.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../router.dart';

/// The app icon shortcuts (long press on the icon). "Hally'ye söyle" opens the assistant already listening.
const voiceShortcutType = 'hally.voice';
const captureShortcutType = 'hally.capture';
const shoppingShortcutType = 'hally.shopping';
const todayShortcutType = 'hally.today';

/// Where a shortcut goes. Bugün replaces the stack (it is a tab); the rest open on top of it.
({String route, bool replace})? shortcutTarget(String type) => switch (type) {
      voiceShortcutType => (route: '/assistant?voice=1', replace: false),
      captureShortcutType => (route: '/capture?mode=photo', replace: false),
      shoppingShortcutType => (route: '/shopping', replace: false),
      todayShortcutType => (route: '/today', replace: true),
      _ => null,
    };

/// Parents get all four. A caregiver cannot use the assistant or capture, so only Alışveriş and Bugün.
List<ShortcutItem> shortcutItemsFor(AppLocalizations l10n, {required bool caregiver}) => [
      if (!caregiver) ShortcutItem(type: captureShortcutType, localizedTitle: l10n.appShortcutCapture, icon: 'ic_shortcut_camera'),
      if (!caregiver) ShortcutItem(type: voiceShortcutType, localizedTitle: l10n.voiceShortcut, icon: 'ic_shortcut_mic'),
      ShortcutItem(type: shoppingShortcutType, localizedTitle: l10n.appShortcutShopping, icon: 'ic_shortcut_cart'),
      ShortcutItem(type: todayShortcutType, localizedTitle: l10n.appShortcutToday, icon: 'ic_shortcut_today'),
    ];

/// The microphone on the Android "Bugün" widget opens the app with this link.
bool isVoiceLaunchUri(Uri? uri) => uri != null && uri.scheme == 'hally' && uri.host == 'voice';

/// Ways in from outside the app: the app icon shortcuts and the widget's microphone. Waits for sign-in (cold start
/// lands on the welcome screen when signed out, and the shortcut is dropped there), then opens the target. A
/// paired child's phone is sent back to child mode by the router's redirect. A no-op off the phone.
final voiceLaunchProvider = Provider<void>((ref) {
  if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;

  const actions = QuickActions();
  Future<void> setItems() async {
    final language = ref.read(languageProvider);
    final l10n = lookupAppLocalizations(language.locale ?? resolveDeviceLocale(ref.read(deviceLocaleProvider)));
    final caregiver = ref.read(meProvider).valueOrNull?.primaryFamily?.isCaregiver ?? false;
    await actions.setShortcutItems(shortcutItemsFor(l10n, caregiver: caregiver));
  }

  Future<void> setItemsSafely() => setItems().catchError((Object e) => debugPrint('quick actions: $e'));

  String? pending;
  void tryOpen() {
    final target = pending == null ? null : shortcutTarget(pending!);
    final me = ref.read(meProvider);
    if (target == null) return;
    if (me.hasValue && me.value == null) {
      pending = null; // Signed out: the welcome screen stays, nothing to open.
      return;
    }
    final family = me.valueOrNull?.primaryFamily;
    if (family == null) return;
    pending = null;
    if (family.isCaregiver && (target.route.startsWith('/assistant') || target.route.startsWith('/capture'))) return;
    // Let the router settle on its first screen after sign-in so the push lands on top of it.
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      final router = ref.read(routerProvider);
      target.replace ? router.go(target.route) : router.push(target.route);
    });
  }

  void request([String type = voiceShortcutType]) {
    pending = type;
    tryOpen();
  }

  ref.listen(meProvider, (_, __) {
    tryOpen();
    unawaited(setItemsSafely());
  });

  unawaited(() async {
    try {
      await actions.initialize((type) {
        if (shortcutTarget(type) != null) request(type);
      });
      await setItems();
    } catch (e) {
      debugPrint('quick actions: $e');
    }
  }());
  ref.listen(languageProvider, (_, __) => unawaited(setItemsSafely()));

  if (Platform.isAndroid) {
    unawaited(HomeWidget.initiallyLaunchedFromHomeWidget().then((uri) {
      if (isVoiceLaunchUri(uri)) request();
    }).catchError((Object e) => debugPrint('widget launch: $e')));
    final sub = HomeWidget.widgetClicked.listen((uri) {
      if (isVoiceLaunchUri(uri)) request();
    });
    ref.onDispose(sub.cancel);
  }
});
