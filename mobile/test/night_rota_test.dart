import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/baby/night_rota.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _guler = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _zeynep = Me(id: 'u3', displayName: 'Zeynep', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

const _people = [NightPerson('u1', 'Güler'), NightPerson('u2', 'Mert'), NightPerson('u3', 'Zeynep teyze')];
final _tonight = DateUtils.dateOnly(DateTime.now());

class _Rota implements NightRotaRepository {
  _Rota({this.parent = true});

  final bool parent;
  final swaps = <(DateTime, String)>[];
  ({NightMode mode, List<String>? order, List<String?>? byDay, String? remindAt})? saved;

  static const _order = ['u2', 'u1', 'u2', 'u1', 'u3', 'u2', 'u1'];

  NightRota _build() {
    final names = {for (final p in _people) p.userId: p.name};
    final nights = [
      for (var i = 0; i < 7; i++)
        NightItem(
            night: _tonight.add(Duration(days: i)),
            userId: i == 0 && swaps.isNotEmpty ? swaps.last.$2 : _order[i],
            name: names[i == 0 && swaps.isNotEmpty ? swaps.last.$2 : _order[i]],
            swapped: i == 0 && swaps.isNotEmpty),
    ];
    return NightRota(
      mode: NightMode.byDay,
      byDay: const ['u2', 'u1', 'u2', 'u1', 'u3', 'u2', 'u1'],
      tonight: parent ? nights.first : NightItem(night: _tonight),
      nights: parent ? nights : nights.where((n) => n.userId == 'u3').toList(),
      wakes: parent ? const [NightWakes('u1', 'Güler', 9), NightWakes('u2', 'Mert', 6)] : const [],
      people: parent ? _people : const [],
      canEdit: parent,
    );
  }

  @override
  Future<NightRota> get(String familyId) async => _build();

  @override
  Future<NightRota> save(String familyId, {required NightMode mode, List<String>? order, List<String?>? byDay, String? remindAt}) async {
    saved = (mode: mode, order: order, byDay: byDay, remindAt: remindAt);
    return _build();
  }

  @override
  Future<NightRota> swap(String familyId, DateTime night, String userId) async {
    swaps.add((night, userId));
    return _build();
  }
}

List<Override> _overrides(_Rota rota, {Me me = _guler}) => [
      meProvider.overrideWith((ref) async => me),
      nightRotaRepositoryProvider.overrideWithValue(rota),
    ];

Widget _app(List<Override> overrides, Widget home, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: overrides,
      child: RepaintBoundary(
        key: const Key('shotRoot'),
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
          routerConfig: GoRouter(routes: [
            GoRoute(path: '/', builder: (_, __) => home),
            GoRoute(path: '/night-rota', builder: (_, __) => const NightRotaScreen()),
          ]),
        ),
      ),
    );

Widget _today() => Scaffold(
      appBar: AppBar(title: const Text('Bugün')),
      body: const SingleChildScrollView(padding: EdgeInsets.fromLTRB(16, 0, 16, 16), child: NightTonightCard(familyId: 'f1')),
    );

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
    final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shotRoot')));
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
  if (File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf').existsSync()) {
    await family('Noto Color Emoji', ['/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf']);
  }
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }
}

void main() {
  setUpAll(_loadFonts);

  test('the rota reads the server answer', () {
    final r = NightRota.fromJson({
      'mode': 'Rotating',
      'order': ['u2', 'u1'],
      'byDay': [],
      'remindAt': '22:00',
      'tonight': {'night': '2027-05-03', 'userId': 'u2', 'name': 'Mert', 'swapped': false},
      'nights': [],
      'wakes': [
        {'userId': 'u1', 'name': 'Güler', 'count': 9}
      ],
      'people': [
        {'userId': 'u2', 'name': 'Mert Yılmaz'}
      ],
      'canEdit': true,
    });
    expect(r.mode, NightMode.rotating);
    expect(r.tonight.name, 'Mert');
    expect(r.nameOf('u2'), 'Mert');
    expect(r.wakes.single.count, 9);
  });

  testWidgets('tonight on Today: who, the week\'s night wakes and Değiş', (tester) async {
    _phone(tester);
    final rota = _Rota();
    await tester.pumpWidget(_app(_overrides(rota), _today()));
    await tester.pumpAndSettle();
    expect(find.text('Bu gece sıra: Mert'), findsOneWidget);
    expect(find.text('Bu hafta gece kalkmaları: Güler 9 · Mert 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('night.swap')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('night.swapTo.u1')));
    await tester.pumpAndSettle();
    expect(rota.swaps.single.$2, 'u1');
    expect(find.text('Bu gece sıra sende'), findsOneWidget);
  });

  testWidgets('parents pick Dönüşümlü people in order and save', (tester) async {
    _phone(tester);
    final rota = _Rota();
    await tester.pumpWidget(_app(_overrides(rota), const NightRotaScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Cuma'), findsWidgets);
    await tester.tap(find.text('Dönüşümlü'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('night.person.u2')));
    await tester.tap(find.byKey(const Key('night.person.u1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('night.save')));
    await tester.pumpAndSettle();
    expect(rota.saved!.mode, NightMode.rotating);
    expect(rota.saved!.order, ['u2', 'u1']);
  });

  testWidgets('a caregiver sees only her own nights and cannot edit', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_overrides(_Rota(parent: false), me: _zeynep), const NightRotaScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Senin gecelerin'), findsOneWidget);
    expect(find.byKey(const Key('night.save')), findsNothing);
    expect(find.text('Zeynep'), findsOneWidget);
    expect(find.text('Mert'), findsNothing);
  });

  for (final b in Brightness.values) {
    final suffix = b == Brightness.dark ? '-koyu' : '';
    testWidgets('night rota renders in ${b.name} mode', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Rota()), _today(), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '1-bu-gece$suffix');

      await tester.tap(find.byKey(const Key('night.swap')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-degis$suffix');
      await tester.tap(find.byKey(const Key('night.swapTo.u1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('night.tonight')));
      await tester.pumpAndSettle();
      await _shot(tester, '3-gun-gun$suffix');
      await tester.tap(find.text('Dönüşümlü'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('night.person.u2')));
      await tester.tap(find.byKey(const Key('night.person.u1')));
      await tester.tap(find.byKey(const Key('night.person.u3')));
      await tester.pumpAndSettle();
      await _shot(tester, '4-donusumlu$suffix');
    });

    testWidgets('caregiver nights render in ${b.name} mode', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_overrides(_Rota(parent: false), me: _zeynep), const NightRotaScreen(), brightness: b));
      await tester.pumpAndSettle();
      await _shot(tester, '5-bakici$suffix');
    });
  }
}
