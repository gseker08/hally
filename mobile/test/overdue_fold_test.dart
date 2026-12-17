import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/tokens.dart';
import 'package:hally/core/design/widgets.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/home/today_screen.dart' show TodayFlow;
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/planning/flow_rail.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/planning/tasks_screen.dart';
import 'package:hally/features/points/points_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

// Performance test 2026-12-11: Today folds old overdue tasks into one row, and Tasks builds only the rows on screen.

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe Yılmaz', role: 'Owner'),
    FamilyMember(userId: 'u2', displayName: 'Mert Yılmaz', role: 'Parent'),
  ],
  children: [],
);

final _today = DateTime(2026, 12, 11, 9);

/// 12 overdue tasks, oldest first (as the server sends them): 12 days late down to yesterday.
final _overdue = [
  for (var i = 12; i >= 1; i--)
    TaskItem(id: 'o$i', title: 'Ödev $i', dueAt: _today.subtract(Duration(days: i)), allDay: true, state: 'Open', assigneeUserId: i.isEven ? 'u1' : 'u2'),
];

final _dueToday = [
  TaskItem(id: 'd1', title: 'Veli formu', dueAt: DateTime(2026, 12, 11), allDay: true, state: 'Open', assigneeUserId: 'u1'),
];

final _many = [
  for (var i = 1; i <= 260; i++)
    TaskItem(id: 'm$i', title: 'Görev $i', dueAt: _today.add(Duration(hours: i)), allDay: false, state: 'Open', assigneeUserId: i.isEven ? 'u1' : 'u2'),
];

class _Planning implements PlanningRepository {
  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async => state == 'Open' ? _many : const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Points implements PointsRepository {
  @override
  Future<PointsBoard> board(String familyId) async => const PointsBoard(chores: [], children: []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(GoRouter router, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => _family),
        planningRepositoryProvider.overrideWithValue(_Planning()),
        pointsRepositoryProvider.overrideWithValue(_Points()),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      ],
      child: MaterialApp.router(
        theme: buildHallyTheme(brightness),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    );

GoRouter _router() => GoRouter(initialLocation: '/today', routes: [
      GoRoute(
        path: '/today',
        builder: (_, __) => Scaffold(
          body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(HallySpace.md), children: [
              Builder(builder: (context) => HallySectionHeader(title: 'Günün akışı', color: HallyModule.tasks, count: _overdue.length + _dueToday.length)),
              TodayFlow(familyId: 'f1', data: TodayData(overdue: _overdue, dueToday: _dueToday, events: const [], waiting: const []), chores: const [], now: _today),
            ]),
          ),
        ),
      ),
      GoRoute(path: '/tasks', builder: (_, __) => const TasksScreen()),
    ]);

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
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  test('foldOverdue keeps the newest five and counts the rest', () {
    final (shown, folded) = foldOverdue(_overdue);
    expect(shown.map((t) => t.id), ['o5', 'o4', 'o3', 'o2', 'o1']);
    expect(folded, 7);
    expect(foldOverdue(_overdue.take(5).toList()).$2, 0);
  });

  for (final b in Brightness.values) {
    testWidgets('Today: 12 overdue tasks show as the newest 5 plus one row that opens Tasks (${b.name})', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_router(), brightness: b));
      await tester.pumpAndSettle();

      expect(find.text('+7 eski geciken görev'), findsOneWidget);
      expect(find.text('Ödev 5'), findsOneWidget);
      expect(find.text('Ödev 6'), findsNothing);
      expect(find.text('Ödev 1'), findsOneWidget);
      expect(find.text('Veli formu'), findsOneWidget);
      await _shot(tester, b == Brightness.light ? '1-bugun-acik' : '2-bugun-koyu');

      await tester.tap(find.byKey(const Key('today.moreOverdue')));
      await tester.pumpAndSettle();
      expect(find.byType(TasksScreen), findsOneWidget);
    });
  }

  testWidgets('Tasks: 260 open tasks all reachable, built lazily', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(GoRouter(initialLocation: '/tasks', routes: [GoRoute(path: '/tasks', builder: (_, __) => const TasksScreen())])));
    await tester.pumpAndSettle();

    expect(find.text('Görev 1'), findsOneWidget);
    // Only what fits on screen (plus the cache) is built, not 260 cards.
    expect(find.byType(Card).evaluate().length, lessThan(40));
    await _shot(tester, '3-gorevler-ust');

    final list = find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.vertical).last;
    for (var i = 0; i < 40 && find.text('Görev 260').evaluate().isEmpty; i++) {
      await tester.drag(list, const Offset(0, -2000));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Görev 260'), findsOneWidget);
    await _shot(tester, '4-gorevler-son');
  });
}
