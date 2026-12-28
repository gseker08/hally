import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/features/privacy/consents.dart';
import 'package:hally/features/privacy/privacy_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:hally/router.dart';

/// The server's side of the consent sheet: Elif has no health consent yet, and giving it succeeds.
class _ConsentServer implements HttpClientAdapter {
  final given = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (requestStream != null) await requestStream.drain<void>();
    ResponseBody json(int status, Object body) =>
        ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
    if (options.path == '/api/v1/me/consents') {
      return json(200, {
        'ai': null,
        'health': [
          {'familyId': 'f1', 'childId': 'c1', 'name': 'Elif', 'isElder': false, 'state': 'none'},
        ],
        'history': [],
      });
    }
    given.add(options.path);
    return json(200, {});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  // In the app the router depends on the API client, and the API client on the consent prompt. Reading the router
  // through the prompt's own ref was a dependency loop: debug builds threw, the sheet never opened, and adding a
  // child's medicine showed "Bir şeyler ters gitti".
  testWidgets('the health consent sheet opens although the router depends on the API client', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        privacyInfoProvider.overrideWith((ref) async => const PrivacyInfo(aiProviderNoTraining: false, originalsRetentionDays: 30)),
        consentPromptProvider.overrideWith((ref) => (ask, bare) => promptConsent(ref, ask, bare)),
        routerProvider.overrideWith((ref) {
          ref.watch(apiClientProvider);
          return GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home')))]);
        }),
      ],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp.router(
          locale: const Locale('tr'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: ref.watch(routerProvider),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(tester.element(find.text('home')));
    final server = _ConsentServer();
    final bare = Dio()..httpClientAdapter = server;
    final prompt = container.read(apiClientProvider).consentPrompt!;
    final again = prompt(const ConsentAsk('health.consent_required', 'c1'), bare);
    await tester.pumpAndSettle();

    expect(find.text('Elif · Sağlık'), findsOneWidget);
    await tester.tap(find.byKey(const Key('healthConsent.tick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('healthConsent.accept')));
    await tester.pumpAndSettle();

    expect(await again, isTrue);
    expect(server.given, ['/api/v1/families/f1/children/c1/health-consent']);
  });
}
