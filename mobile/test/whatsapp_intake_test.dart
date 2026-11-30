import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/capture/capture_memory.dart';
import 'package:hally/features/capture/capture_models.dart';
import 'package:hally/features/capture/capture_repository.dart';
import 'package:hally/features/capture/chat_import_screen.dart';
import 'package:hally/features/capture/intake_screen.dart';
import 'package:hally/features/capture/review_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/privacy/ai_consent.dart';
import 'package:hally/features/share/share_intake.dart';
import 'package:hally/features/share/whatsapp_chat.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Consent implements AiConsentStorage {
  @override
  Future<bool> read() async => true;
  @override
  Future<void> write(bool granted) async {}
}

class _Repo implements CaptureRepository {
  final calls = <({String? text, int files, List<String> childIds, String source})>[];

  @override
  Future<CaptureResult> captureBundle(String familyId,
      {String? text, List<CaptureUpload> files = const [], List<String> childIds = const [], required String source}) async {
    calls.add((text: text, files: files.length, childIds: childIds, source: source));
    return const CaptureResult(id: 'c1', status: 'Extracted', failureCode: null, proposals: [], duplicatesSkipped: 0);
  }

  @override
  Future<CaptureResult> captureText(String familyId, String text, {String source = 'Text'}) => throw UnimplementedError();
  @override
  Future<CaptureResult> captureImage(String familyId, List<int> bytes, String fileName, String contentType, {required String source}) =>
      throw UnimplementedError();
  @override
  Future<CaptureResult> retry(String familyId, String captureId) => throw UnimplementedError();
  @override
  Future<List<Proposal>> pending(String familyId) async => const [];
  @override
  Future<void> approve(String familyId, String proposalId, ProposalEdits edits) async {}
  @override
  Future<void> reject(String familyId, String proposalId) async {}
}

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner')],
  children: [ChildProfile(id: 'k1', firstName: 'Elif'), ChildProfile(id: 'k2', firstName: 'Can')],
);

/// Used by local screenshot tooling.
Widget appForShots(String start, List<Override> extra) => _app(_Repo(), MemoryCaptureMemory(), start, extra);

