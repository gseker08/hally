import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/capture/capture_memory.dart';
import 'package:hally/features/capture/capture_models.dart';
import 'package:hally/features/capture/capture_repository.dart';
import 'package:hally/features/capture/intake_screen.dart';
import 'package:hally/features/capture/review_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/privacy/ai_consent.dart';
import 'package:hally/features/share/share_intake.dart';
import 'package:hally/features/share/message_bubbles.dart';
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

void main() {
  group('message bubbles', () {
    test('splits copied messages into bubbles', () {
      final b = MessageBubbles.bubbles('[09:12, 28.11.2026] Ayşe Öğretmen: Toplantı var\n[09:14, 28.11.2026] Ayşe Öğretmen: Kostüm\ngetirin');
      expect(b, hasLength(2));
      expect(b.first.sender, 'Ayşe Öğretmen');
      expect(b.last.text, 'Kostüm\ngetirin');
      expect(MessageBubbles.bubbles('Yarın gezi var').single.sender, isNull);
    });
  });

  group('share mapping', () {
    test('maps PDFs, images and text, and ignores other files', () {
      expect(mapShared('text', '/data/cache/sohbet.txt', 'text/plain'), isNull);
      expect(mapShared('file', '/data/cache/arsiv.zip', 'application/zip'), isNull);
      expect(mapShared('file', '/data/cache/sinav.pdf', 'application/pdf'), isA<SharedPdf>());
      expect(mapShared('text', 'Yarın 10:00 gezi', null), isA<SharedText>());
      expect(mapShared('image', '/tmp/a.png', null), isA<SharedImage>());
    });

    test("leaves the app's own links to the router", () {
      expect(mapShared('url', 'hally://open/i/abc123', null), isNull);
      expect(mapShared('url', 'https://okul.example/duyuru', null), isA<SharedText>());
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
}
