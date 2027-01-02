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
import 'package:hally/features/assistant/briefing.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/notifications/notifications_repository.dart';
import 'package:hally/features/notifications/notifications_screen.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/planning/tasks_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _FakeNotifications implements NotificationsRepository {
  var settingsValue = const NotificationSettings(eveningPrepEnabled: true, eveningPrepHour: 20);
  var readAllCalls = 0;
  final reminders = <(String, String, DateTime, bool)>[];
  final deleted = <String>[];
  final deletedMany = <List<String>>[];
  var deleteAllCalls = 0;
  var items = [
    InboxItem(id: 'n1', kind: 'EveningPrep', title: 'Yarın için hazırlık', body: '1 etkinlik: Yüzme 09:00', createdAt: DateTime(2026, 11, 12, 20), read: false),
  ];

  @override
  Future<Inbox> inbox() async => Inbox(unread: items.where((i) => !i.read).length, items: items);

  @override
  Future<void> delete(String id) async => deleted.add(id);

  @override
  Future<int> deleteMany(List<String> ids) async {
    deletedMany.add(ids);
    items = items.where((i) => !ids.contains(i.id)).toList();
    return ids.length;
  }

  @override
  Future<int> deleteAll() async {
    deleteAllCalls++;
    final n = items.length;
    items = [];
    return n;
  }

  @override
  Future<void> readAll() async => readAllCalls++;

  @override
  Future<NotificationSettings> settings() async => settingsValue;

  @override
  Future<NotificationSettings> saveSettings(NotificationSettings s) async => settingsValue = s;

  @override
  Future<void> createReminder(String familyId, {required String target, required String targetId, required DateTime fireAt, required bool forEveryone}) async =>
      reminders.add((target, targetId, fireAt, forEveryone));
}

class _Briefing extends Fake implements BriefingRepository {
  @override
  Future<String?> time(String familyId) async => '07:30';
}

