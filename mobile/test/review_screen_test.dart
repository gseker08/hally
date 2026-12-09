import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/capture/capture_models.dart';
import 'package:hally/features/capture/capture_repository.dart';
import 'package:hally/features/capture/review_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _FakeCaptureRepository implements CaptureRepository {
  final approved = <String>[];
  final rejected = <String>[];
  final edits = <String, ProposalEdits>{};

  @override
  Future<void> approve(String familyId, String proposalId, ProposalEdits edits) async {
    approved.add(proposalId);
    this.edits[proposalId] = edits;
  }

  @override
  Future<void> reject(String familyId, String proposalId) async => rejected.add(proposalId);

  @override
  Future<List<Proposal>> pending(String familyId) async => const [];

  @override
  Future<CaptureResult> captureImage(String familyId, List<int> bytes, String fileName, String contentType, {required String source}) =>
      throw UnimplementedError();

  @override
  Future<CaptureResult> captureText(String familyId, String text, {String source = 'Text'}) => throw UnimplementedError();

  @override
  Future<CaptureResult> retry(String familyId, String captureId) => throw UnimplementedError();

  @override
  Future<CaptureResult> captureBundle(String familyId,
          {String? text, List<CaptureUpload> files = const [], List<String> childIds = const [], required String source}) =>
      throw UnimplementedError();
}

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

final _proposals = [
  Proposal.fromJson({
    'id': 'p1',
    'kind': 'CreateTask',
    'status': 'Pending',
    'payload': {'title': 'Kırmızı tişört giydir', 'date': '2026-11-13', 'needsInfo': <String>[], 'confidence': 'high'},
  }),
  Proposal.fromJson({
    'id': 'p2',
    'kind': 'CreateEvent',
    'status': 'Pending',
    'payload': {'title': 'Okul gezisi', 'date': null, 'needsInfo': ['date'], 'confidence': 'medium'},
  }),
];

Widget _app(_FakeCaptureRepository repo) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        captureRepositoryProvider.overrideWithValue(repo),
        pendingProposalsProvider('f1').overrideWith((ref) async => _proposals),
        familyProvider('f1').overrideWith((ref) async => const FamilyDetails(
              id: 'f1',
              name: 'Yılmaz',
              timeZoneId: 'Europe/Istanbul',
              members: [FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner')],
            )),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ReviewScreen(),
      ),
    );

void main() {
  testWidgets('big cards: the trust band, a clear suggestion and one with a missing date', (tester) async {
    await tester.pumpWidget(_app(_FakeCaptureRepository()));
    await tester.pumpAndSettle();

    expect(find.text('Hally bunları buldu'), findsOneWidget);
    expect(find.text('Senin onayın olmadan hiçbir şey eklenmez.'), findsOneWidget);
    expect(find.text('Kırmızı tişört giydir'), findsOneWidget);
    expect(find.text('Okul gezisi'), findsOneWidget);
    expect(find.text('Emin: yüksek'), findsOneWidget);

    // No date: an orange "missing" chip, Hally's question and no plain approve button. No date is made up.
    expect(find.byKey(const Key('review.card.p2.missing')), findsOneWidget);
    expect(find.text('Eksik: tarih'), findsOneWidget);
    expect(find.text('Evet, yarın 20:00\'de hatırlat'), findsOneWidget);
    expect(find.byKey(const Key('review.approve.p2')), findsNothing);
    expect(find.byKey(const Key('review.card.p2.pickTime')), findsOneWidget);

    // The bulk bar counts only the clear one.
    expect(find.text('1 öneriyi onayla'), findsOneWidget);
    // Hally does not choose who does it.
    expect(find.text('Kime?'), findsOneWidget);
  });

  testWidgets('approve all only sends clear items, after the undo window', (tester) async {
    final repo = _FakeCaptureRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('review.approveAll')));
    await tester.pump();
    expect(repo.approved, isEmpty, reason: '"Geri al" is still possible');
    expect(find.byKey(const Key('review.done.p1')), findsOneWidget);
    expect(find.byKey(const Key('review.undo.p1')), findsOneWidget);

    await tester.pump(reviewUndoWindow);
    await tester.pumpAndSettle();
    expect(repo.approved, ['p1']);
    expect(find.byKey(const Key('review.undo.p1')), findsNothing);
    expect(find.text('Okul gezisi'), findsOneWidget);
  });

  testWidgets('the suggestion approves with tomorrow 20:00', (tester) async {
    tester.view.physicalSize = const Size(1170, 3600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _FakeCaptureRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('review.card.p2.suggest')));
    await tester.tap(find.byKey(const Key('review.card.p2.suggest')));
    await tester.pump(reviewUndoWindow);
    await tester.pumpAndSettle();
    expect(repo.approved, ['p2']);
    final tomorrow = DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1));
    expect(repo.edits['p2']?.date, '${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}');
    expect(repo.edits['p2']?.time, '20:00');
  });

  testWidgets('skip can be undone; otherwise it rejects', (tester) async {
    final repo = _FakeCaptureRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('review.card.p1.skip')));
    await tester.pump();
    expect(find.text('Kırmızı tişört giydir · atlandı'), findsOneWidget);
    await tester.tap(find.byKey(const Key('review.undo.p1')));
    await tester.pump(reviewUndoWindow);
    await tester.pumpAndSettle();
    expect(repo.rejected, isEmpty);
    expect(find.byKey(const Key('review.card.p1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('review.card.p1.skip')));
    await tester.pump(reviewUndoWindow);
    await tester.pumpAndSettle();
    expect(repo.rejected, ['p1']);
  });

  testWidgets('"Tek tek bakayım" hides the bulk bar; all decided shows the done bar', (tester) async {
    final repo = _FakeCaptureRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('review.oneByOne')));
    await tester.pump();
    expect(find.byKey(const Key('review.approveAll')), findsNothing);

    await tester.tap(find.byKey(const Key('review.approve.p1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('review.card.p2.skip')));
    await tester.pump(reviewUndoWindow);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('review.allDone')), findsOneWidget);
    expect(find.text('Hepsi tamam. Bugün güncellendi.'), findsOneWidget);
  });

  testWidgets('a decision still in its undo window is sent when the screen closes', (tester) async {
    final repo = _FakeCaptureRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('review.approve.p1')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(repo.approved, ['p1']);
  });
}
