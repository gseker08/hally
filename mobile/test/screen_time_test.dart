import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/family/children.dart' show focusFirst;
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/screen_time/screen_time_repository.dart';
import 'package:hally/features/screen_time/screen_time_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _ela = ChildProfile(id: 'c1', firstName: 'Ela', color: 'sky');

class _FakeChildMode implements ChildModeRepository {
  final calls = <String>[];

  @override
  Future<ChildScreen> grant(String familyId, String childId, int minutes) async {
    calls.add('grant $minutes');
    return const ChildScreen();
  }

  @override
  Future<String> screenCode(String familyId, String childId, int minutes) async {
    calls.add('code $minutes');
    return '482715';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeScreenTime implements ScreenTimeRepository {
  final calls = <String>[];
  ChildScreenTime state = ChildScreenTime(childId: 'c1', todaySeconds: 600, dailyGoalMinutes: 60, receivedAt: DateTime.now());

  ChildScreenTime _with({bool? running, int? goal, int add = 0}) {
    final r = running ?? state.isRunning;
    final now = DateTime.now().toUtc();
    return state = ChildScreenTime(
      childId: 'c1',
      todaySeconds: state.todaySeconds + add,
      dailyGoalMinutes: goal ?? state.dailyGoalMinutes,
      runningSince: r ? now : null,
      runningUntil: r ? now.add(const Duration(hours: 8)) : null,
      asOf: now,
      startedByUserId: r ? 'u1' : null,
      startedByName: r ? 'Ayşe' : null,
      receivedAt: DateTime.now(),
    );
  }

  @override
  Future<List<ChildScreenTime>> today(String familyId) async => [state];

  @override
  Future<ScreenTimeWeek> week(String familyId, {DateTime? start}) async => ScreenTimeWeek(start: DateTime(2026, 11, 23), children: [
        ChildScreenWeek(childId: 'c1', dailyGoalMinutes: 60, dailySeconds: const [600, 4000, 0, 0, 0, 0, 0], totalSeconds: 4600, averageSeconds: 2300, daysOverGoal: 1),
      ]);

  @override
  Future<ChildScreenTime> start(String familyId, String childId) async {
    calls.add('start $childId');
    return _with(running: true);
  }

  @override
  Future<ChildScreenTime> stop(String familyId, String childId) async {
    calls.add('stop $childId');
    return _with(running: false);
  }

  @override
  Future<ChildScreenTime> addMinutes(String familyId, String childId, int minutes) async {
    calls.add('add $minutes');
    return _with(add: minutes * 60);
  }

  @override
  Future<ChildScreenTime> setGoal(String familyId, String childId, int? dailyMinutes) async {
    calls.add('goal $dailyMinutes');
    return _with(goal: dailyMinutes);
  }
}

class _FakeRealtime implements ChatRealtime {
  final screen = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<ChatMessageEvent> get events => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get medicationEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get shoppingEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get sleepEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get feedingEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get studyEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get pointsEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get habitsEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get dutiesEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get expensesEvents => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get healthEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get callEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get locationEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get changesEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get messageDeletedEvents => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get screenTimeEvents => screen.stream;

  @override
  bool get isConnected => true;

  @override
  Future<void> dispose() => screen.close();
}

Widget _app(Widget home, _FakeScreenTime repo, _FakeRealtime realtime, {ChildScreen? device, Brightness brightness = Brightness.light, ChildModeRepository? childMode}) => ProviderScope(
      overrides: [
        if (childMode != null) childModeRepositoryProvider.overrideWithValue(childMode),
        meProvider.overrideWith((ref) async => _me),
        screenTimeRepositoryProvider.overrideWithValue(repo),
        chatRealtimeProvider.overrideWithValue(realtime),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ela])),
        // Ela's tablet reported a minute ago: 70 of 90 minutes used.
        childDeviceScreenProvider.overrideWith((ref, key) async => device ?? ChildScreen(
              goalMinutes: 90,
              limitMinutes: 90,
              usedSeconds: 70 * 60,
              devices: 1,
              lastReportAt: DateTime.now().subtract(const Duration(minutes: 1)),
            )),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(brightness),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  _focusTests();
  _bonusTests();
  test('durations read naturally in both languages', () {
    expect(formatScreenDuration(12 * 60, lang: 'tr'), '12 dk');
    expect(formatScreenDuration(3600, lang: 'tr'), '1 sa');
    expect(formatScreenDuration(3900, lang: 'en'), '1 h 05 min');
    expect(formatScreenDuration(3725, lang: 'tr', withSeconds: true), '1:02:05');
    expect(formatScreenDuration(65, lang: 'tr', withSeconds: true), '01:05');
  });

