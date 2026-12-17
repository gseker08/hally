import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/assistant/voice_input.dart';
import 'package:hally/features/bedtime/bedtime.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/calls/kid_call.dart';
import 'package:hally/features/easy_mode/easy_mode.dart';
import 'package:hally/features/easy_mode/easy_needs.dart';
import 'package:hally/features/medications/medications_repository.dart';
import 'package:hally/features/messages/kid_chats.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Api implements EasyApi {
  final calls = <String>[];
  var list = <EasyNeed>[];

  @override
  Future<EasyHome> home() async => EasyHome(
        personId: 'e1',
        firstName: 'Hasan',
        checkInBy: '10:00',
        checkedIn: true,
        consent: 'given',
        mood: 'Good',
        moodAt: DateTime(2026, 12, 14, 9, 13),
        medications: [
          EasyMedication(id: 'm1', name: 'Akşam ilacı', dose: '1 tablet', today: [DoseSlot(time: '20:00', at: DateTime.now().add(const Duration(minutes: 20)))]),
        ],
      );

  @override
  Future<List<EasyNeed>> needs() async => List.of(list);

  @override
  Future<List<EasyNeed>> addNeed(String text, {bool neededToday = false, bool health = false}) async {
    calls.add('need $text $neededToday $health');
    for (final t in text.split(', ')) {
      list.add(EasyNeed(id: 'n${list.length + 1}', text: t, neededToday: neededToday, health: health));
    }
    return List.of(list);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Voice implements VoiceInput {
  void Function(String)? _onDone;

  void say(String words) {
    final done = _onDone;
    _onDone = null;
    done?.call(words);
  }

  @override
  Future<bool> ensureReady() async => true;

  @override
  Future<void> listen({required String localeId, required void Function(String words) onText, required void Function(String words) onDone}) async =>
      _onDone = onDone;

  @override
  Future<void> stop() async => say('');

  @override
  Future<void> cancel() async => _onDone = null;
}

class _Speaker implements StorySpeaker {
  final said = <String>[];

  @override
  Future<void> speak(String text, {required String language, required void Function() onDone}) async {
    said.add(text);
    onDone();
  }

  @override
  Future<void> stop() async {}
}

final _root = GlobalKey();

Widget _app(_Api api, {_Voice? voice, _Speaker? speaker, Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        easyApiProvider.overrideWithValue(api),
        voiceInputProvider.overrideWithValue(voice ?? _Voice()),
        storySpeakerProvider.overrideWithValue(speaker ?? _Speaker()),
        kidChatListProvider.overrideWith((ref) async => const ChatList(chats: [], totalUnread: 0)),
        kidCallContactsProvider.overrideWith((ref) async => const [
              CallContact(to: 'u1', party: CallParty(identity: 'u1', name: 'Güler Şeker', kind: 'User')),
              CallContact(to: 'u2', party: CallParty(identity: 'u2', name: 'Mert', kind: 'User')),
            ]),
      ],
      child: MaterialApp(
        builder: (context, child) => RepaintBoundary(key: _root, child: child),
        theme: buildHallyTheme(brightness),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(builder: (context, ref, _) {
          final home = ref.watch(easyHomeProvider).value;
          return home == null ? const SizedBox() : EasyHomeView(home: home, onHelp: () async {});
        }),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// With SHOTS=dir, saves a PNG of the screen for review.
Future<void> _shot(WidgetTester tester, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_root));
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
  const emoji = '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf';
  if (File(emoji).existsSync()) await family('Noto Color Emoji', [emoji]);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('İhtiyacım var: tiles and voice, Ne zaman lazım?, Ailene haber verdim, then who brings it', (tester) async {
    _phone(tester);
    final api = _Api();
    final voice = _Voice();
    await tester.pumpWidget(_app(api, voice: voice));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('easy.needs')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await _shot(tester, 'kolay-0-ana-ekran-bos');

    await tester.tap(find.byKey(const Key('easy.needs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('easy.needsAdd')), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.needs.tile.diaper')));
    await tester.pumpAndSettle();
    // "Ekmek" by voice, the way the board shows it.
    await tester.tap(find.byKey(const Key('easy.needs.say')));
    await tester.pumpAndSettle();
    voice.say('ekmek lazım');
    await tester.pumpAndSettle();
    expect(find.text('Ekle (2)'), findsOneWidget);
    await _shot(tester, 'kolay-2-neye-ihtiyacin-var');

    await tester.tap(find.byKey(const Key('easy.needs.add')));
    await tester.pumpAndSettle();
    expect(find.text('Ne zaman lazım?'), findsOneWidget);
    await _shot(tester, 'kolay-3-ne-zaman');
    await tester.tap(find.byKey(const Key('easy.needs.today')));
    await tester.pumpAndSettle();
    expect(api.calls, ['need Bez, Ekmek true false']);
    expect(find.text('Ailene haber verdim'), findsOneWidget);
    await _shot(tester, 'kolay-4-haber-verdim');
    await tester.tap(find.byKey(const Key('easy.needs.done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('easy.needsAdd')), findsNothing);

    // Mert takes the bread; the home row and the list say so.
    api.list = [
      const EasyNeed(id: 'n1', text: 'Bez', neededToday: true, state: 'Taken', by: 'Mert'),
      const EasyNeed(id: 'n2', text: 'Ekmek', neededToday: true),
      EasyNeed(id: 'n3', text: 'Meyve', state: 'Bought', by: 'Selin', at: DateTime.now()),
    ];
    final container = ProviderScope.containerOf(tester.element(find.byKey(const Key('easy.home'))));
    container.invalidate(easyNeedsProvider);
    await tester.pumpAndSettle();
    expect(find.text('Bez · Getirecek: Mert · bugün'), findsOneWidget);
    await _shot(tester, 'kolay-1-ana-ekran');
    await tester.tap(find.byKey(const Key('easy.needs')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('easy.needsList')), findsOneWidget);
    expect(find.text('Aldı: Selin ✓'), findsOneWidget);
    await _shot(tester, 'kolay-5-ihtiyaclarim');
  });

  testWidgets('dark mode', (tester) async {
    _phone(tester);
    final api = _Api();
    await tester.pumpWidget(_app(api, brightness: Brightness.dark));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('easy.needs')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.needs')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.needs.tile.bread')));
    await tester.pumpAndSettle();
    await _shot(tester, 'kolay-koyu-neye-ihtiyacin-var');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
