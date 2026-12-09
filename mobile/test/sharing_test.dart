
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/sharing/helper_share_sheet.dart';
import 'package:hally/features/sharing/sharing_repository.dart';
import 'package:hally/features/sharing/story_card.dart';
import 'package:hally/features/sharing/weekly_card_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);


class _FakeSharing implements SharingRepository {
  var created = 0;
  final revoked = <String>[];
  final cardCalls = <(int, bool)>[];
  var links = [ActiveLink(id: 'l1', kind: 'Day', date: '2026-11-13', expiresAt: DateTime(2026, 11, 15), openCount: 2)];

  @override
  Future<HelperLink> shareTask(String familyId, String taskId) async {
    created++;
    return HelperLink(url: 'https://hally.test/s/abc', shareText: 'Ayşe seninle paylaştı: https://hally.test/s/abc', whatsAppUrl: 'https://wa.me/?text=x', expiresAt: DateTime(2026, 11, 15, 22));
  }

  @override
  Future<HelperLink> shareDay(String familyId, DateTime day) => shareTask(familyId, '');

  @override
  Future<List<ActiveLink>> active(String familyId) async => List.of(links);

  @override
  Future<void> revoke(String familyId, String linkId) async {
    revoked.add(linkId);
    links = links.where((l) => l.id != linkId).toList();
  }

  @override
  Future<WeeklySummary> weeklySummary(String familyId, {required int offset, required bool includeChildNames}) async {
    cardCalls.add((offset, includeChildNames));
    return WeeklySummary(
      weekStart: DateTime(2026, 11, 30),
      weekEnd: DateTime(2026, 12, 6),
      tasksCompleted: offset == 0 ? 27 : 0,
      eventsCount: 5,
      aiApproved: 3,
      helperCompleted: 0,
      adults: const [('Ayşe', 14), ('Mehmet', 13)],
      children: includeChildNames ? const [('Ela', 9)] : const [],
      bestDay: offset == 0 ? DateTime(2026, 12, 2) : null,
      topKind: offset == 0 ? 'Shopping' : null,
    );
  }
}

class _MemoryCelebrated implements CelebratedWeekStore {
  String? week;
  int writes = 0;

  @override
  Future<String?> read() async => week;

  @override
  Future<void> write(String weekStart) async {
    writes++;
    week = weekStart;
  }
}

Widget _app(Widget child, _FakeSharing repo) => ProviderScope(
      overrides: [meProvider.overrideWith((ref) async => _me), sharingRepositoryProvider.overrideWithValue(repo)],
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
        home: child,
      ),
    );

void main() {
  testWidgets('helper sheet creates the link once and copies the share text', (tester) async {
    final repo = _FakeSharing();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    await tester.pumpWidget(_app(
      Consumer(
        builder: (context, ref, _) => Scaffold(
          body: TextButton(
            onPressed: () => showHelperShareSheet(context, ref, subject: 'Okuldan al', create: () => repo.shareTask('f1', 't1')),
            child: const Text('open'),
          ),
        ),
      ),
      repo,
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(repo.created, 0, reason: 'nothing is created until a channel is picked');
    expect(find.textContaining('Okuldan al'), findsOneWidget);

    await tester.tap(find.byKey(const Key('helper.copy')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('helper.copy')));
    await tester.pumpAndSettle();
    expect(repo.created, 1);
    expect(copied, contains('https://hally.test/s/abc'));
  });

  testWidgets('active links can be turned off', (tester) async {
    final repo = _FakeSharing();
    await tester.pumpWidget(_app(const ShareLinksScreen(), repo));
    await tester.pumpAndSettle();
    expect(find.text('2026-11-13 günü'), findsOneWidget);
    expect(find.text('2 kez açıldı'), findsOneWidget);

    await tester.tap(find.byKey(const Key('link.l1.revoke')));
    await tester.pumpAndSettle();
    expect(repo.revoked, ['l1']);
    expect(find.text('Aktif link yok'), findsOneWidget);
  });

  testWidgets('weekly celebration: big number, micro stats, the shared card; weeks and child names reload it', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _FakeSharing();
    await tester.pumpWidget(_app(const WeeklyCardScreen(), repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly.number')), findsOneWidget);
    expect(find.text('BU HAFTA BİRLİKTE'), findsNWidgets(2), reason: 'the screen and the shared card');
    expect(find.text('Ayşe ve Mehmet · harika bir hafta'), findsOneWidget);
    expect(find.byKey(const Key('weekly.stat.bestDay')), findsOneWidget);
    expect(find.text('Çarşamba'), findsWidgets);
    expect(find.byKey(const Key('weekly.stat.topKind')), findsOneWidget);
    expect(find.text('3 öneri'), findsWidgets);
    expect(find.text('%52 / %48'), findsNothing, reason: 'no comparison between adults');
    expect(find.byKey(const Key('weekly.image')), findsOneWidget);
    expect(find.text('Yılmaz ailesinin haftası'), findsOneWidget);
    expect(find.text('Hally ile halledersin.'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('weekly.format.story')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('weekly.format.story')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly.image')), findsOneWidget);

    expect(tester.widget<IconButton>(find.byKey(const Key('weekly.next'))).onPressed, isNull);
    await tester.tap(find.byKey(const Key('weekly.prev')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly.quiet')), findsOneWidget);
    expect(find.byKey(const Key('weekly.number')), findsNothing, reason: 'a quiet week shows no zero');
    await tester.ensureVisible(find.byKey(const Key('weekly.children')));
    await tester.tap(find.byKey(const Key('weekly.children')));
    await tester.pumpAndSettle();
    expect(repo.cardCalls, [(0, false), (-1, false), (-1, true)]);
  });

  testWidgets('from the notification: confetti once per week', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = _MemoryCelebrated();
    Widget app() => ProviderScope(
          overrides: [
            meProvider.overrideWith((ref) async => _me),
            sharingRepositoryProvider.overrideWithValue(_FakeSharing()),
            celebratedWeekStoreProvider.overrideWithValue(store),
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
            home: const WeeklyCardScreen(celebrate: true),
          ),
        );
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(store.week, '2026-11-30');
    await tester.pump(const Duration(seconds: 3));
    store.writes = 0;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(store.writes, 0, reason: 'already celebrated this week');
  });

  testWidgets('weekly prompt: Sunday evening after a busy week, closable', (tester) async {
    final repo = _FakeSharing();
    await tester.pumpWidget(_app(
        Scaffold(body: ListView(children: [WeeklyStoryPrompt(familyId: 'f1', now: DateTime(2026, 12, 6, 19))])), repo));
    await tester.pumpAndSettle();
    expect(find.text('Haftanızın kartı hazır'), findsOneWidget);
    expect(find.text('Bu hafta 27 işi birlikte hallettiniz. Paylaşmak ister misin?'), findsOneWidget);

    await tester.tap(find.byKey(const Key('today.weeklyStory.close')));
    await tester.pumpAndSettle();
    expect(find.text('Haftanızın kartı hazır'), findsNothing);
  });

  testWidgets('weekly prompt: not on a weekday', (tester) async {
    await tester.pumpWidget(_app(
        Scaffold(body: ListView(children: [WeeklyStoryPrompt(familyId: 'f1', now: DateTime(2026, 12, 3, 19))])), _FakeSharing()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('today.weeklyStory')), findsNothing);
  });
}
