import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/security/screen_guards.dart';
import 'package:hally/features/family/invite_partner_screen.dart' show formatShortDate;
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/date_symbol_data_local.dart';

void main() {
  setUpAll(initializeDateFormatting);

  test('a date follows the order of the language; Turkish keeps its own', () {
    final d = DateTime(2027, 3, 27);
    expect(formatShortDate(d, 'tr'), '27 Mart 2027');
    expect(formatShortDate(d, 'de'), '27. März 2027');
    expect(formatShortDate(d, 'en'), 'March 27, 2027');
    expect(formatShortDate(d, 'ja'), '2027年3月27日');
  });

  for (final (role, open) in [('Owner', true), ('Caregiver', false)]) {
    testWidgets('a page for parents, opened from a link as $role', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          meProvider.overrideWith((ref) async => Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz', role: role)])),
        ],
        child: MaterialApp(
          theme: buildHallyTheme(Brightness.light),
          locale: const Locale('tr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const ParentOnly(child: Text('AYAR')),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('AYAR'), open ? findsOneWidget : findsNothing);
      expect(find.byKey(const Key('parentOnly')), open ? findsNothing : findsOneWidget);
    });
  }
}
