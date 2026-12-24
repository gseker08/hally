import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/child_mode/child_lock.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/child_mode/offline_code.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

/// Bytes 0..31, as in ChildModeTests.cs.
final _key = base64Encode(List.generate(32, (i) => i));
final _day = DateTime(2026, 12, 23, 18);

String _today(int minutes, int serial) {
  final n = DateTime.now();
  return OfflineCodes.compute(_key, '${n.year}-${'${n.month}'.padLeft(2, '0')}-${'${n.day}'.padLeft(2, '0')}', minutes, serial);
}

class _Lock extends ChildLockController {
  _Lock(this.state);

  ChildLockStatus state;
  final calls = <String>[];

  @override
  Future<ChildLockStatus> status() async => state;

  @override
  Future<int?> usedToday() async => state.usedMinutes * 60;

  @override
  Future<bool> addCode(String code, int minutes) async {
    calls.add('$code $minutes');
    state = _status(IosLockState.open, limit: state.usedMinutes + minutes);
    return true;
  }
}

ChildLockStatus _status(IosLockState s, {int limit = 60}) =>
    ChildLockStatus(supported: true, ios: true, authorized: true, running: true, state: s, usedMinutes: 60, limitMinutes: limit);

class _Api implements ChildApi {
  bool online = false;
  final reported = <Object>[];

  @override
  Future<ChildHome> home() async => online
      ? ChildHome(childId: 'c1', firstName: 'Ela', color: 'cherry', familyName: 'Yılmaz', offlineKey: _key)
      : throw ApiException(null, null, 'offline', noAnswer: true);

  @override
  Future<ChildScreen> reportScreen(int usedSeconds, {List<Map<String, dynamic>> codes = const []}) async {
    if (!online) throw ApiException(null, null, 'offline', noAnswer: true);
    reported.addAll(codes);
    return const ChildScreen();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Widget _app(Widget home, _Lock lock) => ProviderScope(
      retry: (_, __) => null,
      overrides: [childLockProvider.overrideWithValue(lock), childApiProvider.overrideWithValue(_Api())],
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
        home: Scaffold(body: home),
      ),
    );

final _offline = KidOfflinePage(error: ApiException(null, null, 'offline', noAnswer: true));

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('codes match the ones the server computes', () {
    expect(OfflineCodes.compute(_key, '2026-12-23', 30, 0), '141175');
    expect(OfflineCodes.compute(_key, '2026-12-23', 15, 3), '323242');
  });

  test('a code counts once, on its day or the day before or after', () async {
    final codes = OfflineCodes();
    expect((await codes.check('141175', at: _day)).minutes, isNull, reason: 'no key yet');
    await codes.saveKey(_key);
    expect((await codes.check('141175', at: _day)).minutes, 30);
    // The family's day can differ from the device's (another time zone, a code made just before midnight).
    final next = await codes.check('141175', at: _day.add(const Duration(days: 1)));
    expect((next.minutes, next.day), (30, '2026-12-23'));
    expect((await codes.check('141175', at: _day.add(const Duration(days: -1)))).minutes, 30);
    expect((await codes.check('141175', at: _day.add(const Duration(days: 2)))).minutes, isNull);
    await codes.markUsed('141175', 3600, day: '2026-12-23', at: _day);
    expect((await codes.check('141175', at: _day)).minutes, isNull);
    expect((await codes.check('141175', at: _day.add(const Duration(days: 1)))).minutes, isNull);
    expect((await codes.check('323242', at: _day)).minutes, 15);
    // Loading the child's page again keeps what was used and what the server hasn't heard.
    await codes.saveKey(_key);
    expect((await codes.check('141175', at: _day)).minutes, isNull);
    expect(await codes.unsent(), [
      {'code': '141175', 'usedSeconds': 3600},
    ]);
  });

