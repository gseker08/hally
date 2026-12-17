import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/analytics/analytics.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/demo/demo_scan_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/family/join_family_screen.dart';
import 'package:hally/features/onboarding/trust_screen.dart';
import 'package:hally/features/onboarding/welcome_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Families implements FamilyRepository {
  @override
  Future<InvitationPreview> preview(String token) async =>
      const InvitationPreview(familyName: 'Şeker', invitedBy: 'Güler', status: 'pending');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(GoRouter router, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => null),
        familyRepositoryProvider.overrideWithValue(_Families()),
        analyticsProvider.overrideWithValue(DebugAnalytics()),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: buildHallyTheme(brightness),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => RepaintBoundary(child: child!),
        routerConfig: router,
      ),
    );

GoRouter _router(String initial) => GoRouter(initialLocation: initial, routes: [
      GoRoute(path: '/welcome', builder: (context, _) => Scaffold(
            body: Center(
              child: TextButton(key: const Key('welcome.join'), onPressed: () => context.push('/join'), child: const Text('Davet linkim var')),
            ),
          )),
      GoRoute(path: '/start', builder: (_, __) => const WelcomeScreen()),
      GoRoute(path: '/trust', builder: (_, __) => const TrustScreen()),
      GoRoute(path: '/demo', builder: (_, __) => const DemoScanScreen()),
      GoRoute(path: '/sign-in', builder: (_, __) => Scaffold(appBar: AppBar(), body: const Text('SIGN-IN'))),
      GoRoute(path: '/join', builder: (_, __) => const EnterInviteScreen()),
      GoRoute(path: '/i/:token', builder: (_, s) => JoinFamilyScreen(token: s.pathParameters['token']!)),
    ]);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// With SHOTS=dir, saves a PNG of the screen for review.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts() async {
  if (Platform.environment['SHOTS'] == null) return;
  Future<void> family(String name, List<String> files) async {
    final loader = FontLoader(name);
    for (final f in files) {
      loader.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await loader.load();
  }

  await family('Figtree', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf']);
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('the invite code screen has a back arrow that returns to Welcome', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_router('/welcome')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('welcome.join')));
    await tester.pumpAndSettle();
    expect(find.text('Aileye katıl'), findsOneWidget);
    expect(find.byKey(const Key('join.back')), findsOneWidget);
    await _shot(tester, '1-kod-ekrani');

    await tester.tap(find.byKey(const Key('join.back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome.join')), findsOneWidget);
  });

  testWidgets('Devam opens the invite, and back returns to the code screen', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_router('/welcome')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('welcome.join')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'abc123');
    await tester.tap(find.text('Devam'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('join.accept')), findsOneWidget);
    await _shot(tester, '2-davet-ekrani');

    await tester.tap(find.byKey(const Key('join.back')));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('an invite opened from a link (nothing behind it) goes back to Welcome', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_router('/i/abc123')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('join.back')), findsOneWidget);

    await tester.tap(find.byKey(const Key('join.back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome.join')), findsOneWidget);
  });

  testWidgets('dark theme', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_router('/join'), brightness: Brightness.dark));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('join.back')), findsOneWidget);
    await _shot(tester, '3-kod-ekrani-koyu');
  });

  testWidgets('the intro steps (Başla → güven → örnek → giriş) each go back one step', (tester) async {
    // Wider than a phone: the test font is much wider than the app's, and Welcome's sample cards do not wrap.
    tester.view.physicalSize = const Size(1800, 2600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_router('/start')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('welcome.start')));

    await tester.tap(find.byKey(const Key('welcome.start')));
    await tester.pumpAndSettle();
    expect(find.byType(TrustScreen), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await _shot(tester, '4-guven');
    await tester.tap(find.byKey(const Key('trust.continue')));
    await tester.pumpAndSettle();
    expect(find.byType(DemoScanScreen), findsOneWidget);
    await _shot(tester, '5-ornek');
    await tester.tap(find.byKey(const Key('demo.skip')));
    await tester.pumpAndSettle();
    expect(find.text('SIGN-IN'), findsOneWidget);

    for (final screen in [DemoScanScreen, TrustScreen, WelcomeScreen]) {
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(screen), findsOneWidget);
    }
  });
}