class _OneTask implements PlanningRepository {
  _OneTask(this.due);
  final DateTime due;

  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async =>
      state == 'Open' ? [TaskItem(id: 't1', title: 'Veli toplantısı', dueAt: due, allDay: false, state: 'Open')] : [];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Widget _app(Widget child, List<Override> overrides, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [meProvider.overrideWith((ref) async => _me), ...overrides],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildHallyTheme(brightness),
        builder: (context, child) => RepaintBoundary(child: child!),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );

void main() {
  test('reminder presets stay between now and the item time', () {
    final now = DateTime(2026, 11, 12, 10);
    final at = DateTime(2026, 11, 13, 18, 30);
    final presets = reminderPresets(at, false, now);
    expect(presets.map((p) => p.$1),
        [ReminderPreset.atStart, ReminderPreset.fifteenBefore, ReminderPreset.hourBefore, ReminderPreset.morningOf, ReminderPreset.eveningBefore]);
    expect(presets.last.$2, DateTime(2026, 11, 12, 20));

    // Due in 30 minutes: only "at start" and "15 minutes before" are still possible.
    expect(reminderPresets(DateTime(2026, 11, 12, 10, 30), false, now).map((p) => p.$1), [ReminderPreset.atStart, ReminderPreset.fifteenBefore]);
    // Due in 1 minute: the start time itself is still offered.
    expect(reminderPresets(DateTime(2026, 11, 12, 10, 1), false, now).map((p) => p.$1), [ReminderPreset.atStart]);
    // All-day item: the morning of the day is allowed even though it is after midnight.
    expect(reminderPresets(DateTime(2026, 11, 14), true, now).map((p) => p.$1), [ReminderPreset.morningOf, ReminderPreset.eveningBefore]);
    expect(reminderPresets(null, false, now), isEmpty);
  });

  test('a new event reminder falls back to the start time when the preset has passed', () {
    final now = DateTime(2026, 11, 23, 22, 36);
    final soon = DateTime(2026, 11, 23, 22, 37);
    expect(eventReminderTime(ReminderPreset.fifteenBefore, DateTime(2026, 11, 23, 23), now), DateTime(2026, 11, 23, 22, 45));
    expect(eventReminderTime(ReminderPreset.fifteenBefore, soon, now), soon);
    expect(eventReminderTime(ReminderPreset.atStart, soon, now), soon);
    expect(eventReminderTime(ReminderPreset.hourBefore, DateTime(2026, 11, 23, 22, 30), now), isNull);
  });

  testWidgets('inbox shows entries with an unread dot and marks them read', (tester) async {
    final repo = _FakeNotifications();
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();

    expect(find.text('Yarın için hazırlık'), findsOneWidget);
    expect(find.byKey(const Key('notifications.unread.n1')), findsOneWidget);
    expect(repo.readAllCalls, 1);
  });

  testWidgets('settings: evening prep switch and hour, and the morning summary row', (tester) async {
    final repo = _FakeNotifications();
    await tester.pumpWidget(_app(const NotificationSettingsScreen(), [
      notificationsRepositoryProvider.overrideWithValue(repo),
      briefingRepositoryProvider.overrideWithValue(_Briefing()),
    ]));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('prep.hour')), findsOneWidget);
    expect(find.text('07:30'), findsOneWidget, reason: 'the morning summary time');
    await tester.tap(find.byKey(const Key('prep.enabled')));
    await tester.pumpAndSettle();
    expect(repo.settingsValue.eveningPrepEnabled, isFalse);
    expect(find.byKey(const Key('prep.hour')), findsNothing);
  });

  test('inbox groups: today, this week, older; unread first, then newest', () {
    final now = DateTime(2026, 12, 9, 15);
    InboxItem item(String id, DateTime at, {bool read = true}) => InboxItem(id: id, kind: 'Reminder', title: id, body: '', createdAt: at, read: read);
    final groups = groupInbox([
      item('old', DateTime(2026, 12, 2, 23)),
      item('mon', DateTime(2026, 12, 7, 9)),
      item('morning', DateTime(2026, 12, 9, 8)),
      item('noon', DateTime(2026, 12, 9, 12)),
      item('unreadEarly', DateTime(2026, 12, 9, 7), read: false),
      item('weekStart', DateTime(2026, 12, 3, 0, 5)),
    ], now);
    expect(groups.map((g) => g.$1), [InboxGroup.today, InboxGroup.week, InboxGroup.older]);
    expect(groups[0].$2.map((n) => n.id), ['unreadEarly', 'noon', 'morning']);
    expect(groups[1].$2.map((n) => n.id), ['mon', 'weekStart']);
    expect(groups[2].$2.map((n) => n.id), ['old']);
  });

  List<InboxItem> unreadInbox() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return [
      InboxItem(id: 'a', kind: 'SchoolBag', title: '🎒 Yarın çantaya · Öykü', body: '📝 Sosyal sınavına 2 gün var.', createdAt: today.add(const Duration(hours: 7)), read: false),
      InboxItem(id: 'b', kind: 'WeeklyReport', title: '📊 Haftanın özeti hazır', body: '1 iş bitti, 2 etkinlik geçti. Gelecek hafta 2 sınav var.', createdAt: today.add(const Duration(hours: 6)), read: false),
      InboxItem(id: 'c', kind: 'ExamStudy', title: '📚 Çalışma zamanı · Öykü', body: 'Sosyal sınavına 2 gün kaldı. 20 dk göz atalım mı?', createdAt: today.add(const Duration(hours: 5)), read: false),
      InboxItem(id: 'd', kind: 'EveningPrep', title: 'Yarın için hazırlık', body: '1 etkinlik, 1 görev: Voleybol kursuna katıl 14:00', createdAt: today.subtract(const Duration(hours: 4)), read: false),
      InboxItem(id: 'e', kind: 'StudyGoal', title: 'Öykü: günlük hedef tamam', body: 'Bugünkü 30 dk ödev/okuma tamamlandı.', createdAt: today.subtract(const Duration(hours: 5)), read: false),
    ];
  }

  testWidgets('a tapped notification loses its unread dot when you come back', (tester) async {
    final repo = _FakeNotifications()..items = unreadInbox();
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const NotificationsScreen()),
      GoRoute(path: '/timetable', builder: (_, __) => const Scaffold(body: Text('Ders programı'))),
      GoRoute(path: '/today', builder: (_, __) => const Scaffold(body: Text('Bugün'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [meProvider.overrideWith((ref) async => _me), notificationsRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('tr'),
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notifications.unread.a')), findsOneWidget);
    await tester.tap(find.text('🎒 Yarın çantaya · Öykü'));
    await tester.pumpAndSettle();
    if (router.canPop()) router.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notifications.unread.a')), findsNothing);
    expect(find.byKey(const Key('notifications.unread.b')), findsOneWidget);
  });

  testWidgets('unread notifications can be swiped away too, with undo', (tester) async {
    final repo = _FakeNotifications()..items = unreadInbox();
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notifications.hint')), findsOneWidget);

    // Swipe an unread one, then undo: nothing is deleted.
    await tester.drag(find.byKey(const Key('notifications.item.a')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('🎒 Yarın çantaya · Öykü'), findsNothing);
    await tester.tap(find.byKey(const Key('notifications.undo')));
    await tester.pumpAndSettle();
    expect(find.text('🎒 Yarın çantaya · Öykü'), findsOneWidget);
    expect(repo.deleted, isEmpty);

    // Swipe and let the snackbar go: deleted on the server.
    await tester.drag(find.byKey(const Key('notifications.item.a')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(tester.element(find.byType(NotificationsScreen))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(repo.deleted, ['a']);
  });

  testWidgets('after Tümünü seç, Sil is right there at the top too; the undo bar goes by itself and the delete is sent', (tester) async {
    final repo = _FakeNotifications()..items = unreadInbox();
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('notifications.select')));
    await tester.pumpAndSettle();
    final top = find.byKey(const Key('notifications.deleteSelectedTop'));
    expect(tester.widget<IconButton>(top).onPressed, isNull, reason: 'nothing chosen yet');
    await tester.tap(find.byKey(const Key('notifications.selectAll')));
    await tester.pumpAndSettle();
    expect(tester.widget<IconButton>(top).onPressed, isNotNull);
    expect(find.text('Tümünü sil (5)'), findsOneWidget);

    await tester.tap(top);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notifications.deleteAllConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('5 bildirim silindi'), findsOneWidget);

    // No manual close: the "Geri al" bar times out on its own and the delete goes to the server.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(repo.deleteAllCalls, 1);
  });

  testWidgets('a swiped notification is deleted on the server once the undo bar times out', (tester) async {
    final repo = _FakeNotifications()..items = unreadInbox();
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('notifications.item.a')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(repo.deleted, ['a']);
  });

  testWidgets('leaving the screen before the undo bar closes still deletes, without a crash', (tester) async {
    // Sentry HALLY-APP-6: the bar closed after the screen was gone and `ref` was used after dispose.
    final repo = _FakeNotifications()..items = unreadInbox();
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Bugün'))),
      GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [meProvider.overrideWith((ref) async => _me), notificationsRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('tr'),
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ));
    router.push('/notifications');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('notifications.select')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notifications.selectAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notifications.deleteSelectedTop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notifications.deleteAllConfirm')));
    await tester.pumpAndSettle();

    // Back to Bugün while "Geri al" is still up; the bar then times out there.
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(repo.deleteAllCalls, 1);
  });

  testWidgets('long-press starts choosing; the chosen ones are deleted together', (tester) async {
    final repo = _FakeNotifications()..items = unreadInbox();
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('📊 Haftanın özeti hazır'));
    await tester.pumpAndSettle();
    expect(find.text('1 seçildi'), findsOneWidget);
    await tester.tap(find.text('Öykü: günlük hedef tamam'));
    await tester.pumpAndSettle();
    expect(find.text('2 seçildi'), findsOneWidget);
    expect(find.text('2 bildirimi sil'), findsOneWidget);

    await tester.tap(find.byKey(const Key('notifications.deleteSelected')));
    await tester.pumpAndSettle();
    expect(find.text('📊 Haftanın özeti hazır'), findsNothing);
    expect(find.text('2 bildirim silindi'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(NotificationsScreen))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(repo.deletedMany.single.toSet(), {'b', 'e'});
    expect(find.byKey(const Key('notifications.select')), findsOneWidget, reason: 'back to the normal list');
  });

  testWidgets('Seç → Tümünü seç deletes everything after asking; Tümünü sil at the bottom does the same', (tester) async {
    final repo = _FakeNotifications()..items = unreadInbox();
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('notifications.select')));
    await tester.pumpAndSettle();
    expect(find.text('0 seçildi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications.selectAll')));
    await tester.pumpAndSettle();
    expect(find.text('Tümünü sil (5)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications.deleteSelected')));
    await tester.pumpAndSettle();
    expect(find.text('5 bildirimin hepsi silinsin mi?'), findsOneWidget);
    await tester.tap(find.text('Vazgeç').last);
    await tester.pumpAndSettle();
    expect(repo.deleteAllCalls, 0);

    // Close the selection, then use the bottom "Tümünü sil".
    await tester.tap(find.byKey(const Key('notifications.selectClose')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('notifications.deleteAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notifications.deleteAll')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('notifications.deleteAllConfirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notifications.select')), findsNothing);
    ScaffoldMessenger.of(tester.element(find.byType(NotificationsScreen))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(repo.deleteAllCalls, 1);
  });

  testWidgets('screens for review (SHOTS=dir)', (tester) async {
    if (Platform.environment['SHOTS'] == null) return;
    await _loadFonts();
    tester.view.physicalSize = const Size(393 * 3, 852 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    for (final b in Brightness.values) {
      final tag = b == Brightness.dark ? 'koyu' : 'acik';
      final repo = _FakeNotifications()..items = unreadInbox();
      await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)], brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-liste-$tag');

      await tester.drag(find.byKey(const Key('notifications.item.b')), const Offset(-140, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await _shot(tester, '2-kaydir-$tag');
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(_FakeNotifications()..items = unreadInbox())], brightness: b));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('📊 Haftanın özeti hazır'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yarın için hazırlık'));
      await tester.pumpAndSettle();
      await _shot(tester, '3-sec-$tag');

      await tester.tap(find.byKey(const Key('notifications.deleteSelected')));
      await tester.pumpAndSettle();
      await _shot(tester, '4-geri-al-$tag');

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(_FakeNotifications()..items = unreadInbox())], brightness: b));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notifications.deleteAll')));
      await tester.pumpAndSettle();
      await _shot(tester, '5-tumunu-sil-$tag');
      await tester.tap(find.text('Vazgeç').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notifications.select')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notifications.selectAll')));
      await tester.pumpAndSettle();
      await _shot(tester, '6-tumunu-sec-$tag');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a task reminder can be set for every adult', (tester) async {
    final repo = _FakeNotifications();
    final due = DateTime.now().add(const Duration(days: 2));
    await tester.pumpWidget(_app(const TasksScreen(), [
      notificationsRepositoryProvider.overrideWithValue(repo),
      planningRepositoryProvider.overrideWithValue(_OneTask(due)),
    ]));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('task.t1.remind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reminder.everyone')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('reminder.hourBefore')));
    await tester.tap(find.byKey(const Key('reminder.hourBefore')));
    await tester.pumpAndSettle();

    expect(repo.reminders, hasLength(1));
    final (target, id, at, everyone) = repo.reminders.single;
    expect((target, id, everyone), ('Task', 't1', true));
    expect(at, due.subtract(const Duration(hours: 1)));
    expect(find.text('Hatırlatma kuruldu'), findsOneWidget);
  });
}

/// With SHOTS=dir, saves a PNG of the screen for review.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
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
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
}
