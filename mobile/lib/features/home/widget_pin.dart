import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:home_widget/home_widget.dart';

import 'widget_privacy.dart';

/// The home screen widgets Hally has (Android providers + iPhone WidgetKit kinds). The "Hally'ye söyle" microphone
/// is part of [today], so it is not offered on its own.
enum HallyHomeWidget {
  today(androidProvider: 'app.hally.hally.TodayWidgetProvider', iosKind: 'TodayWidget'),
  now(androidProvider: 'app.hally.hally.NowWidgetProvider', iosKind: 'NowWidget');

  const HallyHomeWidget({required this.androidProvider, required this.iosKind});

  final String androidProvider;
  final String iosKind;

  /// Android reports the provider's short class name (".TodayWidgetProvider" or the full one), iPhone the kind.
  bool matches(HomeWidgetInfo info) =>
      info.iOSKind == iosKind || (info.androidClassName?.endsWith(androidProvider.split('.').last) ?? false);
}

/// How this phone adds a widget: Android launchers that support it show their own "Ana ekrana eklensin mi?" dialog
/// ([pin]); iPhone and other launchers only by hand ([guide]); web/desktop have no widgets ([none]).
enum WidgetAddMode { pin, guideAndroid, guideIos, none }

abstract interface class WidgetPinService {
  Future<WidgetAddMode> mode();

  /// How many of each Hally widget are on the home (or lock) screen now.
  Future<Map<HallyHomeWidget, int>> installed();
  Future<void> pin(HallyHomeWidget widget);
}

class HomeWidgetPinService implements WidgetPinService {
  @override
  Future<WidgetAddMode> mode() async {
    if (kIsWeb) return WidgetAddMode.none;
    if (Platform.isIOS) return WidgetAddMode.guideIos;
    if (!Platform.isAndroid) return WidgetAddMode.none;
    try {
      return await HomeWidget.isRequestPinWidgetSupported() == true ? WidgetAddMode.pin : WidgetAddMode.guideAndroid;
    } catch (_) {
      return WidgetAddMode.guideAndroid;
    }
  }

  @override
  Future<Map<HallyHomeWidget, int>> installed() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return {};
    try {
      final infos = await HomeWidget.getInstalledWidgets();
      return {for (final w in HallyHomeWidget.values) w: infos.where(w.matches).length};
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> pin(HallyHomeWidget widget) => HomeWidget.requestPinWidget(qualifiedAndroidName: widget.androidProvider);
}

final widgetPinServiceProvider = Provider<WidgetPinService>((ref) => HomeWidgetPinService());

final widgetAddModeProvider = FutureProvider<WidgetAddMode>((ref) => ref.watch(widgetPinServiceProvider).mode());

/// Which Hally widgets are on this phone's home (or lock) screen now. Invalidated after an add attempt.
final installedWidgetsProvider = FutureProvider<Set<HallyHomeWidget>>((ref) async => {
      for (final e in (await ref.watch(widgetPinServiceProvider).installed()).entries)
        if (e.value > 0) e.key
    });

/// Today's one-time "Bugünün listesi ana ekranda dursun" card: gone for good once closed. Per phone, like the
/// widgets themselves.
class WidgetHintController extends Notifier<bool> {
  static const _key = 'hally.widget.hintClosed';

  FlutterSecureStorage get _storage => ref.read(widgetPrivacyStorageProvider);

  /// true = closed. Starts closed until the stored answer is read, so the card never flashes for someone who
  /// already closed it.
  @override
  bool build() {
    _load();
    return true;
  }

  Future<void> _load() async {
    try {
      state = await _storage.read(key: _key) == '1';
    } catch (_) {
      // Unreadable: keep it hidden rather than nag.
    }
  }

  Future<void> close() async {
    state = true;
    try {
      await _storage.write(key: _key, value: '1');
    } catch (_) {}
  }
}

final widgetHintClosedProvider = NotifierProvider<WidgetHintController, bool>(WidgetHintController.new);

/// Asks the launcher to pin [widget], then, when the app comes back from the system dialog, reads the home screen
/// again. Returns true when the widget was added (one more of it than before).
Future<bool> pinAndConfirm(WidgetRef ref, HallyHomeWidget widget) async {
  final service = ref.read(widgetPinServiceProvider);
  Future<int> count() async => (await service.installed())[widget] ?? 0;

  final before = await count();
  final back = Completer<void>();
  final listener = AppLifecycleListener(onResume: () {
    if (!back.isCompleted) back.complete();
  });
  try {
    await service.pin(widget);
    // The dialog pauses Hally; the launcher may need a moment after "Ekle" before it lists the widget.
    await back.future.timeout(const Duration(minutes: 2), onTimeout: () {});
    await Future<void>.delayed(const Duration(milliseconds: 600));
  } finally {
    listener.dispose();
  }
  ref.invalidate(installedWidgetsProvider);
  return await count() > before;
}
