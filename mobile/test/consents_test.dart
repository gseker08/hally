import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/privacy/consents.dart';
import 'package:hally/features/privacy/privacy_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

Widget _app(Widget home, {List<Override> overrides = const []}) => ProviderScope(
      overrides: [
        privacyInfoProvider.overrideWith((ref) async => const PrivacyInfo(aiProviderNoTraining: false, originalsRetentionDays: 30)),
        ...overrides,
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

void main() {
  test('only the consent answers from the server open the consent sheets', () {
    expect(ConsentAsk.matches(409, 'health.consent_required'), isTrue);
    expect(ConsentAsk.matches(409, 'health.consent_declined'), isTrue);
    expect(ConsentAsk.matches(403, 'ai.consent_required'), isTrue);
    expect(ConsentAsk.matches(409, 'elder.already_taken'), isFalse);
    expect(ConsentAsk.matches(403, 'family.forbidden'), isFalse);
  });

  testWidgets('the health consent sheet needs the box ticked before "Onaylıyorum"', (tester) async {
    bool? result;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () async => result = await showHealthConsentSheet(context, name: 'Ela', isElder: false),
          child: const Text('aç'),
        ),
      ),
    )));
    await tester.tap(find.text('aç'));
    await tester.pumpAndSettle();

    expect(find.text('Ela · Sağlık'), findsOneWidget);
    expect(find.text("Ela için veli olarak sağlık bilgilerinin Hally'de tutulmasına açık onay veriyorum."), findsOneWidget);
    final accept = find.byKey(const Key('healthConsent.accept'));
    expect(tester.widget<FilledButton>(accept).onPressed, isNull);
    await tester.tap(find.byKey(const Key('healthConsent.tick')));
    await tester.pumpAndSettle();
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('Onaylarım lists who gave which consent', (tester) async {
    await tester.pumpWidget(_app(const ConsentsScreen(), overrides: [
      consentsProvider.overrideWith((ref) async => Consents(ai: DateTime(2026, 11, 24), health: [
            HealthConsentState(familyId: 'f1', childId: 'c1', name: 'Ela', isElder: false, state: 'given', mode: 'parent', at: DateTime(2026, 12, 7), byMe: true),
            HealthConsentState(familyId: 'f1', childId: 'c2', name: 'Can', isElder: false, state: 'given', mode: 'parent', at: DateTime(2026, 12, 3), byName: 'Mehmet Yılmaz'),
            const HealthConsentState(familyId: 'f1', childId: 'e1', name: 'Hatice', isElder: true, state: 'pending'),
          ])),
    ]));
    await tester.pumpAndSettle();
    expect(find.text('Yapay zekâ ile işleme'), findsOneWidget);
    expect(find.text('Ela · sağlık bilgileri'), findsOneWidget);
    expect(find.text('Sen verdin'), findsOneWidget);
    expect(find.text('Mehmet verdi'), findsOneWidget);
    expect(find.text('Hatice (yakınım)'), findsOneWidget);
    expect(find.text('Onay bekliyor'), findsOneWidget);
  });
}
