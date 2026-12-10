import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  var deleteReadCalls = 0;
  var items = [
    InboxItem(id: 'n1', kind: 'EveningPrep', title: 'Yarın için hazırlık', body: '1 etkinlik: Yüzme 09:00', createdAt: DateTime(2026, 11, 12, 20), read: false),
  ];

  @override
  Future<Inbox> inbox() async => Inbox(unread: items.where((i) => !i.read).length, items: items);

  @override
  Future<void> delete(String id) async => deleted.add(id);

  @override
  Future<int> deleteRead() async {
    deleteReadCalls++;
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

Widget _app(Widget child, List<Override> overrides) => ProviderScope(
      overrides: [meProvider.overrideWith((ref) async => _me), ...overrides],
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

  testWidgets('read notifications can be swiped away with undo, or all deleted at once', (tester) async {
    final repo = _FakeNotifications()
      ..items = [
        InboxItem(id: 'a', kind: 'Reminder', title: 'Veli toplantısı', body: 'Yarın 18:00', createdAt: DateTime(2026, 12, 6, 9), read: true),
        InboxItem(id: 'b', kind: 'ExamStudy', title: 'Matematik sınavı', body: 'Perşembe', createdAt: DateTime(2026, 12, 5, 9), read: true),
      ];
    await tester.pumpWidget(_app(const NotificationsScreen(), [notificationsRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();

    // Swipe, then undo: nothing is deleted.
    await tester.drag(find.byKey(const Key('notifications.item.a')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Veli toplantısı'), findsNothing);
    await tester.tap(find.byKey(const Key('notifications.undo')));
    await tester.pumpAndSettle();
    expect(find.text('Veli toplantısı'), findsOneWidget);
    expect(repo.deleted, isEmpty);

    // Swipe and let the snackbar go: deleted on the server.
    await tester.drag(find.byKey(const Key('notifications.item.a')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(tester.element(find.byType(NotificationsScreen))).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(repo.deleted, ['a']);

    // Delete all read ones after confirming.
    await tester.tap(find.byKey(const Key('notifications.deleteRead')));
    await tester.pumpAndSettle();
    expect(find.text('Okunan 1 bildirim silinsin mi?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('notifications.deleteReadConfirm')));
    await tester.pumpAndSettle();
    expect(repo.deleteReadCalls, 1);
    expect(find.text('Matematik sınavı'), findsNothing);
    expect(find.byKey(const Key('notifications.deleteRead')), findsNothing);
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
