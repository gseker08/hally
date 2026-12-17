import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/home/widget_add.dart';
import 'package:hally/features/home/widget_pin.dart';
import 'package:hally/features/profile/profile_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:home_widget/home_widget.dart';

class _FakePins implements WidgetPinService {
  _FakePins(this.addMode, {Map<HallyHomeWidget, int>? on}) : counts = {...?on};

  final WidgetAddMode addMode;
  final Map<HallyHomeWidget, int> counts;
  final pinned = <HallyHomeWidget>[];

  @override
  Future<WidgetAddMode> mode() async => addMode;

  @override
  Future<Map<HallyHomeWidget, int>> installed() async => {...counts};

  @override
  Future<void> pin(HallyHomeWidget widget) async {
    pinned.add(widget);
    counts[widget] = (counts[widget] ?? 0) + 1;
  }
}

Widget _app(Widget home, {Brightness brightness = Brightness.light}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildHallyTheme(Brightness.light),
      darkTheme: buildHallyTheme(Brightness.dark),
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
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
    );

final _profileOverrides = [
  meProvider.overrideWith((ref) async => const Me(id: 'u1', displayName: 'Güler Şeker', locale: 'tr', families: [])),
  entitlementProvider.overrideWith((ref) async => Entitlement.fromJson(const {
        'plan': 'Free',
        'state': 'None',
        'sellingEnabled': false,
        'limits': <String, dynamic>{},
        'usage': <String, dynamic>{},
      })),
];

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

  await family('Figtree', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf'
  ]);
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('Android short and full class names and iPhone kinds match the right widget', () {
    expect(HallyHomeWidget.today.matches(HomeWidgetInfo(androidClassName: '.TodayWidgetProvider')), isTrue);
    expect(
        HallyHomeWidget.today.matches(HomeWidgetInfo(androidClassName: 'app.hally.hally.TodayWidgetProvider')), isTrue);
    expect(HallyHomeWidget.today.matches(HomeWidgetInfo(androidClassName: '.NowWidgetProvider')), isFalse);
    expect(HallyHomeWidget.now.matches(HomeWidgetInfo(iOSKind: 'NowWidget')), isTrue);
    expect(HallyHomeWidget.now.matches(HomeWidgetInfo(iOSKind: 'TodayWidget')), isFalse);
  });

  test('every language has the widget texts, with the widget name in place', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final t in [
        l10n.widgetAddTitle,
        l10n.widgetAddSubtitle,
        l10n.widgetPickTitle,
        l10n.widgetTodayName,
        l10n.widgetNowName,
        l10n.widgetGuideIos1,
        l10n.widgetGuideLock3Body,
        l10n.widgetGuideAndroid2,
        l10n.widgetHintTitle,
        l10n.widgetGuideDone,
      ]) {
        expect(t, isNotEmpty, reason: '$locale');
      }
      for (final t in [
        l10n.widgetAdded('X1'),
        l10n.widgetGuideTitle('X1'),
        l10n.widgetGuideIos4('X1'),
        l10n.widgetGuideLock4('X1'),
        l10n.widgetGuideAndroid4('X1')
      ]) {
        expect(t, contains('X1'), reason: '$locale');
      }
    }
  });

  testWidgets('no widgets on this platform: no Profile row', (tester) async {
    _phone(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [..._profileOverrides, widgetPinServiceProvider.overrideWithValue(_FakePins(WidgetAddMode.none))],
      child: _app(const ProfileScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile.addWidget')), findsNothing);
  });

  testWidgets('Android: Profile row → pick Bugün → the launcher pins it and Hally confirms', (tester) async {
    _phone(tester);
    final pins = _FakePins(WidgetAddMode.pin);
    await tester.pumpWidget(ProviderScope(
      overrides: [..._profileOverrides, widgetPinServiceProvider.overrideWithValue(pins)],
      child: _app(const ProfileScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('profile.addWidget')), 200);
    await tester.pumpAndSettle();
    expect(find.text('Ana ekrana widget ekle'), findsOneWidget);
    await _shot(tester, '1-profil');

    await tester.tap(find.byKey(const Key('profile.addWidget')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('widgetAdd.today')), findsOneWidget);
    expect(find.byKey(const Key('widgetAdd.now')), findsOneWidget);
    await _shot(tester, '2-secim-acik');

    await tester.tap(find.byKey(const Key('widgetAdd.today.add')));
    await tester.pump();
    // The system dialog pauses Hally; "Ekle" there brings it back.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(pins.pinned, [HallyHomeWidget.today]);
    expect(find.text("Bugün widget'ı ana ekrana eklendi"), findsOneWidget);
    expect(find.byKey(const Key('widgetAdd.today')), findsNothing);
    await _shot(tester, '3-eklendi');
  });

  testWidgets('a widget already on the home screen offers "Bir tane daha ekle" (dark)', (tester) async {
    _phone(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        ..._profileOverrides,
        widgetPinServiceProvider.overrideWithValue(_FakePins(WidgetAddMode.pin, on: {HallyHomeWidget.today: 1})),
      ],
      child: _app(
          Builder(
              builder: (context) => Scaffold(
                  body: Center(
                      child: TextButton(onPressed: () => showWidgetPicker(context), child: const Text('open'))))),
          brightness: Brightness.dark),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Ana ekranda var'), findsOneWidget);
    expect(find.text('Bir tane daha ekle'), findsOneWidget);
    await _shot(tester, '4-secim-koyu');
  });

  testWidgets('iPhone: "Ekle" opens the steps, with home and lock screen tabs', (tester) async {
    _phone(tester);
    final pins = _FakePins(WidgetAddMode.guideIos);
    await tester.pumpWidget(ProviderScope(
      overrides: [widgetPinServiceProvider.overrideWithValue(pins)],
      child: _app(Builder(
          builder: (context) => Scaffold(
              body: Center(child: TextButton(onPressed: () => showWidgetPicker(context), child: const Text('open')))))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('widgetAdd.now.add')));
    await tester.pumpAndSettle();
    expect(pins.pinned, isEmpty);
    expect(find.text("Şu an widget'ını ekle"), findsOneWidget);
    expect(find.text('Ana ekranda boş bir yere basılı tut'), findsOneWidget);
    await _shot(tester, '5-iphone-ana-ekran');
    await tester.tap(find.text('Kilit ekranı'));
    await tester.pumpAndSettle();
    expect(find.text('Kilit ekranında basılı tut'), findsOneWidget);
    await _shot(tester, '6-iphone-kilit');
    await tester.tap(find.byKey(const Key('widgetGuide.done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('widgetGuide')), findsNothing);
  });

  testWidgets('Android launcher without pinning: Android steps, no tabs', (tester) async {
    _phone(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [widgetPinServiceProvider.overrideWithValue(_FakePins(WidgetAddMode.guideAndroid))],
      child: _app(Builder(
          builder: (context) => Scaffold(
              body: Center(child: TextButton(onPressed: () => showWidgetPicker(context), child: const Text('open')))))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('widgetAdd.today.add')));
    await tester.pumpAndSettle();
    expect(find.text("\"Widget'lar\"a dokun"), findsOneWidget);
    expect(find.byKey(const Key('widgetGuide.place')), findsNothing);
    await _shot(tester, '7-android-adimlar');
  });

  Widget hintHost() => _app(Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: const [SizedBox(height: 40), WidgetHintCard()]),
      ));

  testWidgets('Today hint shows once, and closing it keeps it closed', (tester) async {
    _phone(tester);
    final pins = _FakePins(WidgetAddMode.pin);
    await tester
        .pumpWidget(ProviderScope(overrides: [widgetPinServiceProvider.overrideWithValue(pins)], child: hintHost()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.widgetHint')), findsOneWidget);
    await _shot(tester, '8-bugun-ipucu');
    await tester.tap(find.byKey(const Key('today.widgetHint.close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.widgetHint')), findsNothing);

    // A fresh start reads the stored answer.
    await tester.pumpWidget(const SizedBox());
    await tester
        .pumpWidget(ProviderScope(overrides: [widgetPinServiceProvider.overrideWithValue(pins)], child: hintHost()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.widgetHint')), findsNothing);
  });

  testWidgets('Today hint never shows when a Hally widget is already on the home screen', (tester) async {
    _phone(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        widgetPinServiceProvider.overrideWithValue(_FakePins(WidgetAddMode.pin, on: {HallyHomeWidget.now: 1}))
      ],
      child: hintHost(),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.widgetHint')), findsNothing);
  });
}
