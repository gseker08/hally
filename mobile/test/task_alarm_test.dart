import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/device_notifications.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/planning/task_alarm_screen.dart';
import 'package:hally/features/planning/task_alarms.dart';
import 'package:hally/features/planning/tasks_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

final _l10n = lookupAppLocalizations(const Locale('tr'));

class _FakeAlarms implements TaskAlarms {
  _FakeAlarms({this.onTime = true});

  bool onTime;
  var asked = 0;
  final alarms = <String, DateTime>{};
  final titles = <String, String>{};
  final cancelled = <String>[];

  @override
  Future<bool> canRingOnTime() async => onTime;

  @override
  Future<bool> askToRingOnTime() async {
    asked++;
    return onTime = true;
  }

  @override
  Future<bool> set({required String familyId, required String taskId, required String title, required DateTime at, required AppLocalizations l10n}) async {
    if (!at.isAfter(DateTime.now())) return false;
    alarms[taskId] = at;
    titles[taskId] = title;
    return true;
  }

  @override
  Future<void> cancel(String taskId) async {
    cancelled.add(taskId);
    alarms.remove(taskId);
  }

  @override
  Future<Map<String, DateTime>> pending() async => Map.of(alarms);
}

class _FakePlanning implements PlanningRepository {
  final open = <TaskItem>[];
  final completed = <String>[];

  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async => state == 'Open' ? List.of(open) : const [];

  @override
  Future<TaskItem> createTask(String familyId,
      {required String title, DateTime? dueDate, bool allDay = true, List<String> childIds = const [], String? assigneeUserId}) async {
    final t = TaskItem(id: 'n${open.length}', title: title, allDay: dueDate != null && allDay, dueAt: dueDate, state: 'Open', childIds: childIds);
    open.add(t);
    return t;
  }

  @override
  Future<void> completeTask(String familyId, String taskId) async {
    completed.add(taskId);
    open.removeWhere((t) => t.id == taskId);
  }

  @override
  Future<void> cancelTask(String familyId, String taskId) async => open.removeWhere((t) => t.id == taskId);

  @override
  Future<TaskItem> updateTask(String familyId, String taskId,
      {required String title, String? notes, DateTime? dueAt, required bool allDay, String? assigneeUserId, List<String> childIds = const []}) async {
    final t = TaskItem(id: taskId, title: title, dueAt: dueAt, allDay: allDay, state: 'Open');
    open[open.indexWhere((x) => x.id == taskId)] = t;
    return t;
  }

  @override
  Future<TodayData> today(String familyId) async => const TodayData(overdue: [], dueToday: [], events: [], waiting: []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget child, List<Override> overrides, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [])),
        ...overrides,
      ],
      child: RepaintBoundary(
        key: const Key('shot'),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: buildHallyTheme(brightness),
          locale: const Locale('tr'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: GoRouter(routes: [
            GoRoute(path: '/', builder: (_, __) => child),
            GoRoute(path: '/today', builder: (_, __) => const Scaffold(body: Text('today'))),
          ]),
        ),
      ),
    );

