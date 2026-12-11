import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/design/app_theme_mode.dart';
import 'core/design/theme.dart';
import 'core/auth/auth_repository.dart';
import 'core/locale/app_language.dart';
import 'core/session/app_session.dart';
import 'features/assistant/voice_launch.dart';
import 'features/billing/billing_repository.dart';
import 'features/calls/call_screen.dart';
import 'features/calls/call_sounds.dart';
import 'features/home/now_widget.dart';
import 'features/home/today_widget.dart';
import 'features/notifications/device_notifications.dart';
import 'features/notifications/push.dart';
import 'l10n/gen/app_localizations.dart';
import 'router.dart';

class HallyApp extends ConsumerWidget {
  const HallyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Registers this device for push once someone is signed in (a no-op until Firebase is set up).
    ref.watch(pushControllerProvider);
    // Keeps the Android home screen "Today" widget up to date (a no-op elsewhere).
    ref.watch(todayWidgetSyncProvider);
    // Ongoing lock screen / status bar notification while a timer this user started runs (Android).
    ref.watch(deviceNotificationsSyncProvider);
    // Home screen "Şu an" widget with the family's running timers (Android).
    ref.watch(nowWidgetSyncProvider);
    // Store purchases that finish in the background (a pending payment that cleared) reach the server.
    ref.watch(storePurchaseSyncProvider);
    // "Hally'ye söyle" from the app icon shortcut or the widget's microphone.
    ref.watch(voiceLaunchProvider);
    // The ringtone while a call rings here, the ring-back tone while this phone calls someone.
    ref.watch(callSoundsProvider);
    // A different person (or nobody) is signed in now: start over so nothing of the previous session is shown.
    ref.listen(meProvider, (previous, next) {
      if (!next.hasValue) return;
      if (AppSession.needsRestart(previous?.valueOrNull?.id, next.value?.id)) {
        WidgetsBinding.instance.addPostFrameCallback((_) => AppSession.restart());
      }
    });
    return MaterialApp.router(
      scaffoldMessengerKey: hallyMessengerKey,
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: buildHallyTheme(Brightness.light),
      darkTheme: buildHallyTheme(Brightness.dark),
      // Follows the phone unless the user picked Light or Dark in Profile > Görünüm.
      themeMode: ref.watch(themeChoiceProvider).mode,
      routerConfig: ref.watch(routerProvider),
      // Incoming and running calls cover every screen.
      builder: (context, child) => CallOverlay(child: child ?? const SizedBox.shrink()),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      // null follows the device. The language can be changed in Family > Language.
      locale: ref.watch(languageProvider).locale,
      // Turkish is the default for unsupported device languages (Türkiye is the launch market).
      localeResolutionCallback: (device, supported) => resolveDeviceLocale(device),
    );
  }
}
