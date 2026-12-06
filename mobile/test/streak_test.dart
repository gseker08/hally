import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/sharing/story_card.dart';
import 'package:hally/features/streak/streak.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Repo implements StreakRepository {
  _Repo(this.streak);
  FamilyStreak streak;
  @override
  Future<FamilyStreak> get(String familyId) async => streak;
}

class _Store implements CelebrationStore {
  final seenSet = <int>{};
  @override
  Future<bool> seen(String familyId, int milestone) async => seenSet.contains(milestone);
  @override
  Future<void> markSeen(String familyId, int milestone) async => seenSet.add(milestone);
}

Widget _app(ProviderContainer c, Widget child) => UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: child)),
      ),
    );

ProviderContainer _container(_Repo repo, [_Store? store]) => ProviderContainer(overrides: [
      streakRepositoryProvider.overrideWithValue(repo),
      todayProvider.overrideWith((ref, id) async => const TodayData(overdue: [], dueToday: [], events: [], waiting: [])),
      celebrationStoreProvider.overrideWithValue(store ?? _Store()),
    ]);

void main() {
  testWidgets('streak pill: hidden under two days, explains the streak when tapped', (tester) async {
    final repo = _Repo(const FamilyStreak(days: 1, todayDone: true, restUsedThisWeek: false));
    final c = _container(repo);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const StreakPill(familyId: 'f1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.streak')), findsNothing);

    repo.streak = const FamilyStreak(days: 12, todayDone: false, restUsedThisWeek: true);
    c.invalidate(streakProvider('f1'));
    await tester.pumpAndSettle();
    expect(find.text('12 gün'), findsOneWidget);
    await tester.tap(find.byKey(const Key('today.streak')));
    await tester.pumpAndSettle();
    expect(find.text('Aile serisi: 12 gün'), findsOneWidget);
    expect(find.text('Bugün bir iş bitince seri 13 gün olur.'), findsOneWidget);
    expect(find.textContaining('mola hakkı kullanıldı'), findsOneWidget);
  });

  testWidgets('a milestone is celebrated once on this phone', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = _Store();
    final c = _container(_Repo(const FamilyStreak(days: 7, todayDone: true, restUsedThisWeek: false, milestone: 7)), store);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(c, const StreakCelebrationListener(familyId: 'f1')));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('7 gün aile serisi!'), findsOneWidget);
    await tester.tap(find.byKey(const Key('streak.close')));
    await tester.pumpAndSettle();
    expect(store.seenSet, {7});

    c.invalidate(streakProvider('f1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const Key('streak.celebration')), findsNothing);
  });

  testWidgets('the story card carries the streak badge', (tester) async {
    final c = _container(_Repo(const FamilyStreak(days: 0, todayDone: false, restUsedThisWeek: false)));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(
        c,
        FittedBox(
          child: WeeklyStoryCard(
            summary: WeeklySummary(
                weekStart: DateTime(2026, 11, 30), weekEnd: DateTime(2026, 12, 6), tasksCompleted: 27, eventsCount: 2, aiApproved: 0, helperCompleted: 0,
                adults: const [], children: const []),
            familyName: 'Yılmaz',
            streakDays: 12,
          ),
        )));
    await tester.pumpAndSettle();
    expect(find.text('12 gün aile serisi!'), findsOneWidget);
  });
}