void _bigScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// With SHOTS=dir, saves a PNG of the screen for review.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  if (Platform.environment['SHOTS'] == null) return;
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  await family('Figtree', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf'
  ]);
  await family('Hally Lira', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf'
  ]);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('screens render (${b.name})', (tester) async {
      _bigScreen(tester);
      final alarms = _FakeAlarms(onTime: false);
      await tester.pumpWidget(_app(
          const TasksScreen(), [planningRepositoryProvider.overrideWithValue(_FakePlanning()), taskAlarmsProvider.overrideWithValue(alarms)],
          brightness: b));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tasks.add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('task.title')), 'Ödev kontrolü');
      await tester.pumpAndSettle();
      await _shot(tester, '1-gorev-ekle-alarm-kapali$suffix');
      await tester.tap(find.byKey(const Key('task.alarm')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-alarm-saati$suffix');
      await tester.tap(find.byKey(const Key('timePicker.quick.2030')));
      await tester.pumpAndSettle();
      await _shot(tester, '3-tam-saat-izni$suffix');
      await tester.tap(find.byKey(const Key('task.alarmExact')));
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _shot(tester, '4-alarm-acik$suffix');
      expect(tester.takeException(), isNull);

      final repo = _FakePlanning()..open.add(TaskItem(id: 't1', title: 'Ödev kontrolü', dueAt: DateTime.now(), allDay: false, state: 'Open'));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(
          const TaskAlarmScreen(taskId: 't1'), [planningRepositoryProvider.overrideWithValue(repo), taskAlarmsProvider.overrideWithValue(_FakeAlarms())],
          brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '5-alarm-caliyor$suffix');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('new task: "Alarm çalsın" is always there and asks for the time', (tester) async {
    _bigScreen(tester);
    final repo = _FakePlanning();
    final alarms = _FakeAlarms();
    await tester.pumpWidget(_app(const TasksScreen(), [planningRepositoryProvider.overrideWithValue(repo), taskAlarmsProvider.overrideWithValue(alarms)]));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tasks.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('task.title')), 'İlaç al');
    // Before any day or time: the switch is already offered, off.
    expect(find.byKey(const Key('task.alarm')), findsOneWidget);
    expect(find.text('Alarm çalsın'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('task.alarm'))).value, isFalse);

    // Turning it on asks for the time; the day becomes today.
    await tester.tap(find.byKey(const Key('task.alarm')));
    await tester.pumpAndSettle();
    expect(find.text('Alarm saat kaçta çalsın?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('timePicker.quick.2030')));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('task.alarm'))).value, isTrue);
    expect(find.byKey(const Key('task.time')), findsOneWidget);
    expect(alarms.asked, 0, reason: 'exact alarms already allowed: no extra question');

    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    final task = repo.open.single;
    expect(task.allDay, isFalse);
    expect((task.dueAt!.hour, task.dueAt!.minute), (20, 30));
    if (task.dueAt!.isAfter(DateTime.now())) {
      expect(alarms.alarms[task.id], task.dueAt);
      expect(alarms.titles[task.id], 'İlaç al');
      expect(find.text('Alarm kuruldu: 20:30'), findsOneWidget);
    } else {
      expect(alarms.alarms, isEmpty);
      expect(find.text('Bu saat geçti, alarm kurulmadı'), findsOneWidget);
    }
  });

  testWidgets('new task: cancelling the time picker leaves the alarm off; clearing the time turns it off', (tester) async {
    _bigScreen(tester);
    final repo = _FakePlanning();
    final alarms = _FakeAlarms();
    await tester.pumpWidget(_app(const TasksScreen(), [planningRepositoryProvider.overrideWithValue(repo), taskAlarmsProvider.overrideWithValue(alarms)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tasks.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('task.title')), 'Su iç');

    await tester.tap(find.byKey(const Key('task.alarm')));
    await tester.pumpAndSettle();
    // Close the picker without a time (tap outside the sheet).
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('task.alarm'))).value, isFalse);

    await tester.tap(find.byKey(const Key('task.alarm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timePicker.quick.2030')));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('task.alarm'))).value, isTrue);
    await tester.tap(find.byKey(const Key('task.allDay')));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('task.alarm'))).value, isFalse);

    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(alarms.alarms, isEmpty);
  });

  testWidgets('new task: without exact alarms Android is asked once, from a clear question', (tester) async {
    _bigScreen(tester);
    final alarms = _FakeAlarms(onTime: false);
    await tester
        .pumpWidget(_app(const TasksScreen(), [planningRepositoryProvider.overrideWithValue(_FakePlanning()), taskAlarmsProvider.overrideWithValue(alarms)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tasks.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('task.alarm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timePicker.quick.2030')));
    await tester.pumpAndSettle();
    expect(find.text('Tam saatinde çalsın mı?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('task.alarmExact')));
    await tester.pumpAndSettle();
    expect(alarms.asked, 1);
  });

  test('alarms follow the task: done, removed and moved tasks', () async {
    final inner = _FakePlanning();
    final alarms = _FakeAlarms();
    final repo = AlarmAwarePlanningRepository(inner, alarms, () => _l10n);
    final soon = DateTime.now().add(const Duration(hours: 2));
    final t1 = await repo.createTask('f1', title: 'A', dueDate: soon, allDay: false);
    final t2 = await repo.createTask('f1', title: 'B', dueDate: soon, allDay: false);
    final t3 = await repo.createTask('f1', title: 'C', dueDate: soon, allDay: false);
    for (final t in [t1, t2, t3]) {
      await alarms.set(familyId: 'f1', taskId: t.id, title: t.title, at: soon, l10n: _l10n);
    }

    await repo.completeTask('f1', t1.id);
    expect(alarms.alarms.containsKey(t1.id), isFalse);

    final later = soon.add(const Duration(hours: 1));
    await repo.updateTask('f1', t2.id, title: 'B2', dueAt: later, allDay: false);
    expect(alarms.alarms[t2.id], later);
    expect(alarms.titles[t2.id], 'B2');

    await repo.updateTask('f1', t2.id, title: 'B2', dueAt: later, allDay: true);
    expect(alarms.alarms.containsKey(t2.id), isFalse, reason: 'an all-day task has no minute to ring at');

    // Done on another phone: the next load of the open tasks takes the alarm away here.
    inner.open.removeWhere((t) => t.id == t3.id);
    await repo.tasks('f1', state: 'Open');
    expect(alarms.alarms, isEmpty);
  });

  test('a snoozed alarm is not pulled back to the task time by the sync', () async {
    final alarms = _FakeAlarms();
    final now = DateTime.now();
    final due = now.add(const Duration(hours: 3));
    final snoozed = now.add(const Duration(minutes: 8));
    alarms.alarms['t'] = snoozed;
    await syncTaskAlarms(alarms, [TaskItem(id: 't', title: 'T', dueAt: due, allDay: false, state: 'Open')], familyId: 'f1', l10n: _l10n, now: now);
    expect(alarms.alarms['t'], snoozed);
  });

  test('alarm payload carries what Ertele needs and opens the alarm page', () {
    final at = DateTime(2027, 1, 5, 8, 30);
    final payload = alarmPayload('f1', 't9', 'Okul servisi', at);
    final parsed = parseAlarmPayload(payload)!;
    expect((parsed.familyId, parsed.taskId, parsed.title, parsed.at), ('f1', 't9', 'Okul servisi', at));
    final target = NotificationTarget.fromPayload(payload);
    expect(target.route, '/task-alarm?task=t9');
    expect(parseAlarmPayload(const NotificationTarget(type: 'med', familyId: 'f1', id: 'm1').toPayload()), isNull);
  });

  testWidgets('alarm page: the task, Kapat and Ertele', (tester) async {
    _bigScreen(tester);
    final repo = _FakePlanning()..open.add(TaskItem(id: 't1', title: 'Okul servisi', dueAt: DateTime.now(), allDay: false, state: 'Open'));
    final alarms = _FakeAlarms();
    await tester.pumpWidget(
        _app(const TaskAlarmScreen(taskId: 't1'), [planningRepositoryProvider.overrideWithValue(repo), taskAlarmsProvider.overrideWithValue(alarms)]));
    await tester.pumpAndSettle();
    expect(find.text('Okul servisi'), findsOneWidget);
    expect(find.text('Görev zamanı'), findsOneWidget);
    expect(find.text('10 dk ertele'), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('taskAlarm.dismiss'))).height, greaterThanOrEqualTo(44));

    final before = DateTime.now();
    await tester.tap(find.byKey(const Key('taskAlarm.snooze')));
    await tester.pumpAndSettle();
    expect(alarms.cancelled, ['t1']);
    final again = alarms.alarms['t1']!;
    expect(again.difference(before).inMinutes, inInclusiveRange(9, 10));
    expect(find.text('today'), findsOneWidget);
  });

  testWidgets('alarm page: Tamamladım finishes the task and stops the alarm', (tester) async {
    _bigScreen(tester);
    final repo = _FakePlanning()..open.add(TaskItem(id: 't1', title: 'Okul servisi', dueAt: DateTime.now(), allDay: false, state: 'Open'));
    final alarms = _FakeAlarms();
    await tester.pumpWidget(
        _app(const TaskAlarmScreen(taskId: 't1'), [planningRepositoryProvider.overrideWithValue(repo), taskAlarmsProvider.overrideWithValue(alarms)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('taskAlarm.done')));
    await tester.pumpAndSettle();
    expect(repo.completed, ['t1']);
    expect(alarms.cancelled, contains('t1'));
    expect(alarms.alarms, isEmpty);
  });
}
