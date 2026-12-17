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
import 'package:hally/core/design/tokens.dart';
import 'package:hally/features/family/children.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/home/family_today.dart';
import 'package:hally/features/home/today_screen.dart' show TaskTile;
import 'package:hally/core/design/widgets.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/planning/planning_repository.dart';
import 'package:hally/features/planning/tasks_screen.dart';
import 'package:hally/features/points/cherry_chores_today.dart';
import 'package:hally/features/points/points_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe Yılmaz', role: 'Owner'),
    FamilyMember(userId: 'u2', displayName: 'Mert Yılmaz', role: 'Parent'),
  ],
  children: [
    ChildProfile(id: 'c1', firstName: 'Elif', color: 'sky'),
    ChildProfile(id: 'c2', firstName: 'Can', color: 'mint'),
  ],
);

/// What the server sends a caregiver who looks after Can only: Can, and the tasks that are theirs or Can's.
const _caregiverFamily = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe Yılmaz', role: 'Owner'),
    FamilyMember(userId: 'u3', displayName: 'Zeynep Kaya', role: 'Caregiver'),
  ],
  children: [ChildProfile(id: 'c2', firstName: 'Can', color: 'mint')],
);

const _caregiverTasks = [
  TaskItem(id: 't3', title: 'Can\'ı servise bırak', allDay: true, state: 'Open', assigneeUserId: 'u3'),
  TaskItem(id: 't4', title: 'Can\'ın ödevine bak', allDay: true, state: 'Open', childIds: ['c2']),
];

class _FakePoints implements PointsRepository {
  final calls = <String>[];
  final chores = const [
    Chore(id: 'room', title: 'Odanı topla', points: 5, childId: 'c1'),
    Chore(id: 'draw', title: 'Resim çiz', points: 10, childId: 'c1'),
    Chore(id: 'cat', title: 'Kediyi besle', points: 2, childId: 'c2'),
  ];
  final ticked = <String, Map<String, String>>{'c1': {}, 'c2': {'cat': 'e-cat'}};

  PointsBoard get _board => PointsBoard(
        chores: chores,
        children: [for (final c in ['c1', 'c2']) ChildPoints(childId: c, doneToday: Map.of(ticked[c]!))],
      );

  @override
  Future<PointsBoard> board(String familyId) async => _board;

  @override
  Future<PointsBoard> done(String familyId, String childId, String choreId) async {
    calls.add('done $childId $choreId');
    ticked[childId]![choreId] = 'e-$choreId';
    return _board;
  }

  @override
  Future<PointsBoard> undo(String familyId, String childId, String entryId) async {
    calls.add('undo $childId $entryId');
    ticked[childId]!.removeWhere((_, v) => v == entryId);
    return _board;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _parentTasks = [
  TaskItem(id: 't1', title: 'Faturayı öde', allDay: true, state: 'Open', assigneeUserId: 'u2'),
  TaskItem(id: 't2', title: 'Veli formunu imzala', allDay: true, state: 'Open', assigneeUserId: 'u1'),
];

class _NoTasks implements PlanningRepository {
  @override
  Future<List<TaskItem>> tasks(String familyId, {required String state}) async => state == 'Open' ? _parentTasks : const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _app(Widget home, _FakePoints repo, {Brightness brightness = Brightness.light, bool caregiver = false}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => caregiver ? _caregiverFamily : _family),
        if (caregiver) isCaregiverProvider.overrideWithValue(true),
        pointsRepositoryProvider.overrideWithValue(repo),
        planningRepositoryProvider.overrideWithValue(_NoTasks()),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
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
        home: home,
      ),
    );

/// The part of Today this change touches: the rings, the child chips and "Kiraz görevleri".
class _TodayPart extends StatelessWidget {
  const _TodayPart();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(HallySpace.md),
            children: [
              const FamilyTodayCard(familyId: 'f1', data: TodayData(overdue: [], dueToday: _parentTasks, events: [], waiting: [])),
              const SizedBox(height: HallySpace.md),
              const ChildFilterBar(familyId: 'f1', padding: EdgeInsets.zero),
              Builder(builder: (context) => HallySectionHeader(title: 'Bugün yapılacaklar', color: HallyModule.tasks, count: _parentTasks.length)),
              for (final t in _parentTasks) TaskTile(task: t, familyId: 'f1', color: HallyColors.mint),
              const CherryChoresSection(familyId: 'f1'),
            ],
          ),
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

