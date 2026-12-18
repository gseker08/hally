import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/widgets.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

Widget _app(Widget home) => MaterialApp(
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
    );

void main() {
  testWidgets('a refused or hidden screen says it is not open instead of "try again"', (tester) async {
    for (final status in [403, 404]) {
      await tester.pumpWidget(_app(HallyErrorState(error: ApiException(status, 'auth.forbidden', 'no'), onRetry: () {})));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key('error.closed')), findsOneWidget);
      expect(find.text('Tekrar dene'), findsNothing);
    }
  });

  testWidgets('any other failure still offers to try again', (tester) async {
    await tester.pumpWidget(_app(HallyErrorState(error: ApiException(500, null, 'boom'), onRetry: () {})));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('error.closed')), findsNothing);
    expect(find.text('Tekrar dene'), findsOneWidget);
  });
}
