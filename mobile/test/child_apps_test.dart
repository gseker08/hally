import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/child_mode/child_apps.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _FakeApps implements ChildAppsRepository {
  final calls = <String>[];
  var apps = [
    const ChildApp(package: 'com.roblox.client', label: 'Roblox', rule: AppRule.blocked, pending: true),
    const ChildApp(package: 'com.google.android.youtube', label: 'YouTube', rule: AppRule.allowed, todaySeconds: 48 * 60),
    const ChildApp(package: 'com.duolingo', label: 'Duolingo', rule: AppRule.free),
  ];

  @override
  Future<List<ChildApp>> list(String familyId, String childId) async => apps;

  @override
  Future<List<ChildApp>> set(String familyId, String childId, String package, AppRule rule) async {
    calls.add('$package ${rule.api}');
    return apps = [
      for (final a in apps)
        a.package == package ? ChildApp(package: a.package, label: a.label, rule: rule, todaySeconds: a.todaySeconds) : a,
    ];
  }
}

class _FakeWeb implements ChildWebRepository {
  final calls = <String>[];
  var web = const WebSettings(sites: [ChildSite(id: 's1', domain: 'tiktok.com', allowed: false)]);

  @override
  Future<WebSettings> get(String familyId, String childId) async => web;

  @override
  Future<WebSettings> set(String familyId, String childId, {required bool safe, required bool allowListOnly}) async {
    calls.add('set $safe $allowListOnly');
    return web = WebSettings(safe: safe, allowListOnly: allowListOnly, sites: web.sites);
  }

  @override
  Future<WebSettings> add(String familyId, String childId, String domain, {required bool allowed}) async {
    calls.add('add $domain $allowed');
    return web = WebSettings(safe: web.safe, allowListOnly: web.allowListOnly, sites: [...web.sites, ChildSite(id: 's${web.sites.length + 1}', domain: domain, allowed: allowed)]);
  }

  @override
  Future<WebSettings> remove(String familyId, String childId, String siteId) async {
    calls.add('remove $siteId');
    return web = WebSettings(safe: web.safe, allowListOnly: web.allowListOnly, sites: [for (final s in web.sites) if (s.id != siteId) s]);
  }
}

Widget _app(_FakeApps repo, {_FakeWeb? web, bool sites = false, List<ChildDevice> devices = const [], Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        childDevicesProvider.overrideWith((ref, key) async => devices),
        childAppsRepositoryProvider.overrideWithValue(repo),
        childWebRepositoryProvider.overrideWithValue(web ?? _FakeWeb()),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [])),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildHallyTheme(brightness),
        builder: (context, child) => RepaintBoundary(child: child!),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChildAppsScreen(childId: 'c1', sites: sites),
      ),
    );

final _ipad = ChildDevice(id: 'd1', name: 'iPad', pairedAt: DateTime(2026, 12, 20), lastSeenAt: DateTime(2026, 12, 22), platform: 'ios');
final _tablet = ChildDevice(id: 'd2', name: 'Tablet', pairedAt: DateTime(2026, 12, 20), lastSeenAt: DateTime(2026, 12, 22), platform: 'android');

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
}

void main() {
  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? '-koyu' : '';
    testWidgets('an iPad gets a plain note on both tabs and the Screen Time steps ($brightness)', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.runAsync(_loadFonts);
      final apps = _FakeApps()..apps = [];
      await tester.pumpWidget(_app(apps, devices: [_ipad], brightness: brightness));
      await tester.pumpAndSettle();
      // No "apps appear here once the lock runs" promise that never comes true on an iPad.
      expect(find.byKey(const Key('control.iosNote')), findsOneWidget);
      expect(find.text("iPad ve iPhone'da henüz çalışmıyor"), findsOneWidget);
      expect(find.text('Çocuğun cihazında kilit açılınca uygulamalar burada görünür.'), findsNothing);
      await _shot(tester, '1-uygulamalar$suffix');

      await tester.tap(find.byKey(const Key('control.web')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('control.iosNote')), findsOneWidget);
      expect(find.byKey(const Key('web.safe')), findsOneWidget);
      await _shot(tester, '2-siteler$suffix');

      await tester.tap(find.byKey(const Key('control.iosHow')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('control.iosSteps')), findsOneWidget);
      await _shot(tester, '3-ekran-suresi-adimlari$suffix');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('an Android tablet alone shows no note', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_FakeApps(), devices: [_tablet]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('control.iosNote')), findsNothing);
    await tester.tap(find.byKey(const Key('control.web')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('control.iosNote')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('a new app push opens the child\'s apps', () {
    expect(pushRoute({'kind': 'ChildAppInstalled', 'targetId': 'c1'}), '/child/c1/apps');
    expect(pushRoute({'kind': 'ChildProtectionOff', 'targetId': 'c1'}), '/child/c1/apps?tab=web');
  });

  testWidgets('sites: harmful sites on by default, block and allow lists, allow-only mode', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final web = _FakeWeb();
    await tester.pumpWidget(_app(_FakeApps(), web: web, sites: true));
    await tester.pumpAndSettle();

    expect(find.text('Zararlı siteleri engelle'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('web.safe'))).value, isTrue);
    expect(find.text('Engellediğim siteler'), findsOneWidget);
    expect(find.text('tiktok.com'), findsOneWidget);

    await tester.tap(find.byKey(const Key('web.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('web.domain')), 'roblox.com');
    await tester.tap(find.byKey(const Key('web.domain.save')));
    await tester.pumpAndSettle();
    expect(web.calls, ['add roblox.com false']);
    expect(find.text('roblox.com'), findsOneWidget);

    await tester.tap(find.byKey(const Key('web.allowOnly')));
    await tester.pumpAndSettle();
    expect(web.calls.last, 'set true true');
    expect(find.text('İzin verdiğim siteler'), findsOneWidget);
    expect(find.text('tiktok.com'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('new apps wait on top; each app is open, closed or free', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _FakeApps();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('Yeni uygulama: Roblox'), findsOneWidget);
    expect(find.text('Bugün 48 dk'), findsOneWidget);
    expect(find.text('Süreye sayılmaz'), findsOneWidget);

    await tester.tap(find.byKey(const Key('apps.new.com.roblox.client.allow')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['com.roblox.client Allowed']);
    expect(find.text('Yeni uygulama: Roblox'), findsNothing);

    await tester.tap(find.byKey(const Key('apps.com.google.android.youtube.blocked')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'com.google.android.youtube Blocked');
    await tester.pumpWidget(const SizedBox());
  });
}
