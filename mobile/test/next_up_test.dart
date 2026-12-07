import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/home/next_up.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe Yılmaz', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe Yılmaz', role: 'Owner'),
    FamilyMember(userId: 'u2', displayName: 'Mehmet Yılmaz', role: 'Parent'),
  ],
);

final _now = DateTime(2026, 12, 6, 16, 5);

class _Planning extends Fake implements PlanningRepository {
  final completed = <String>[];
  final assigned = <String, String?>{};

  @override
  Future<void> completeTask(String familyId, String taskId) async => completed.add(taskId);

  @override
  Future<void> reopenTask(String familyId, String taskId) async => completed.remove(taskId);

  @override
  Future<TaskItem> updateTask(String familyId, String taskId,
      {required String title, String? notes, DateTime? dueAt, required bool allDay, String? assigneeUserId, List<String> childIds = const []}) async {
    assigned[taskId] = assigneeUserId;
    return TaskItem(id: taskId, title: title, allDay: allDay, state: 'Open', assigneeUserId: assigneeUserId);
  }

  @override
  Future<TodayData> today(String familyId) async => const TodayData(overdue: [], dueToday: [], events: [], waiting: []);

  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async => const [];
}

Widget _app(ProviderContainer c, TodayData data) => UncontrolledProviderScope(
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
        home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [NextUpCard(familyId: 'f1', data: data, now: _now)])),
      ),
    );

void main() {
  test('next items: timed things in order, then late tasks, then all-day tasks; seen ones step aside', () {
    final d = TodayData(
      overdue: const [TaskItem(id: 'late', title: 'Form', allDay: true, state: 'Open')],
      dueToday: [
        TaskItem(id: 'shop', title: 'Market', dueAt: DateTime(2026, 12, 6, 18, 30), allDay: false, state: 'Open'),
        const TaskItem(id: 'bag', title: 'Çanta', allDay: true, state: 'Open'),
      ],
      events: [
        EventItem(id: 'old', title: 'Sabah', startsAt: DateTime(2026, 12, 6, 9), allDay: false),
        EventItem(id: 'swim', title: 'Yüzme', startsAt: DateTime(2026, 12, 6, 16, 30), allDay: false),
      ],
      waiting: const [],
    );
    expect(nextItems(d, _now).map((i) => i.id), ['event.swim', 'task.shop', 'task.late', 'task.bag']);
    expect(nextItems(d, _now, seen: {'event.swim'}).first.id, 'task.shop');
  });

  testWidgets('swiping the next task right completes it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _Planning();
    final c = ProviderContainer(overrides: [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => _family),
      planningRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(c.dispose);
    final data = TodayData(
      overdue: const [],
      dueToday: [TaskItem(id: 't1', title: 'Yüzme çantası', dueAt: DateTime(2026, 12, 6, 16, 30), allDay: false, state: 'Open', assigneeUserId: 'u1')],
      events: const [],
      waiting: const [],
    );
    await tester.pumpWidget(_app(c, data));
    await tester.pumpAndSettle();

    expect(find.text('Sıradaki'), findsOneWidget);
    expect(find.text('Yüzme çantası'), findsOneWidget);
    expect(find.text('Ayşe üstlendi'), findsOneWidget);

    await tester.drag(find.byKey(const ValueKey('nextUp.swipe.task.t1')), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(repo.completed, ['t1']);
  });

  testWidgets('"Devret" hands the task to another adult', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _Planning();
    final c = ProviderContainer(overrides: [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => _family),
      planningRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(c.dispose);
    final data = TodayData(
      overdue: const [TaskItem(id: 't9', title: 'Veli izin formu', allDay: true, state: 'Open', assigneeUserId: 'u1')],
      dueToday: const [],
      events: const [],
      waiting: const [],
    );
    await tester.pumpWidget(_app(c, data));
    await tester.pumpAndSettle();
    expect(find.text('Gecikti'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nextUp.handOff')));
    await tester.pumpAndSettle();
    expect(find.text('Kime devredelim?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('handOff.u2')));
    await tester.pumpAndSettle();
    expect(repo.assigned, {'t9': 'u2'});
    expect(find.text('Mehmet üstlendi'), findsOneWidget);
  });

  testWidgets('"Tamam" on an event puts it aside and brings up the next one', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(overrides: [
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => _family),
      planningRepositoryProvider.overrideWithValue(_Planning()),
    ]);
    addTearDown(c.dispose);
    final data = TodayData(
      overdue: const [],
      dueToday: const [TaskItem(id: 't2', title: 'Market', allDay: true, state: 'Open')],
      events: [EventItem(id: 'e1', title: 'Piyano', startsAt: DateTime(2026, 12, 6, 17), allDay: false)],
      waiting: const [],
    );
    await tester.pumpWidget(_app(c, data));
    await tester.pumpAndSettle();
    expect(find.text('Piyano'), findsOneWidget);
    // An event without children has no driver to pick, so there is nothing to hand off.
    expect(find.byKey(const Key('nextUp.handOff')), findsNothing);

    await tester.tap(find.byKey(const Key('nextUp.done')));
    await tester.pumpAndSettle();
    expect(find.text('Piyano'), findsNothing);
    expect(find.text('Market'), findsOneWidget);
  });
}
