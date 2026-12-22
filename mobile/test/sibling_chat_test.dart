import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/calls/call_controller.dart';
import 'package:hally/features/calls/call_settings_screen.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/child_mode/child_mode_repository.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/messages/chat_screen.dart';
import 'package:hally/features/messages/chats_screen.dart';
import 'package:hally/features/messages/kid_chats.dart';
import 'package:hally/features/messages/messages_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Elif', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

const _family = FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [
  FamilyMember(userId: 'u1', displayName: 'Elif Yılmaz', role: 'Owner'),
  FamilyMember(userId: 'u2', displayName: 'Murat Yılmaz', role: 'Adult'),
], children: [
  ChildProfile(id: 'c1', firstName: 'Deniz'),
  ChildProfile(id: 'c2', firstName: 'Ela', color: 'mint'),
  ChildProfile(id: 'c3', firstName: 'Can', color: 'sun'),
]);

final _t = DateTime.utc(2026, 12, 22, 15);

class _Calls implements CallsApi {
  final started = <String>[];

  @override
  Future<List<CallContact>> contacts() async =>
      [for (final to in ['family', 'child:c1']) CallContact(to: to, party: CallParty(identity: to, name: to, kind: 'Parent'))];

  @override
  Future<CallJoin> start(String to, {bool video = true}) async {
    started.add(to);
    throw ApiException(503, 'call.unavailable', 'no media server in tests');
  }

  @override
  Future<List<CallInfo>> open() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A parent's view: the children's chats come after everything else, read-only.
class _Messages implements MessagesRepository {
  final sent = <String>[];

  @override
  Future<ChatList> chats(String familyId) async => ChatList(totalUnread: 0, chats: [
        const ChatSummary(key: familyChatKey, isFamily: true, unread: 0),
        const ChatSummary(key: 'child:c1', isFamily: false, isChild: true, childId: 'c1', otherName: 'Deniz', unread: 0),
        ChatSummary(
            key: 'sib:c1:c2',
            isFamily: false,
            isSibling: true,
            childId: 'c1',
            childBId: 'c2',
            otherName: 'Deniz & Ela',
            unread: 2,
            lastMessage: FamilyChatMessage(id: 'm2', senderUserId: '', senderChildId: 'c2', senderName: 'Ela', body: 'Olur!', createdAt: _t)),
        const ChatSummary(key: siblingsChatKey, isFamily: false, isSiblingGroup: true, unread: 0),
      ]);

  @override
  Future<List<FamilyChatMessage>> messages(String familyId, String key, {DateTime? after, DateTime? before}) async => after != null
      ? const []
      : [
          FamilyChatMessage(id: 'm1', senderUserId: '', senderChildId: 'c1', senderName: 'Deniz', body: 'Oynayalım mı?', createdAt: _t),
          FamilyChatMessage(id: 'm2', senderUserId: '', senderChildId: 'c2', senderName: 'Ela', body: 'Olur!', createdAt: _t.add(const Duration(minutes: 1))),
        ];

  @override
  Future<void> markRead(String familyId, String key) async {}

