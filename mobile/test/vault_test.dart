import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/security/parent_lock.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/vault/vault.dart';
import 'package:hally/features/vault/vault_screens.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:hally/l10n/gen/app_localizations_tr.dart';

import 'parent_lock_test.dart' show FakeAuthenticator, MemoryLockStore;

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);

class _FakeVault implements VaultRepository {
  @override
  Future<List<VaultDoc>> list(String familyId) async => [
        VaultDoc(id: 'd1', title: 'Kimlik kartı', category: VaultCategory.identity, expiresOn: DateTime(2027, 1, 1), daysLeft: 20, expiring: true),
        const VaultDoc(id: 'd2', title: 'Aşı kartı', category: VaultCategory.health, childId: 'c1', onHealthCard: true),
      ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Lock implements VaultLock {
  _Lock(this.answer);

  final bool answer;
  var asked = 0;

  @override
  Future<bool> unlock(String reason) async {
    asked++;
    return answer;
  }
}

Widget _app(Widget home, _Lock lock) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        vaultRepositoryProvider.overrideWithValue(_FakeVault()),
        vaultLockProvider.overrideWithValue(lock),
        familyProvider.overrideWith((ref, id) async =>
            const FamilyDetails(id: 'f1', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: [], children: [ChildProfile(id: 'c1', firstName: 'Ela')])),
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
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('the vault asks through the parent lock, even when the parent lock is off', () async {
    final auth = FakeAuthenticator();
    final store = MemoryLockStore()..enabled = false;
    final lock = ParentVaultLock(ParentLock(authenticator: auth, store: store, l10n: () => AppLocalizationsTr()));
    expect(await lock.unlock('Belge kasasını aç'), isTrue);
    expect(auth.reasons, ['Belge kasasını aç']);
    auth.result = DeviceAuthResult.cancelled;
    expect(await lock.unlock('Belge kasasını aç'), isFalse, reason: 'the vault always asks, it does not reuse the grace');
    auth.result = DeviceAuthResult.unavailable;
    expect(await lock.unlock('Belge kasasını aç'), isTrue, reason: 'a phone without a screen lock cannot be checked');
  });

  test('an expiry push opens the document', () {
    expect(pushRoute({'kind': 'VaultExpiring', 'targetId': 'd1'}), '/vault/d1');
  });

  testWidgets('the vault stays shut until the phone lock is passed', (tester) async {
    _phone(tester);
    final lock = _Lock(false);
    await tester.pumpWidget(_app(const VaultScreen(), lock));
    await tester.pumpAndSettle();
    expect(find.text('Kasa kilitli'), findsOneWidget);
    await tester.tap(find.byKey(const Key('vault.unlock')));
    await tester.pumpAndSettle();
    expect(lock.asked, 1);
    expect(find.text('Kimlik kartı'), findsNothing);
  });

  testWidgets('unlocked, documents show with expiring ones in orange', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const VaultScreen(), _Lock(true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vault.unlock')));
    await tester.pumpAndSettle();
    expect(find.text('Kimlik kartı'), findsOneWidget);
    expect(find.text('20 gün kaldı'), findsOneWidget);
    expect(find.text('1 belgenin süresi doluyor'), findsOneWidget);
    expect(find.text('Ela · Sağlık'), findsOneWidget);
  });

  testWidgets('the health card lists the documents marked for it', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const Scaffold(body: HealthVaultSection(familyId: 'f1', childId: 'c1')), _Lock(true)));
    await tester.pumpAndSettle();
    expect(find.text('Aşı kartı'), findsOneWidget);
    expect(find.text('Kimlik kartı'), findsNothing);
  });
}