  test('a running timer counts on locally but not past its 8 hour cap', () {
    final received = DateTime(2026, 11, 23, 10);
    final asOf = DateTime.utc(2026, 11, 23, 7);
    final t = ChildScreenTime(
      childId: 'c1',
      todaySeconds: 100,
      runningSince: asOf.subtract(const Duration(hours: 7, minutes: 59)),
      runningUntil: asOf.add(const Duration(minutes: 1)),
      asOf: asOf,
      receivedAt: received,
    );
    expect(t.secondsAt(received.add(const Duration(seconds: 30))), 130);
    expect(t.secondsAt(received.add(const Duration(hours: 1))), 160);
  });

  test("the child's phone count shows when it is larger than the timer", () {
    final now = DateTime(2026, 12, 7, 16);
    final t = ChildScreenTime.fromJson({'childId': 'c1', 'todaySeconds': 300, 'phoneSeconds': 1200}, receivedAt: now);
    expect(t.secondsAt(now), 1200);
    expect(t.timerSecondsAt(now), 300);
    expect(ChildScreenTime.fromJson({'childId': 'c1', 'todaySeconds': 300}, receivedAt: now).secondsAt(now), 300);
  });

  test('the goal push opens the screen time page', () {
    expect(pushRoute({'kind': 'ScreenTimeGoal', 'targetId': 'c1'}), '/screen-time?child=c1');
  });