  @override
  Future<FamilyChatMessage> send(String familyId, String key, String body, {String? taskId, String? eventId}) async {
    sent.add(key);
    throw StateError('parents do not write in sibling chats');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Deniz's phone: the parent, then Ela and Can, then the group.
class _KidChats implements KidChatsApi {
  final sent = <(String, String)>[];

  @override
  Future<ChatList> chats() async => ChatList(totalUnread: 1, chats: [
        const ChatSummary(key: 'u1', isFamily: false, isChild: true, otherUserId: 'u1', otherName: 'Elif Yılmaz', unread: 0),
        const ChatSummary(key: 'sib:c2', isFamily: false, isSibling: true, childId: 'c2', otherName: 'Ela', unread: 1),
        const ChatSummary(key: 'sib:c3', isFamily: false, isSibling: true, childId: 'c3', otherName: 'Can', unread: 0),
        ChatSummary(
            key: 'sib:all',
            isFamily: false,
            isSiblingGroup: true,
            unread: 0,
            lastMessage: FamilyChatMessage(id: 'g1', senderUserId: '', senderChildId: 'c3', senderName: 'Can', body: 'Pizza geldi!', createdAt: _t)),
      ]);

  @override
  Future<List<FamilyChatMessage>> messages(String userId, {DateTime? after}) async => after != null
      ? const []
      : [
          FamilyChatMessage(id: 'g1', senderUserId: '', senderChildId: 'c3', senderName: 'Can', body: 'Pizza geldi!', createdAt: _t),
          FamilyChatMessage(id: 'g2', senderUserId: '', senderChildId: 'c1', senderName: 'Deniz', body: 'Bana da ayırın 😋', createdAt: _t.add(const Duration(minutes: 1))),
          FamilyChatMessage(id: 'g3', senderUserId: '', senderChildId: 'c2', senderName: 'Ela', body: 'Geliyorum!', createdAt: _t.add(const Duration(minutes: 2))),
        ];

  @override
  Future<FamilyChatMessage> send(String userId, String body) async {
    sent.add((userId, body));
    return FamilyChatMessage(id: 'n${sent.length}', senderUserId: '', senderChildId: 'c1', senderName: 'Deniz', body: body, createdAt: _t.add(const Duration(minutes: 2)));
  }

  @override
  Future<void> markRead(String userId) async {}

  @override
  Future<Uint8List> photo(String userId, String messageId) async => Uint8List(0);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session implements ChildSessionStorage {
  @override
  Future<ChildSession?> read() async => const ChildSession(token: 't', childId: 'c1', firstName: 'Deniz', familyId: 'f1');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget child, {_Calls? calls, _Messages? messages, _KidChats? kid, Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => _family),
        activeCallsApiProvider.overrideWithValue(calls ?? _Calls()),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
        messagesRepositoryProvider.overrideWithValue(messages ?? _Messages()),
        kidChatsApiProvider.overrideWithValue(kid ?? _KidChats()),
        childSessionStorageProvider.overrideWithValue(_Session()),
        callSettingsProvider.overrideWith((ref, id) async => const CallSettings(caregiverCanCallChildren: false, childQuietHours: true)),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(brightness),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => RepaintBoundary(key: const Key('shotRoot'), child: child!),
        home: child,
      ),
    );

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

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('screens for review (SHOTS=dir)', (tester) async {
    if (Platform.environment['SHOTS'] == null) return;
    _phone(tester);
    for (final b in Brightness.values) {
      final tag = b == Brightness.light ? 'acik' : 'koyu';
      Future<void> show(Widget w, String name, {Future<void> Function()? then}) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_app(w, brightness: b));
        await tester.pumpAndSettle();
        if (then != null) await then();
        await _shot(tester, '$name-$tag');
      }

      await show(const Scaffold(body: SafeArea(child: KidFamilyPage())), '1-cocuk-ailem');
      await show(const KidChatScreen(userId: 'sib:all', name: 'Kardeşler', sibling: true, group: true), '2-cocuk-kardesler-grubu');
      await show(const ChatsScreen(), '3-ebeveyn-mesajlar', then: () async {
        await tester.drag(find.byType(ListView).first, const Offset(0, -600));
        await tester.pumpAndSettle();
      });
      await show(const ChatScreen(chatKey: 'sib:c1:c2', title: 'Deniz & Ela'), '4-ebeveyn-salt-okunur');
      await show(const CallSettingsScreen(), '5-ayar');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("a child's phone lists brothers and sisters and the group, without call buttons", (tester) async {
    _phone(tester);
    final calls = _Calls();
    await tester.pumpWidget(_app(const Scaffold(body: KidFamilyPage()), calls: calls));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('kid.siblings')), findsOneWidget);
    expect(find.text('Kardeşlerim'), findsOneWidget);
    expect(find.text('Ela'), findsOneWidget);
    expect(find.text('Kardeşler'), findsOneWidget);
    expect(find.byKey(const Key('kid.siblings.group')), findsOneWidget);
    expect(find.text('Can: Pizza geldi!'), findsOneWidget);
    // Calls stay with the grown-ups.
    expect(find.byKey(const Key('kid.call.u1')), findsOneWidget);
    expect(find.byKey(const Key('kid.call.sib:c2')), findsNothing);
    expect(find.byKey(const Key('kid.call.sib:all')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the sibling group says the parents can see it, names the sender and sends a ready answer', (tester) async {
    _phone(tester);
    final kid = _KidChats();
    await tester.pumpWidget(_app(const Scaffold(body: KidFamilyPage()), kid: kid));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('kid.chat.sib:all.write')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('kid.chat.parentsSee')), findsOneWidget);
    expect(find.text('Annen ve baban da bu sohbeti görebilir.'), findsOneWidget);
    expect(find.byKey(const Key('kid.chat.video')), findsNothing);
    expect(find.text('Can'), findsOneWidget); // the sender's name over the bubble
    expect(find.text('Oynayalım mı? 🎲'), findsOneWidget);

    await tester.tap(find.byKey(const Key('kid.chat.quick.0')));
    await tester.pumpAndSettle();
    expect(kid.sent, [('sib:all', 'Oynayalım mı? 🎲')]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("parents see the children's chats in their own section, read-only", (tester) async {
    _phone(tester);
    final messages = _Messages();
    await tester.pumpWidget(_app(const ChatsScreen(), messages: messages));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chats.siblings')), findsOneWidget);
    expect(find.text('Çocukların kendi sohbetleri'), findsOneWidget);
    expect(find.text('Deniz & Ela'), findsOneWidget);
    expect(find.text('Ela: Olur!'), findsOneWidget);
    expect(find.text('Kardeşler grubu'), findsOneWidget);
    expect(find.byKey(const Key('chat.sib:c1:c2.video')), findsNothing);
    expect(find.byKey(const Key('chat.sib:c1:c2.voice')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(const ChatScreen(chatKey: 'sib:c1:c2', title: 'Deniz & Ela'), messages: messages));
    await tester.pumpAndSettle();
    expect(find.text('Oynayalım mı?'), findsOneWidget);
    expect(find.text('Deniz'), findsOneWidget);
    expect(find.text('Ela'), findsOneWidget);
    expect(find.byKey(const Key('chat.siblingsReadOnly')), findsOneWidget);
    expect(find.byKey(const Key('chat.input')), findsNothing);
    expect(find.byKey(const Key('chat.videoCall')), findsNothing);
    expect(messages.sent, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