  test('five wrong codes close the entry for fifteen minutes', () async {
    final codes = OfflineCodes();
    await codes.saveKey(_key);
    for (var left = 4; left > 0; left--) {
      expect((await codes.check('000000', at: _day)).triesLeft, left);
    }
    expect((await codes.check('000000', at: _day)).wait, const Duration(minutes: 15));
    expect((await codes.check('141175', at: _day.add(const Duration(minutes: 14)))).minutes, isNull);
    expect((await codes.check('141175', at: _day.add(const Duration(minutes: 15)))).minutes, 30);
  });

  test('a changed clock does not give more tries: fifteen wrong codes wait for the internet', () async {
    final codes = OfflineCodes();
    await codes.saveKey(_key);
    var at = _day;
    for (var i = 1; i < OfflineCodes.maxMisses; i++) {
      final r = await codes.check('000000', at: at);
      expect(r.needsInternet, isFalse);
      // The child moves the clock past each wait.
      if (r.wait != null) at = at.add(const Duration(hours: 1));
    }
    expect((await codes.check('000000', at: at)).needsInternet, isTrue);
    expect((await codes.check('141175', at: _day.add(const Duration(days: 1)))).needsInternet, isTrue, reason: 'even a right one');
    await codes.saveKey(_key);
    expect((await codes.check('141175', at: _day)).minutes, 30, reason: 'online again: the tries are back');
  });

  test('a clock set back during the wait waits fifteen minutes at most', () async {
    final codes = OfflineCodes();
    await codes.saveKey(_key);
    for (var i = 0; i < OfflineCodes.maxTries; i++) {
      await codes.check('000000', at: _day);
    }
    expect((await codes.check('141175', at: _day.add(const Duration(days: -1)))).wait, const Duration(minutes: 15));
  });

  test('the used code reaches the server before the page loads', () async {
    final api = _Api();
    final c = ProviderContainer(retry: (_, __) => null, overrides: [childApiProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    await c.read(offlineCodesProvider).markUsed('141175', 3600);
    c.listen(childHomeProvider, (_, __) {});
    await expectLater(c.read(childHomeProvider.future), throwsA(isA<ApiException>()));
    expect(await c.read(offlineCodesProvider).unsent(), hasLength(1));

    api.online = true;
    c.invalidate(childHomeProvider);
    await c.read(childHomeProvider.future);
    expect(api.reported, hasLength(1));
    expect(await c.read(offlineCodesProvider).unsent(), isEmpty);
    expect(await c.read(offlineCodesProvider).hasKey(), isTrue);
  });

  testWidgets('time is up without internet: a wrong code, then the right one opens the apps', (tester) async {
    await OfflineCodes().saveKey(_key);
    final lock = _Lock(_status(IosLockState.up));
    await tester.pumpWidget(_app(_offline, lock));
    await tester.pumpAndSettle();
    expect(find.text('Ekran süren doldu'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('kid.offline.use'))).onPressed, isNull);

    Future<void> type(String code) async {
      await tester.enterText(find.byKey(const Key('kid.offline.code')), code);
      await tester.pump();
      await tester.tap(find.byKey(const Key('kid.offline.use')));
      await tester.pumpAndSettle();
    }

    final right = _today(30, 0);
    await type(right == '000000' ? '000001' : '000000');
    expect(find.textContaining('4 deneme hakkın kaldı'), findsOneWidget);
    expect(lock.calls, isEmpty);

    await type(right);
    expect(lock.calls, ['$right 30']);
    expect(find.text('30 dk eklendi'), findsOneWidget);
    await tester.tap(find.byKey(const Key('kid.offline.ok')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bugün 30 dk kaldı.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without a limit or at night there is only the usual no internet page', (tester) async {
    await OfflineCodes().saveKey(_key);
    for (final s in [_status(IosLockState.noLimit, limit: -1), _status(IosLockState.bedtime), const ChildLockStatus()]) {
      await tester.pumpWidget(_app(_offline, _Lock(s)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('kid.offline')), findsNothing);
      expect(find.text('İnternete bağlanamadık'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
