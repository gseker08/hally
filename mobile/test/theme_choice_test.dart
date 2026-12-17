import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/app_theme_mode.dart';
import 'package:hally/core/design/icons.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/home/today_screen.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/notifications/notifications_repository.dart';
import 'package:hally/features/profile/profile_screen.dart';
import 'package:hally/features/profile/theme_sheet.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _MemoryTheme implements ThemeChoiceStorage {
  AppThemeChoice stored = AppThemeChoice.system;

  @override
  Future<AppThemeChoice> read() async => stored;

  @override
  Future<void> write(AppThemeChoice choice) async => stored = choice;
}

class _Shell extends ConsumerWidget {
  const _Shell();

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        darkTheme: buildHallyTheme(Brightness.dark),
        themeMode: ref.watch(themeChoiceProvider).mode,
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open'),
                onPressed: () => showThemeSheet(context),
                child: Text(Theme.of(context).brightness.name),
              ),
            ),
          ),
        ),
      );
}

/// The real Profile screen, as the app shows it, under the user's light/dark choice.
class _ProfileApp extends ConsumerWidget {
  const _ProfileApp();

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildHallyTheme(Brightness.light),
        darkTheme: buildHallyTheme(Brightness.dark),
        themeMode: ref.watch(themeChoiceProvider).mode,
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => RepaintBoundary(child: child!),
        home: const ProfileScreen(),
      );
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

  await family('Figtree', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf'
  ]);
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
}

void main() {
  setUpAll(_loadFonts);

  test('stored names map back to a choice, unknown ones follow the phone', () {
    expect(AppThemeChoice.fromName('dark'), AppThemeChoice.dark);
    expect(AppThemeChoice.fromName('light'), AppThemeChoice.light);
    expect(AppThemeChoice.fromName(null), AppThemeChoice.system);
    expect(AppThemeChoice.fromName('xx'), AppThemeChoice.system);
    expect(AppThemeChoice.system.mode, ThemeMode.system);
  });

  test('every language names the three choices', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final text in [l10n.themeTitle, l10n.themeSystem, l10n.themeSystemBody, l10n.themeLight, l10n.themeDark]) {
        expect(text, isNotEmpty);
      }
    }
  });

  testWidgets('picking Dark, Light and Same as phone switches at once and is saved', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final storage = _MemoryTheme();
    await tester.pumpWidget(ProviderScope(
      overrides: [themeChoiceStorageProvider.overrideWithValue(storage)],
      child: const _Shell(),
    ));
    await tester.pumpAndSettle();
    expect(find.text('light'), findsOneWidget);

    Future<void> pick(String key) async {
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.text('Görünüm'), findsOneWidget);
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await pick('theme.dark');
    expect(find.text('dark'), findsOneWidget);
    expect(storage.stored, AppThemeChoice.dark);

    await pick('theme.light');
    expect(find.text('light'), findsOneWidget);
    expect(storage.stored, AppThemeChoice.light);

    // Same as phone: the phone goes dark, so Hally does too.
    await pick('theme.system');
    expect(storage.stored, AppThemeChoice.system);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(find.text('dark'), findsOneWidget);
  });

  testWidgets('a saved choice is used from the first frame', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        themeChoiceStorageProvider.overrideWithValue(_MemoryTheme()),
        initialThemeChoiceProvider.overrideWithValue(AppThemeChoice.dark),
      ],
      child: const _Shell(),
    ));
    await tester.pump();
    expect(find.text('dark'), findsOneWidget);
  });

  testWidgets('Profile shows Görünüm with the current choice and switches the whole screen', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final storage = _MemoryTheme();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        themeChoiceStorageProvider.overrideWithValue(storage),
        meProvider
            .overrideWith((ref) async => const Me(id: 'u1', displayName: 'Güler Şeker', locale: 'tr', families: [])),
        entitlementProvider.overrideWith((ref) async => Entitlement.fromJson(const {
              'plan': 'Free',
              'state': 'None',
              'sellingEnabled': false,
              'limits': <String, dynamic>{},
              'usage': <String, dynamic>{},
            })),
      ],
      child: const _ProfileApp(),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('profile.theme')), 200);
    await tester.pumpAndSettle();
    expect(find.text('Görünüm'), findsOneWidget);
    expect(find.text('Telefonla aynı'), findsOneWidget);
    await _shot(tester, '1-profil-acik');

    await tester.tap(find.byKey(const Key('profile.theme')));
    await tester.pumpAndSettle();
    await _shot(tester, '2-secim-acik');

    await tester.tap(find.byKey(const Key('theme.dark')));
    await tester.pumpAndSettle();
    expect(find.text('Koyu'), findsOneWidget);
    expect(Theme.of(tester.element(find.byKey(const Key('profile.theme')))).brightness, Brightness.dark);
    expect(storage.stored, AppThemeChoice.dark);
    await _shot(tester, '3-profil-koyu');

    await tester.tap(find.byKey(const Key('profile.theme')));
    await tester.pumpAndSettle();
    await _shot(tester, '4-secim-koyu');
  });

  testWidgets('the sun/moon on Today\'s top bar flips the look in one tap, even with a streak on a small phone',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340); // 360 dp wide
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final storage = _MemoryTheme();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        themeChoiceStorageProvider.overrideWithValue(storage),
        meProvider
            .overrideWith((ref) async => const Me(id: 'u1', displayName: 'Güler Şeker', locale: 'tr', families: [])),
        inboxProvider.overrideWith((ref) async => const Inbox(unread: 3, items: [])),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      ],
      child: Consumer(
        builder: (context, ref, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildHallyTheme(Brightness.light),
          darkTheme: buildHallyTheme(Brightness.dark),
          themeMode: ref.watch(themeChoiceProvider).mode,
          locale: const Locale('tr'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => RepaintBoundary(child: child!),
          home: Scaffold(
            body: TodayHero(
              name: 'Güler Şeker',
              data: null,
              compact: true,
              streak: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFFF4E6C4), borderRadius: BorderRadius.circular(20)),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(HallyIcons.fire, size: 16),
                  SizedBox(width: 3),
                  Text('12 gün', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                ]),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull); // nothing overflows on a 360 dp phone
    expect(find.byTooltip('Koyu temaya geç'), findsOneWidget);
    await _shot(tester, '5-bugun-acik');

    await tester.tap(find.byKey(const Key('today.theme')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(storage.stored, AppThemeChoice.dark);
    expect(find.byTooltip('Açık temaya geç'), findsOneWidget);
    await _shot(tester, '6-bugun-koyu');

    await tester.tap(find.byKey(const Key('today.theme')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(storage.stored, AppThemeChoice.light);
    await tester.pumpWidget(const SizedBox()); // stops the chat badge timer
  });
}
