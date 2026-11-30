import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/token_storage.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/security/parent_lock.dart';
import 'package:hally/core/security/parent_lock_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class FakeAuthenticator implements DeviceAuthenticator {
  FakeAuthenticator({this.result = DeviceAuthResult.ok, this.available = true});

  DeviceAuthResult result;
  bool available;
  final reasons = <String>[];

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<DeviceAuthResult> authenticate(DeviceAuthTexts texts) async {
    reasons.add(texts.reason);
    return result;
  }
}

class MemoryLockStore implements ParentLockStore {
  bool enabled = true;

  @override
  Future<bool> readEnabled() async => enabled;

  @override
  Future<void> writeEnabled(bool value) async => enabled = value;
}

class _NoTokens implements TokenStorage {
  @override
  Future<void> clear() async {}

  @override
  Future<StoredTokens?> read() async => null;

  @override
  Future<void> write(StoredTokens tokens) async {}
}

/// Answers every request with 200 and counts them.
class _Ok implements HttpClientAdapter {
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    paths.add('${options.method} ${options.path}');
    return ResponseBody.fromString('{}', 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

final _tr = lookupAppLocalizations(const Locale('tr'));

ParentLock _lock(FakeAuthenticator auth, MemoryLockStore store, DateTime Function() clock) =>
    ParentLock(authenticator: auth, store: store, l10n: () => _tr, clock: clock);

void main() {
  const f = '/api/v1/families/f1';

  test('only sensitive writes need the phone lock', () {
    expect(parentLockAreaFor('POST', '$f/claims/c1/approve'), ParentLockArea.cherries);
    expect(parentLockAreaFor('POST', '$f/claims/c1/reject'), ParentLockArea.cherries);
    expect(parentLockAreaFor('POST', '$f/children/k1/chores/x/done'), ParentLockArea.cherries);
    expect(parentLockAreaFor('DELETE', '$f/children/k1/points/e1'), ParentLockArea.cherries);
    expect(parentLockAreaFor('POST', '$f/children/k1/rewards/r1/redeem'), ParentLockArea.cherries);
    expect(parentLockAreaFor('PUT', '$f/exams/e1/result'), ParentLockArea.cherries);
    expect(parentLockAreaFor('POST', '$f/children/k1/screen-bonus'), ParentLockArea.screen);
    expect(parentLockAreaFor('POST', '$f/asks/a1/answer'), ParentLockArea.screen);
    expect(parentLockAreaFor('PUT', '$f/child-mode/exit-pin'), ParentLockArea.childMode);
    expect(parentLockAreaFor('POST', '$f/children/k1/pairing-code'), ParentLockArea.childMode);
    expect(parentLockAreaFor('POST', '$f/allowance-requests/r1/decide'), ParentLockArea.money);
    expect(parentLockAreaFor('PUT', '$f/members/u2/access'), ParentLockArea.family);
    expect(parentLockAreaFor('DELETE', '$f/members/u2'), ParentLockArea.family);
    expect(parentLockAreaFor('POST', '$f/invitations'), ParentLockArea.family);
    expect(parentLockAreaFor('DELETE', '$f/children/k1'), ParentLockArea.family);
    expect(parentLockAreaFor('DELETE', '/api/v1/me'), ParentLockArea.family);

    // Reading, everyday logging and the child's own phone are never asked.
    expect(parentLockAreaFor('GET', '$f/claims'), isNull);
    expect(parentLockAreaFor('GET', '$f/chores'), isNull);
    expect(parentLockAreaFor('POST', '$f/tasks'), isNull);
    expect(parentLockAreaFor('POST', '$f/events'), isNull);
    expect(parentLockAreaFor('DELETE', '$f/children/k1/photo'), isNull);
    expect(parentLockAreaFor('POST', '/api/v1/child/screen/request'), isNull);
    expect(parentLockAreaFor('POST', '/api/v1/child/pair'), isNull);
  });

  test('one check is good for five minutes, then it asks again', () async {
    final auth = FakeAuthenticator();
    var now = DateTime(2026, 11, 30, 18);
    final lock = _lock(auth, MemoryLockStore(), () => now);

    expect(await lock.unlock(ParentLockArea.cherries), isTrue);
    expect(auth.reasons, hasLength(1));
    now = now.add(const Duration(minutes: 4));
    expect(await lock.unlock(ParentLockArea.screen), isTrue);
    expect(auth.reasons, hasLength(1));
    now = now.add(const Duration(minutes: 2));
    expect(await lock.unlock(ParentLockArea.screen), isTrue);
    expect(auth.reasons, hasLength(2));
    expect(auth.reasons.last, _tr.parentLockReasonScreen);
  });

  test('a cancelled check stops the action and is asked again next time', () async {
    final auth = FakeAuthenticator(result: DeviceAuthResult.cancelled);
    final lock = _lock(auth, MemoryLockStore(), DateTime.now);
    expect(await lock.unlock(ParentLockArea.cherries), isFalse);
    expect(await lock.unlock(ParentLockArea.cherries), isFalse);
    expect(auth.reasons, hasLength(2));
  });

  test('a phone without a screen lock is let through', () async {
    final lock = _lock(FakeAuthenticator(result: DeviceAuthResult.unavailable), MemoryLockStore(), DateTime.now);
    expect(await lock.unlock(ParentLockArea.cherries), isTrue);
  });

  test('turning the lock off needs the phone lock; turned off it asks nothing', () async {
    final auth = FakeAuthenticator(result: DeviceAuthResult.cancelled);
    final store = MemoryLockStore();
    final lock = _lock(auth, store, DateTime.now);

    expect(await lock.setEnabled(false), isFalse);
    expect(store.enabled, isTrue);

    auth.result = DeviceAuthResult.ok;
    expect(await lock.setEnabled(false), isTrue);
    expect(store.enabled, isFalse);
    expect(auth.reasons.last, _tr.parentLockReasonOff);

    auth.result = DeviceAuthResult.cancelled;
    final before = auth.reasons.length;
    expect(await lock.unlock(ParentLockArea.cherries), isTrue);
    expect(auth.reasons, hasLength(before));
    // Resetting the exit PIN asks even with the lock off.
    expect(await lock.confirmPinReset(), isFalse);
    expect(auth.reasons.last, _tr.parentLockReasonPinReset);
  });

  test('the API client stops a guarded call that was not confirmed', () async {
    final auth = FakeAuthenticator(result: DeviceAuthResult.cancelled);
    final lock = _lock(auth, MemoryLockStore(), DateTime.now);
    final adapter = _Ok();
    final client = ApiClient(_NoTokens(), dio: Dio(BaseOptions(baseUrl: 'http://x'))..httpClientAdapter = adapter, guard: lock.allows);

    await client.dio.get<dynamic>('$f/claims');
    await expectLater(
      client.dio.post<dynamic>('$f/claims/c1/approve'),
      throwsA(isA<DioException>().having((e) => ApiClient.toApiException(e).parentLockCancelled, 'cancelled', isTrue)),
    );
    expect(adapter.paths, ['GET $f/claims']);

    auth.result = DeviceAuthResult.ok;
    await client.dio.post<dynamic>('$f/claims/c1/approve');
    expect(adapter.paths.last, 'POST $f/claims/c1/approve');
  });

  testWidgets('Güvenlik shows the switch, what it covers and warns without a screen lock', (tester) async {
    final auth = FakeAuthenticator(available: false);
    final store = MemoryLockStore();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        deviceAuthenticatorProvider.overrideWithValue(auth),
        parentLockStoreProvider.overrideWithValue(store),
      ],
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
        home: const ParentLockScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Ebeveyn kilidi'), findsOneWidget);
    expect(find.text('Kiraz onayı, görevi işaretleme, geri alma'), findsOneWidget);
    expect(find.byKey(const Key('parentLock.noScreenLock')), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('parentLock.toggle'))).value, isTrue);

    auth.result = DeviceAuthResult.cancelled;
    await tester.tap(find.byKey(const Key('parentLock.toggle')));
    await tester.pumpAndSettle();
    expect(store.enabled, isTrue);
    expect(find.text('Telefon kilidi doğrulanmadı, hiçbir şey değişmedi.'), findsOneWidget);

    auth.result = DeviceAuthResult.ok;
    await tester.tap(find.byKey(const Key('parentLock.toggle')));
    await tester.pumpAndSettle();
    expect(store.enabled, isFalse);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('parentLock.toggle'))).value, isFalse);
  });
}
