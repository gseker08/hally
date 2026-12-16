import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/home/today_screen.dart';
import 'package:hally/features/home/widget_pin.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/tips/tips.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ömer', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _Tips implements TipsRepository {
  final dismissed = <String>[];
  @override
  Future<List<Tip>> list(String familyId) async => [
        if (!dismissed.contains('exam:1'))
          const Tip(key: 'exam:1', kind: 'ExamStudy', emoji: '📚', text: 'Öykü yarın sınava giriyor.', actionLabel: 'Çalışmayı başlat', action: 'route', route: '/x'),
      ];
  @override
  Future<void> dismiss(String familyId, String key, {required bool forever}) async => dismissed.add(key);
  @override
  Future<void> screenLimit(String familyId, String childId, int minutes, DateTime? restoreOn) async {}
  @override
  Future<void> bedtimeEarlier(String familyId, String childId, int minutes) async {}
  @override
  Future<TipSettings> settings(String familyId) async => throw UnimplementedError();
  @override
  Future<TipSettings> saveSettings(String familyId, {required bool enabled, required String reportDay, String? reportTime}) => settings(familyId);
  @override
  Future<TipSettings> restoreHidden(String familyId) => settings(familyId);
}

class _Pins implements WidgetPinService {
  @override
  Future<WidgetAddMode> mode() async => WidgetAddMode.pin;
  @override
  Future<Map<HallyHomeWidget, int>> installed() async => {};
  @override
  Future<void> pin(HallyHomeWidget widget) async {}
}

Future<void> _frames(WidgetTester tester, [int n = 15]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('Today on Android: pulling down never leaves the page hanging, then the X buttons close their cards', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterSecureStorage.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(392, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tips = _Tips();
    final c = ProviderContainer(overrides: [
      meProvider.overrideWith((ref) async => _me),
      todayProvider.overrideWith((ref, id) async => const TodayData(overdue: [], dueToday: [], events: [], waiting: [])),
      tipsRepositoryProvider.overrideWithValue(tips),
      widgetPinServiceProvider.overrideWithValue(_Pins()),
    ]);
    addTearDown(c.dispose);
    final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => const TodayScreen())]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp.router(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    ));
    await _frames(tester);
    expect(find.byKey(const Key('today.tip')), findsOneWidget);

    // A slow pull down, held: the list stays at the top (no bounce out of range) so nothing has to spring back.
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('today.greeting'))));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 50));
      expect(position.pixels, 0);
    }
    await gesture.up();
    await _frames(tester, 30);
    expect(position.pixels, 0);
    expect(position.outOfRange, isFalse);

    await tester.tap(find.byKey(const Key('tip.dismiss.ExamStudy')));
    await _frames(tester, 5);
    expect(find.byKey(const Key('today.tip')), findsNothing);
    expect(tips.dismissed, ['exam:1']);

    await tester.ensureVisible(find.byKey(const Key('today.widgetHint.close')));
    await _frames(tester, 5);
    await tester.tap(find.byKey(const Key('today.widgetHint.close')));
    await _frames(tester, 5);
    expect(find.byKey(const Key('today.widgetHint')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    debugDefaultTargetPlatformOverride = null;
  });
}