  testWidgets('extra time is given at once, or as a code for a device without internet', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final given = _FakeChildMode();
    await tester.pumpWidget(_app(const ScreenTimeScreen(), _FakeScreenTime(), _FakeRealtime(), childMode: given,
        device: ChildScreen(goalMinutes: 60, limitMinutes: 60, usedSeconds: 3600, locked: true, devices: 1, iosDevices: 1, lastReportAt: DateTime.now())));
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await tap('screenTime.bonus.c1');
    await tap('screenTime.bonus.15');
    await tap('screenTime.bonus.give');
    expect(given.calls, ['grant 15']);

    await tap('screenTime.bonus.c1');
    expect(find.text('iPad internetsiz mi? Kod üret'), findsOneWidget);
    await tap('screenTime.bonus.code');
    expect(given.calls, ['grant 15', 'code 30']);
    expect(find.text('Ela için +30 dk kodu'), findsOneWidget);
    expect(find.byKey(const Key('screenTime.code')), findsOneWidget);
    await tap('screenTime.code.ok');
    expect(find.byKey(const Key('screenTime.code')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('start and stop from the child row, and the other parent\'s tap arrives live', (tester) async {
    _phone(tester);
    final repo = _FakeScreenTime();
    final realtime = _FakeRealtime();
    await tester.pumpWidget(_app(const Scaffold(body: ScreenTimeCard(familyId: 'f1', children: [_ela])), repo, realtime));
    await tester.pump();
    await tester.pump();

    expect(find.text('Bugün 10 dk / 1 sa'), findsOneWidget);
    await tester.tap(find.byKey(const Key('screenTime.start.c1')));
    await tester.pump();
    expect(repo.calls, ['start c1']);
    expect(find.byKey(const Key('screenTime.stop.c1')), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('Bugün 10:0'), findsOneWidget);

    await tester.tap(find.byKey(const Key('screenTime.stop.c1')));
    await tester.pump();
    expect(repo.calls.last, 'stop c1');

    // The partner starts the timer on their phone.
    final now = DateTime.now().toUtc();
    realtime.screen.add({
      'familyId': 'f1',
      'status': {
        'childId': 'c1',
        'dailyGoalMinutes': 60,
        'todaySeconds': 3700,
        'runningSince': now.toIso8601String(),
        'runningUntil': now.add(const Duration(hours: 8)).toIso8601String(),
        'asOf': now.toIso8601String(),
        'startedByUserId': 'u2',
        'startedByName': 'Mehmet',
      },
    });
    await tester.pump();
    await tester.pump();
    expect(find.text('Mehmet başlattı'), findsOneWidget);
    expect(find.text('Günlük hedef doldu'), findsOneWidget);
    expect(find.byKey(const Key('screenTime.stop.c1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the page shows the week and sets a goal and extra minutes', (tester) async {
    _phone(tester);
    final repo = _FakeScreenTime();
    await tester.pumpWidget(_app(const ScreenTimeScreen(), repo, _FakeRealtime()));
    await tester.pumpAndSettle();

    expect(find.text('Toplam 1 sa 16 dk · günlük ortalama 38 dk'), findsOneWidget);
    expect(find.text('1 gün hedef aşıldı'), findsOneWidget);
    // The lock on Ela's tablet runs and shows what is left there.
    expect(find.text('Bugün 20 dk kaldı'), findsOneWidget);
    expect(find.text('Kullanılan süreyi ekle'), findsOneWidget);

    await tester.tap(find.byKey(const Key('screenTime.goal.c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('screenTime.goal.90')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['goal 90']);
    expect(find.text('Bugün 10 dk / 1 sa 30 dk'), findsOneWidget);

    await tester.tap(find.byKey(const Key('screenTime.add.c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('screenTime.add.30')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'add 30');
    expect(find.text('Bugün 40 dk / 1 sa 30 dk'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

void _bonusTests() {
  testWidgets('extra time shows with the goal and counts down instead of "goal reached"', (tester) async {
    _phone(tester);
    final repo = _FakeScreenTime();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        screenTimeRepositoryProvider.overrideWithValue(repo),
        chatRealtimeProvider.overrideWithValue(_FakeRealtime()),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [_ela])),
        // Goal 1 h, 30 min extra from a parent, 70 min used: on the extra time, 20 min left.
        childDeviceScreenProvider.overrideWith((ref, key) async => ChildScreen(
              goalMinutes: 60,
              bonusMinutes: 30,
              limitMinutes: 90,
              usedSeconds: 70 * 60,
              devices: 1,
              lastReportAt: DateTime.now().subtract(const Duration(minutes: 1)),
              bonuses: [ScreenBonus(minutes: 15, at: DateTime(2026, 12, 7, 22, 38), byName: 'Ayşe'), ScreenBonus(minutes: 15, at: DateTime(2026, 12, 7, 21, 5), fromCherries: true)],
            )),
      ],
      child: MaterialApp(
        locale: const Locale('tr'),
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ScreenTimeScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Ek süre kullanılıyor · kalan 20 dk'), findsOneWidget);
    expect(find.textContaining('Kullanılan 1 sa 10 dk · bugünkü sınır 1 sa 30 dk'), findsOneWidget);
    expect(find.textContaining('Bugün verilen ek süre: 30 dk'), findsOneWidget);
    expect(find.text('Kullanılan 10 dk · hedef 1 sa + 30 dk ek süre'), findsOneWidget);
    expect(find.text('Günlük hedef doldu'), findsNothing);
    expect(find.text('Son: +15 dk · 22:38 · Ayşe'), findsOneWidget);
    await tester.tap(find.byKey(const Key('screenTime.bonus.history')));
    await tester.pumpAndSettle();
    expect(find.text('Bugün verilen ek süreler'), findsOneWidget);
    expect(find.text('kirazla'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

void _focusTests() {
  testWidgets('an unused iPad is no alarm, a silent one is', (tester) async {
    _phone(tester);
    for (final (ago, text) in [
      (const Duration(hours: 1), 'yalnızca kullanılırken haber gönderir'),
      (const Duration(hours: 4), "iPad'den haber yok"),
      (null, 'Bugün hiç haber gelmedi'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(
        const ScreenTimeScreen(),
        _FakeScreenTime(),
        _FakeRealtime(),
        device: ChildScreen(
          goalMinutes: 30,
          limitMinutes: 30,
          usedSeconds: 20 * 60,
          devices: 1,
          iosDevices: 1,
          lastReportAt: ago == null ? null : DateTime.now().subtract(ago),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining(text), findsOneWidget);
      expect(find.text('Cihazdan haber yok'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('a timer opened from a notification or card puts that child first', () {
    const a = ChildProfile(id: 'a', firstName: 'Ela');
    const b = ChildProfile(id: 'b', firstName: 'Can');
    const c = ChildProfile(id: 'c', firstName: 'Deniz');
    expect([for (final x in focusFirst([a, b, c], 'b')) x.id], ['b', 'a', 'c']);
    expect([for (final x in focusFirst([a, b, c], null)) x.id], ['a', 'b', 'c']);
    expect([for (final x in focusFirst([a, b, c], 'unknown')) x.id], ['a', 'b', 'c']);
  });
}
