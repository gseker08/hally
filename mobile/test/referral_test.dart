import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/referral/referral.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _Repo implements ReferralRepository {
  ReferralInfo info = const ReferralInfo(code: 'K7MQ2R', joined: 2, giftedDays: 60, canRedeem: true);
  final tried = <String>[];

  @override
  Future<ReferralInfo> get(String familyId) async => info;

  @override
  Future<ReferralInfo> redeem(String familyId, String code) async {
    tried.add(code);
    if (code.trim().toUpperCase() != 'ABC234') throw ApiException(422, 'referral.code_invalid', 'nope');
    return info = ReferralInfo(code: 'K7MQ2R', joined: 2, giftedDays: 90, canRedeem: false, invitedBy: 'Kaya', giftUntil: DateTime(2027, 1, 5));
  }
}

Widget _app(_Repo repo) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        referralRepositoryProvider.overrideWithValue(repo),
        entitlementProvider.overrideWith((ref) async => null),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ReferralScreen(),
      ),
    );

void main() {
  testWidgets('shows the code and the gifts, and a new family can type an invite code', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('K7M Q2R'), findsOneWidget);
    expect(find.text('İkinize 1 ay Hally Plus'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('60'), findsOneWidget);

    await tester.dragUntilVisible(find.byKey(const Key('referral.redeem')), find.byType(ListView), const Offset(0, -200));
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('referral.input')), 'XYZ999');
    await tester.tap(find.byKey(const Key('referral.redeem')));
    await tester.pumpAndSettle();
    expect(find.text('Bu kod bulunamadı. Harfleri kontrol eder misin?'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('referral.input')), 'abc234');
    await tester.tap(find.byKey(const Key('referral.redeem')));
    await tester.pumpAndSettle();
    expect(repo.tried, ['XYZ999', 'abc234']);
    expect(find.text('Kod kabul edildi! 1 ay Plus sizin.'), findsOneWidget);
    expect(find.byKey(const Key('referral.input')), findsNothing, reason: 'a family uses one code');
    expect(find.text('Kaya ailesinin davetiyle katıldınız'), findsOneWidget);
    expect(find.byKey(const Key('referral.until')), findsOneWidget);
  });
}
