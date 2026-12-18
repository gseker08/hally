import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/analytics/analytics.dart';
import 'package:hally/core/design/brand_motion.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/widgets.dart';
import 'package:hally/features/capture/capture_sheet.dart';
import 'package:hally/features/onboarding/logo_intro.dart';
import 'package:hally/features/onboarding/welcome_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _FakeIntroStore implements IntroStore {
  _FakeIntroStore(this._seen);

  bool _seen;
  int marks = 0;

  @override
  Future<bool> seen() async => _seen;

  @override
  Future<void> markSeen() async {
    marks++;
    _seen = true;
  }
}

Widget _app(Widget child, {IntroStore? store, Brightness brightness = Brightness.light, bool reduceMotion = false}) => ProviderScope(
      overrides: [if (store != null) introStoreProvider.overrideWithValue(store)],
      child: MaterialApp(
        theme: buildHallyTheme(brightness),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion, size: const Size(390, 844)),
          child: child,
        ),
      ),
    );

const _welcome = Scaffold(body: Text('welcome', key: Key('welcome')));

/// The real screen in Turkish, wrapped for screenshots (SHOTS=dir saves PNGs for review).
Widget _screen(Widget home, {required IntroStore store, Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [introStoreProvider.overrideWithValue(store), analyticsProvider.overrideWithValue(DebugAnalytics())],
      child: MaterialApp(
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
        home: home,
      ),
    );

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
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('first open plays the intro once, then shows the welcome screen', (tester) async {
    final store = _FakeIntroStore(false);
    await tester.pumpWidget(_app(const IntroGate(child: _welcome), store: store));
    await tester.pump();
    expect(find.byKey(const Key('intro.logo')), findsOneWidget);
    expect(find.byKey(const Key('welcome')), findsNothing);
    expect(store.marks, 1);

    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byKey(const Key('welcome')), findsNothing);
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome')), findsOneWidget);
    expect(find.byKey(const Key('intro.logo')), findsNothing);
  });

  testWidgets('a tap skips the intro', (tester) async {
    await tester.pumpWidget(_app(const IntroGate(child: _welcome), store: _FakeIntroStore(false)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byKey(const Key('intro.skip')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome')), findsOneWidget);
  });

  testWidgets('later opens go straight to welcome', (tester) async {
    final store = _FakeIntroStore(true);
    await tester.pumpWidget(_app(const IntroGate(child: _welcome), store: store));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome')), findsOneWidget);
    expect(find.byKey(const Key('intro.logo')), findsNothing);
    expect(store.marks, 0);
  });

  testWidgets('with reduce motion only the logo fades in, briefly', (tester) async {
    await tester.pumpWidget(_app(const IntroGate(child: _welcome), store: _FakeIntroStore(false), reduceMotion: true));
    await tester.pump();
    expect(find.byKey(const Key('intro.logo')), findsOneWidget);
    final painter = tester.widget<CustomPaint>(find.byKey(const Key('intro.logo'))).painter! as HallyIntroPainter;
    expect(painter.t, HallyIntroTiming.total); // no faces, no morph: the finished logo
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('welcome')), findsOneWidget);
  });

  for (final b in Brightness.values) {
    testWidgets('intro frames and loaders paint in ${b.name} theme', (tester) async {
      await tester.pumpWidget(_app(
        Scaffold(
          body: Column(children: [
            HallyLogoIntro(onDone: () {}, background: false),
            const HallyCherrySwing(),
            const HallyCherryFill(),
          ]),
        ),
        brightness: b,
      ));
      for (var ms = 0; ms <= 4200; ms += 150) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('loading.cherries')), findsOneWidget);
      expect(find.byKey(const Key('loading.cherryFill')), findsOneWidget);
    });
  }

  // Screens for visual review (light and dark): the intro over the real welcome screen, the join moment,
  // a loading screen and the photo-reading dialog.
  for (final b in Brightness.values) {
    final tag = b == Brightness.light ? 'acik' : 'koyu';

    testWidgets('intro keyframes over welcome ($tag)', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_screen(const IntroGate(child: WelcomeScreen()), store: _FakeIntroStore(false), brightness: b));
      await tester.pump();
      var at = 0;
      for (final ms in [300, 900, 1450, 1700, 2050, 2850, 3800]) {
        await tester.pump(Duration(milliseconds: ms - at));
        at = ms;
        await _shot(tester, 'intro-$ms-$tag');
      }
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('welcome.start')), findsOneWidget);
      await _shot(tester, 'intro-welcome-$tag');
    });

    testWidgets('join moment, loading and photo reading ($tag)', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_screen(
        Builder(builder: (context) => Scaffold(
              appBar: AppBar(title: const Text('Hally')),
              body: Center(
                child: TextButton(key: const Key('go'), onPressed: () => showFamilyJoinMoment(context), child: const Text('go')),
              ),
            )),
        store: _FakeIntroStore(true),
        brightness: b,
      ));
      await tester.tap(find.byKey(const Key('go')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));
      await _shot(tester, 'join-$tag');
      await tester.pump(const Duration(milliseconds: 2000));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('joinMoment')), findsNothing);

      await tester.pumpWidget(_screen(Scaffold(appBar: AppBar(title: const Text('Takvim')), body: const HallyLoading()),
          store: _FakeIntroStore(true), brightness: b));
      await tester.pump(const Duration(milliseconds: 300));
      await _shot(tester, 'loading-$tag');

      await tester.pumpWidget(_screen(const Scaffold(body: Center(child: CaptureProgressDialog())), store: _FakeIntroStore(true), brightness: b));
      await tester.pump(const Duration(milliseconds: 900));
      await _shot(tester, 'capture-$tag');
      await tester.pumpWidget(const SizedBox());
    });
  }
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}