  await family('Figtree', [for (final w in [400, 500, 600, 700]) 'assets/fonts/Figtree-$w.ttf']);
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
  await family('Bricolage Grotesque', [for (final w in [600, 700, 800]) 'assets/fonts/BricolageGrotesque-$w.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('today: cherry chores from Kirazlar show and tick, and fill the child ring', (tester) async {
    _phone(tester);
    final repo = _FakePoints();
    await tester.pumpWidget(_app(const _TodayPart(), repo));
    await tester.pumpAndSettle();

    expect(find.text('Kiraz görevleri'), findsOneWidget);
    expect(find.text('Odanı topla'), findsOneWidget);
    expect(find.text('Resim çiz'), findsOneWidget);
    expect(find.text('Kediyi besle'), findsOneWidget);
    // Elif: 0 of 2 chores done; Can: 1 of 1.
    expect(find.bySemanticsLabel('Elif, 0/2 bitti'), findsOneWidget);
    expect(find.bySemanticsLabel('Can, 1/1 bitti'), findsOneWidget);
    // Parents' own tasks stay, with who they are for; the parents' rings count only them.
    expect(find.byKey(const Key('assignee.u2')), findsOneWidget);
    expect(find.byKey(const Key('assignee.u1')), findsOneWidget);
    expect(find.bySemanticsLabel('Mert, 0/1 bitti'), findsOneWidget);
    await _shot(tester, 'bugun-kiraz-gorevleri');

    // Elif's chip shows only Elif's chores.
    await tester.tap(find.byKey(const Key('childFilter.c1')));
    await tester.pumpAndSettle();
    expect(find.text('Kediyi besle'), findsNothing);
    expect(find.text('Odanı topla'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cherryChore.c1.room.check')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['done c1 room']);
    expect(find.text('🍒  Elif +5 kiraz kazandı'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cherryChore.undo')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['done c1 room', 'undo c1 e-room']);
  });

  testWidgets('caregiver: only their own and their child\'s tasks and chores', (tester) async {
    _phone(tester);
    final repo = _FakePoints()..ticked['c2'] = {};
    await tester.pumpWidget(_app(
      Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(HallySpace.md),
            children: [
              Builder(builder: (context) => HallySectionHeader(title: 'Bugün yapılacaklar', color: HallyModule.tasks, count: _caregiverTasks.length)),
              for (final t in _caregiverTasks) TaskTile(task: t, familyId: 'f1', color: HallyColors.mint),
              const CherryChoresSection(familyId: 'f1'),
            ],
          ),
        ),
      ),
      repo,
      caregiver: true,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Kediyi besle'), findsOneWidget);
    expect(find.text('Odanı topla'), findsNothing);
    expect(find.byKey(const Key('assignee.u3')), findsOneWidget);
    await _shot(tester, 'bakici-bugun');

    await tester.tap(find.byKey(const Key('cherryChore.c2.cat.check')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cherryChore.undo')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['done c2 cat', 'undo c2 e-cat']);
  });

  testWidgets('tasks: open cherry chores under Açık, ticked ones under Tamamlanan', (tester) async {
    _phone(tester);
    final repo = _FakePoints();
    await tester.pumpWidget(_app(const TasksScreen(), repo));
    await tester.pumpAndSettle();

    expect(find.text('Açık görev yok'), findsNothing);
    expect(find.text('Odanı topla'), findsOneWidget);
    expect(find.text('Resim çiz'), findsOneWidget);
    expect(find.text('Kediyi besle'), findsNothing);
    expect(find.text('Faturayı öde'), findsOneWidget);
    expect(find.byKey(const Key('assignee.u2')), findsOneWidget);
    await _shot(tester, 'gorevler-kiraz-gorevleri');

    await tester.tap(find.text('Tamamlanan'));
    await tester.pumpAndSettle();
    expect(find.text('Kediyi besle'), findsOneWidget);
    expect(find.text('Odanı topla'), findsNothing);
  });
}