Widget _app(_Repo repo, CaptureMemory memory, String start, List<Override> extra) {
  final router = GoRouter(initialLocation: start, routes: [
    GoRoute(path: '/capture/intake', builder: (_, __) => const IntakeScreen()),
    GoRoute(path: '/capture/chat', builder: (_, __) => const ChatGuideScreen()),
    GoRoute(path: '/capture/chat/import', builder: (_, __) => const ChatImportScreen()),
    GoRoute(path: '/capture/review', builder: (_, __) => start == '/capture/review' ? const ReviewScreen() : const Scaffold(body: Text('REVIEW'))),
  ]);
  return ProviderScope(
    overrides: [
      meProvider.overrideWith((ref) async => _me),
      familyProvider('f1').overrideWith((ref) async => _family),
      captureRepositoryProvider.overrideWithValue(repo),
      captureMemoryProvider.overrideWithValue(memory),
      aiConsentStorageProvider.overrideWithValue(_Consent()),
      ...extra,
    ],
    child: MaterialApp.router(
      routerConfig: router,
      debugShowCheckedModeBanner: false,
      theme: buildHallyTheme(Brightness.light),
      locale: const Locale('tr'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
    ),
  );
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

const _android = '''
25.11.2026 08:00 - Mesajlar ve aramalar uçtan uca şifrelidir.
25.11.2026 08:01 - Ayşe Öğretmen: Eski duyuru
28.11.2026 09:12 - Ayşe Öğretmen: Perşembe 18:00'de veli toplantımız var.
Lütfen katılın, bilgi için 0532 123 45 67
28.11.2026 09:14 - +90 555 111 22 33: <Medya dahil edilmedi>
29.11.2026 11:40 - Okul İdaresi: 3 Aralık müze gezisi ücreti 150 TL. Ayşe Öğretmen bilgi verecek.
29.11.2026 11:41 - +90 555 111 22 33: Elif'in velisi olarak teşekkürler
''';

void main() {
  group('WhatsApp chat export', () {
    test('parses Android lines, continuations, and drops system and media lines', () {
      final m = WhatsAppChat.parse(_android);
      expect(m, hasLength(4));
      expect(m[1].sender, 'Ayşe Öğretmen');
      expect(m[1].at, DateTime(2026, 11, 28, 9, 12));
      expect(m[1].text, contains('Lütfen katılın'));
      expect(m.every((x) => !x.text.contains('Medya')), isTrue);
    });

    test('parses iPhone and US formats', () {
      final ios = WhatsAppChat.parse('‎[28.11.2026 09:12:34] Ayşe: Yarın gezi var\n[28.11.2026 10:00:00] Can Baba: Tamam');
      expect(ios.map((e) => e.sender), ['Ayşe', 'Can Baba']);
      final us = WhatsAppChat.parse('11/28/26, 9:12 PM - Mom: Field trip tomorrow\n11/29/26, 12:05 AM - Dad: ok');
      expect(us.first.at, DateTime(2026, 11, 28, 21, 12));
      expect(us.last.at, DateTime(2026, 11, 29, 0, 5));
    });

    test('reads the group name from export file names', () {
      expect(WhatsAppChat.groupNameFrom('/cache/WhatsApp Chat with 3-A Veliler.txt'), '3-A Veliler');
      expect(WhatsAppChat.groupNameFrom('WhatsApp Chat - 3-A Veliler.zip'), '3-A Veliler');
      expect(WhatsAppChat.groupNameFrom('3-A Veliler ile WhatsApp Sohbeti.txt'), '3-A Veliler');
      expect(WhatsAppChat.groupNameFrom('_chat.txt'), isNull);
    });

    test('scrubs names and numbers, keeps children names, and limits the days', () {
      final scrubbed = WhatsAppChat.scrub(WhatsAppChat.parse(_android),
          now: DateTime(2026, 11, 30, 12), days: 3, personLabel: 'Kişi', numberLabel: 'numara');
      expect(scrubbed.messageCount, 3, reason: 'the 25.11 message is older than 3 days');
      expect(scrubbed.text, isNot(contains('Ayşe Öğretmen')));
      expect(scrubbed.text, isNot(contains('0532')));
      expect(scrubbed.text, isNot(contains('555')));
      expect(scrubbed.text, contains('Kişi 1'));
      expect(scrubbed.text, contains('[numara]'));
      expect(scrubbed.text, contains("Elif'in"));
      expect(scrubbed.text, contains('[28.11.2026 09:12] Kişi'));
      expect(scrubbed.namesRemoved, 2);
      expect(scrubbed.newest, DateTime(2026, 11, 29, 11, 41));

      final newer = WhatsAppChat.scrub(WhatsAppChat.parse(_android),
          now: DateTime(2026, 11, 30, 12), days: 30, after: DateTime(2026, 11, 29), personLabel: 'Kişi', numberLabel: 'numara');
      expect(newer.messageCount, 2);
    });

    test('reads the chat out of an iPhone zip', () {
      final archive = Archive()..addFile(ArchiveFile.bytes('_chat.txt', utf8.encode('[28.11.2026 09:12:34] Ayşe: Gezi var')));
      final zip = ZipEncoder().encode(archive);
      final chat = WhatsAppChat.read(zip, 'WhatsApp Chat - 4-B.zip');
      expect(chat?.groupName, '4-B');
      expect(chat?.messages.single.text, 'Gezi var');
    });

    test('splits copied messages into bubbles', () {
      final b = WhatsAppChat.bubbles('[09:12, 28.11.2026] Ayşe Öğretmen: Toplantı var\n[09:14, 28.11.2026] Ayşe Öğretmen: Kostüm\ngetirin');
      expect(b, hasLength(2));
      expect(b.first.sender, 'Ayşe Öğretmen');
      expect(b.last.text, 'Kostüm\ngetirin');
      expect(WhatsAppChat.bubbles('Yarın gezi var').single.sender, isNull);
    });
  });

  group('share mapping', () {
    test('maps chat exports, PDFs, images and text', () {
      expect(mapShared('text', '/data/cache/WhatsApp Chat with 3-A.txt', 'text/plain'), isA<SharedChatFile>());
      expect(mapShared('file', '/data/cache/WhatsApp Chat - 3-A.zip', 'application/zip'), isA<SharedChatFile>());
      expect(mapShared('file', '/data/cache/sinav.pdf', 'application/pdf'), isA<SharedPdf>());
      expect(mapShared('text', 'Yarın 10:00 gezi', null), isA<SharedText>());
      expect(mapShared('image', '/tmp/a.png', null), isA<SharedImage>());
    });
  });

  testWidgets('intake sends shared text with the chosen child and remembers it', (tester) async {
    _phone(tester);
    final repo = _Repo();
    final memory = MemoryCaptureMemory();
    await tester.pumpWidget(_app(repo, memory, '/capture/intake', [
      pendingIntakeProvider.overrideWith((ref) => const IntakeRequest([SharedText('[09:12, 28.11.2026] Ayşe Öğretmen: Perşembe veli toplantısı')], source: 'Share')),
    ]));
    await tester.pumpAndSettle();

    expect(find.text('Perşembe veli toplantısı'), findsOneWidget);
    expect(find.text('Kimin için?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('childChoice.k1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Elif için etiketlenir'), findsOneWidget);

    await tester.tap(find.byKey(const Key('intake.find')));
    await tester.pumpAndSettle();

    expect(repo.calls.single.childIds, ['k1']);
    expect(repo.calls.single.source, 'Share');
    expect(repo.calls.single.text, contains('veli toplantısı'));
    expect(await memory.lastChildIds('f1'), ['k1']);
    expect(find.text('REVIEW'), findsOneWidget);
  });

  testWidgets('chat import shows counts, sends only scrubbed text and links the group', (tester) async {
    _phone(tester);
    final dir = Directory.systemTemp.createTempSync('hally_chat');
    final now = DateTime.now();
    String line(DateTime d, String who, String text) =>
        '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} 09:00 - $who: $text';
    final file = File('${dir.path}/WhatsApp Chat with 3-A Veliler.txt')
      ..writeAsStringSync([
        line(now.subtract(const Duration(days: 40)), 'Ayşe Öğretmen', 'Eski'),
        line(now.subtract(const Duration(days: 2)), 'Ayşe Öğretmen', 'Cuma gezi var, ara 0532 123 45 67'),
        line(now.subtract(const Duration(days: 1)), 'Okul', 'Pazartesi sınav'),
      ].join('\n'));
    addTearDown(() => dir.deleteSync(recursive: true));

    final repo = _Repo();
    final memory = MemoryCaptureMemory();
    await tester.runAsync(() async {
      await tester.pumpWidget(_app(repo, memory, '/capture/chat/import', [pendingChatFileProvider.overrideWith((ref) => file.path)]));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(find.text('3-A Veliler'), findsOneWidget);
    expect(find.text('3'), findsOneWidget, reason: 'all messages in the file');
    expect(find.text('2'), findsWidgets, reason: 'messages in the last 14 days');

    await tester.tap(find.byKey(const Key('childChoice.k1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chatImport.find')));
    await tester.pumpAndSettle();

    final call = repo.calls.single;
    expect(call.source, 'ChatExport');
    expect(call.childIds, ['k1']);
    expect(call.text, isNot(contains('Ayşe')));
    expect(call.text, isNot(contains('0532')));
    expect(call.text, isNot(contains('Eski')));
    expect(call.text, contains('Pazartesi sınav'));
    final link = await memory.group('f1', '3-A Veliler');
    expect(link?.childIds, ['k1']);
    expect(link?.lastMessageAt, isNotNull);
  });
}
