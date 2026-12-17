import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/bedtime/bedtime.dart' show StorySpeaker;
import 'package:hally/core/api/api_client.dart';
import 'package:hally/features/calls/call_controller.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/calls/kid_call.dart';
import 'package:hally/features/easy_mode/easy_messages.dart';
import 'package:hally/features/easy_mode/easy_mode.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/location/location.dart';
import 'package:hally/features/medications/medications_repository.dart';
import 'package:hally/features/messages/chat_photo.dart';
import 'package:hally/features/messages/chat_voice.dart';
import 'package:hally/features/messages/kid_chats.dart';
import 'package:image_picker/image_picker.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);

class _Easy implements EasyApi {
  @override
  Future<EasyHome> home() async => EasyHome(
          personId: 'e1',
          firstName: 'Ahmet',
          checkInBy: '10:00',
          checkedIn: true,
          consent: 'given',
          medications: [
            EasyMedication(id: 'm1', name: 'Beloc', dose: '50 mg', today: [DoseSlot(time: '20:00', at: DateTime.now().add(const Duration(hours: 3)))]),
          ]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _t0 = DateTime.now().toUtc().subtract(const Duration(minutes: 40));

class _Chats implements KidChatsApi {
  _Chats({this.unread = true, this.withPhoto = false});

  final bool unread;
  final bool withPhoto;
  final sent = <(String, String)>[];
  final photos = <(String, String?)>[];
  final voices = <(String, Duration)>[];
  final read = <String>[];

  List<FamilyChatMessage> get _guler => [
        FamilyChatMessage(id: 'g0', senderUserId: '', senderChildId: 'e1', body: 'Günaydın kızım', createdAt: _t0.subtract(const Duration(hours: 20))),
        FamilyChatMessage(
            id: 'g1',
            senderUserId: 'u1',
            senderName: 'Güler Şeker',
            body: '',
            createdAt: _t0,
            voiceDurationMs: 14000,
            voiceWaveform: '1357986421357986421357986421'),
        FamilyChatMessage(
            id: 'g2',
            senderUserId: 'u1',
            senderName: 'Güler Şeker',
            body: 'Babacığım akşam 7 gibi uğrayacağım, bir şey lazım mı?',
            createdAt: _t0.add(const Duration(minutes: 2))),
        if (withPhoto)
          FamilyChatMessage(
              id: 'g3', senderUserId: 'u1', senderName: 'Güler Şeker', body: 'Bahçede çiçekler açtı', hasPhoto: true, createdAt: _t0.add(const Duration(minutes: 5))),
      ];

  @override
  Future<ChatList> chats() async => ChatList(totalUnread: unread ? 2 : 0, chats: [
        ChatSummary(key: 'u1', isFamily: false, isChild: true, otherUserId: 'u1', otherName: 'Güler Şeker', unread: unread ? 2 : 0, lastMessage: _guler.last),
        ChatSummary(
            key: 'u2',
            isFamily: false,
            isChild: true,
            otherUserId: 'u2',
            otherName: 'Mert Şeker',
            unread: 0,
            lastMessage: FamilyChatMessage(id: 'x', senderUserId: 'u2', body: 'Dede pazar maça gidiyoruz', createdAt: _t0.subtract(const Duration(days: 1)))),
      ]);

  @override
  Future<List<FamilyChatMessage>> messages(String userId, {DateTime? after}) async => after != null || userId != 'u1' ? const [] : _guler;

  @override
  Future<FamilyChatMessage> send(String userId, String body) async {
    sent.add((userId, body));
    return FamilyChatMessage(id: 's${sent.length}', senderUserId: '', senderChildId: 'e1', body: body, createdAt: DateTime.now().toUtc());
  }

  @override
  Future<FamilyChatMessage> sendVoice(String userId, List<int> bytes, Duration duration, String waveform) async {
    voices.add((userId, duration));
    return FamilyChatMessage(
        id: 'v${voices.length}', senderUserId: '', senderChildId: 'e1', body: '', createdAt: DateTime.now().toUtc(), voiceDurationMs: duration.inMilliseconds);
  }

  @override
  Future<void> markRead(String userId) async => read.add(userId);

  @override
  Future<Uint8List> voice(String userId, String messageId) async => Uint8List(0);

  @override
  Future<Uint8List> photo(String userId, String messageId) async =>
      messageId == 'g3' ? File('test/fixtures/bahce.jpg').readAsBytesSync() : (messageId.startsWith('p') ? _box : Uint8List(0));

  @override
  Future<FamilyChatMessage> sendPhoto(String userId, List<int> bytes, String fileName, String contentType, {String? caption}) async {
    photos.add((userId, caption));
    return FamilyChatMessage(
        id: 'p${photos.length}', senderUserId: '', senderChildId: 'e1', body: caption ?? '', hasPhoto: true, createdAt: DateTime.now().toUtc());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Calls implements CallsApi {
  final started = <(String, bool)>[];

  @override
  Future<CallJoin> start(String to, {bool video = true}) async {
    started.add((to, video));
    throw ApiException(503, 'call.unavailable', 'no media server in tests');
  }

  @override
  Future<List<CallInfo>> open() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Loc implements ChildLocationApi {
  _Loc({this.ask = false});

  bool ask;
  bool sharing = false;
  final answers = <bool>[];

  ChildLocation get _view => ChildLocation(sharing: sharing, ask: ask, canStop: sharing, canStart: !sharing && !ask);

  @override
  Future<ChildLocation> get() async => _view;

  @override
  Future<ChildLocation> report(Fix fix) async => _view;

  @override
  Future<ChildLocation> answer({required bool share}) async {
    answers.add(share);
    ask = false;
    sharing = share;
    return _view;
  }
}

class _NoPosition implements PositionSource {
  @override
  Future<bool> ensurePermission() async => false;

  @override
  Future<Fix?> current() async => null;

  @override
  Stream<Fix> watch({int distanceMeters = 50, Duration minGap = const Duration(seconds: 30)}) => const Stream.empty();
}

class _Reader implements StorySpeaker {
  final said = <String>[];

  @override
  Future<void> speak(String text, {required String language, required void Function() onDone}) async => said.add('$language $text');

  @override
  Future<void> stop() async {}
}

class _Recorder implements VoiceRecorder {
  @override
  Future<bool> start() async => true;
  @override
  Stream<double> get levels => const Stream.empty();
  @override
  Future<Uint8List?> stop() async => Uint8List.fromList(List.filled(1200, 7));
  @override
  Future<void> cancel() async {}
  @override
  Future<void> dispose() async {}
}

class _Watch implements Stopwatch {
  Duration now = const Duration(seconds: 6);
  @override
  Duration get elapsed => now;
  @override
  void start() {}
  @override
  void stop() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(easyHomeProvider).value;
    return home == null ? const SizedBox() : EasyHomeView(home: home, onHelp: () async {});
  }
}

final _box = File('test/fixtures/ilac-kutusu.jpg').readAsBytesSync();

final _picked = <ImageSource>[];

Future<PickedPhoto?> _pick(ImageSource source) async {
  _picked.add(source);
  return PickedPhoto(bytes: _box, fileName: 'ilac.jpg', contentType: 'image/jpeg');
}

Widget _app(Widget home, _Chats chats, {_Reader? reader, _Calls? calls, _Loc? location}) {
  final theme = buildHallyTheme(Brightness.light);
  return ProviderScope(
    overrides: [
      meProvider.overrideWith((ref) async => _me),
      careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
      easyApiProvider.overrideWithValue(_Easy()),
      activeCallsApiProvider.overrideWithValue(calls ?? _Calls()),
      childLocationApiProvider.overrideWithValue(location ?? _Loc()),
      positionSourceProvider.overrideWithValue(_NoPosition()),
      kidChatsApiProvider.overrideWithValue(chats),
      photoPickerProvider.overrideWithValue(_pick),
      easyReaderProvider.overrideWithValue(reader ?? _Reader()),
      voiceRecorderProvider.overrideWithValue(_Recorder.new),
      voiceStopwatchProvider.overrideWithValue(_Watch.new),
      kidCallContactsProvider.overrideWith((ref) async => const [
            CallContact(to: 'u1', party: CallParty(identity: 'u1', name: 'Güler Şeker', kind: 'User')),
            CallContact(to: 'u2', party: CallParty(identity: 'u2', name: 'Mert Şeker', kind: 'User')),
          ]),
      familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: [])),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('tr'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      // Kolay mod reads 15% larger (EasyShell does the same).
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.15)), child: RepaintBoundary(child: child!)),
      home: home,
    ),
  );
}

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
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('new messages show under İyiyim; the chat reads aloud, answers with a ready reply, writing and voice', (tester) async {
    _phone(tester);
    final chats = _Chats();
    final reader = _Reader();
    await tester.pumpWidget(_app(const _Host(), chats, reader: reader));
    await tester.pumpAndSettle();
    await _shot(tester, '1-ana-ekran-yeni-mesaj');

    await tester.ensureVisible(find.byKey(const Key('easy.messages.new'), skipOffstage: false));
    await tester.pumpAndSettle();
    expect(find.text('2 yeni mesaj'), findsOneWidget);
    expect(find.text('Güler yazdı'), findsOneWidget);
    expect(find.byKey(const Key('easy.messages')), findsNothing);

    // Only Güler wrote: the card opens her chat straight away.
    await tester.ensureVisible(find.byKey(const Key('easy.messages.new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.messages.new')));
    await tester.pumpAndSettle();
    await _shot(tester, '3-sohbet');
    expect(find.text('Babacığım akşam 7 gibi uğrayacağım, bir şey lazım mı?'), findsOneWidget);
    expect(find.textContaining('Dinle · 0:14'), findsOneWidget);
    expect(chats.read, contains('u1'));

    await tester.tap(find.byKey(const Key('easy.chat.read.g2')));
    await tester.pumpAndSettle();
    expect(reader.said, ['tr Güler: Babacığım akşam 7 gibi uğrayacağım, bir şey lazım mı?']);

    await tester.tap(find.byKey(const Key('easy.chat.quick.2')));
    await tester.pumpAndSettle();
    expect(chats.sent, [('u1', 'Beni ara')]);
    expect(find.byKey(const Key('easy.chat.sent')), findsOneWidget);

    await tester.tap(find.byKey(const Key('easy.chat.type')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('easy.chat.input')), 'Ekmek al yeter');
    await tester.tap(find.byKey(const Key('easy.chat.send')));
    await tester.pumpAndSettle();
    expect(chats.sent.last, ('u1', 'Ekmek al yeter'));
    expect(find.byKey(const Key('easy.chat.voice')), findsOneWidget, reason: 'after sending, the big voice button is back');

    await tester.tap(find.byKey(const Key('easy.chat.voice')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await _shot(tester, '4-sesli-mesaj-kaydi');
    expect(find.text('Konuş. Bitince sağdaki düğmeye bas.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('voice.send')));
    await tester.pumpAndSettle();
    expect(chats.voices, [('u1', const Duration(seconds: 6))]);
  });

  testWidgets('without new messages "Mesajlar" waits below; with two people it opens the list', (tester) async {
    _phone(tester);
    final chats = _Chats(unread: false);
    await tester.pumpWidget(_app(const _Host(), chats));
    await tester.pumpAndSettle();
    await _shot(tester, '0-ana-ekran-mesaj-yok');
    expect(find.byKey(const Key('easy.messages.new')), findsNothing);

    // Below the "Söyle" button, so the list may not have built it yet.
    await tester.scrollUntilVisible(find.byKey(const Key('easy.messages')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.messages')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('easy.inbox')), findsOneWidget);
    expect(find.text('Güler'), findsOneWidget);
    expect(find.text('Dede pazar maça gidiyoruz'), findsOneWidget);
  });

  testWidgets('the message list puts new messages first', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(const EasyInboxScreen(), _Chats(), calls: calls));
    await tester.pumpAndSettle();
    await _shot(tester, '2-mesajlar');
    await tester.tap(find.byKey(const Key('easy.inbox.u2.call')));
    await tester.pumpAndSettle();
    expect(calls.started, [('u2', false)]);
    expect(find.text('2 yeni'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const Key('easy.inbox.u1'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('easy.inbox.u2'))).dy));
  });

  testWidgets('"Ara" on a person or in the chat asks: sound only or video', (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(const _Host(), _Chats(), calls: calls));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('easy.call.u2')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.call.u2')));
    await tester.pumpAndSettle();
    await _shot(tester, '5-ara-secimi');
    expect(find.text('Mert nasıl aransın?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.callCancel')));
    await tester.pumpAndSettle();
    expect(calls.started, isEmpty);

    await tester.scrollUntilVisible(find.byKey(const Key('easy.messages.new')), -200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.messages.new')));
    await tester.pumpAndSettle();
    await _shot(tester, '6-sohbetten-ara');
    // In the chat, as on the child phone, both buttons call straight away.
    await tester.tap(find.byKey(const Key('easy.chat.video')));
    await tester.pumpAndSettle();
    expect(calls.started, [('u1', true)]);
  });

  testWidgets('the family asks to see the map: the relative says yes on their own phone, and can stop it', (tester) async {
    _phone(tester);
    final location = _Loc(ask: true);
    await tester.pumpWidget(_app(const _Host(), _Chats(unread: false), location: location));
    await tester.pumpAndSettle();
    await _shot(tester, '7-konum-sorusu');
    await tester.scrollUntilVisible(find.byKey(const Key('easy.location.yes')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('Ailen seni haritada görmek istiyor'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('easy.location.yes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.location.yes')));
    await tester.pumpAndSettle();
    expect(location.answers, [true]);
    expect(find.byKey(const Key('easy.location.ask')), findsNothing);

    await tester.scrollUntilVisible(find.byKey(const Key('easy.location.stop')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await _shot(tester, '8-konum-paylasiliyor');
    await tester.tap(find.byKey(const Key('easy.location.stop')));
    await tester.pumpAndSettle();
    await _shot(tester, '9-konum-durdur');
    await tester.tap(find.byKey(const Key('easy.location.stopYes')));
    await tester.pumpAndSettle();
    expect(location.answers, [true, false]);
    expect(find.byKey(const Key('easy.location.sharing')), findsNothing);

    // Stopped (or never asked): they can start it again themselves.
    await tester.scrollUntilVisible(find.byKey(const Key('easy.location.start')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await _shot(tester, '10-konumu-kendisi-ac');
    await tester.tap(find.byKey(const Key('easy.location.start')));
    await tester.pumpAndSettle();
    await _shot(tester, '11-konumu-kendisi-ac-soru');
    await tester.ensureVisible(find.byKey(const Key('easy.location.startYes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.location.startYes')));
    await tester.pumpAndSettle();
    expect(location.answers, [true, false, true]);
    expect(find.byKey(const Key('easy.location.sharing')), findsOneWidget);
  });

  testWidgets('a photo that arrives shows big and opens full screen; the relative sends one from camera or gallery', (tester) async {
    _phone(tester);
    _picked.clear();
    final chats = _Chats(withPhoto: true);
    await tester.pumpWidget(_app(const EasyChatScreen(userId: 'u1', name: 'Güler Şeker'), chats));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    await _precache(tester);
    await _shot(tester, 'foto-1-gelen-fotograf');
    expect(find.byKey(const Key('easy.photo.g3.open')), findsOneWidget);
    expect(find.text('Büyütmek için dokun'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('easy.photo.g3.open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.photo.g3.open')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat.photo.viewer')), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('easy.chat.photo')));
    await tester.pumpAndSettle();
    await _shot(tester, 'foto-2-nereden');
    expect(find.text('Fotoğrafı nereden alalım?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.photo.camera')));
    await tester.pumpAndSettle();
    await _precache(tester);
    await _shot(tester, 'foto-3-onizleme');
    expect(find.text('Kime: Güler'), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.photo.send')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();
    await _precache(tester);
    await _shot(tester, 'foto-4-gonderildi');
    expect(_picked, [ImageSource.camera]);
    expect(chats.photos, [('u1', null)]);
    expect(find.byKey(const Key('easy.chat.sent')), findsOneWidget);
  });

  testWidgets('"Yeni ilacım var": choose who, photograph the box, it goes with a note; the plan stays with the family', (tester) async {
    _phone(tester);
    _picked.clear();
    final chats = _Chats(unread: false);
    await tester.pumpWidget(_app(const _Host(), chats));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('easy.newMed')), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await _shot(tester, 'ilac-1-yeni-ilacim-var');

    await tester.tap(find.byKey(const Key('easy.newMed')));
    await tester.pumpAndSettle();
    await _shot(tester, 'ilac-2-kime');
    await tester.tap(find.byKey(const Key('easy.newMed.to.u2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.photo.gallery')));
    await tester.pumpAndSettle();
    await _precache(tester);
    await _shot(tester, 'ilac-3-onizleme');
    expect(find.byKey(const Key('easy.photo.note')), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.photo.send')));
    await tester.pumpAndSettle();
    await _shot(tester, 'ilac-4-gonderildi');
    expect(_picked, [ImageSource.gallery]);
    expect(chats.photos, [('u2', '💊 Yeni ilacım var. Planıma ekler misin?')]);
    expect(find.text('Mert fotoğrafı görünce ilacı senin planına ekleyecek.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('easy.newMed.ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('easy.newMed.sent')), findsNothing);
  });
}

/// Decodes the photos on screen so a saved shot shows them (only with SHOTS).
Future<void> _precache(WidgetTester tester) async {
  if (Platform.environment['SHOTS'] == null) return;
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pumpAndSettle();
}
