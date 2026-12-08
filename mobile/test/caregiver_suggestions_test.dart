import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/approvals/approval_widgets.dart';
import 'package:hally/features/approvals/approvals.dart';
import 'package:hally/features/exams/exam_screens.dart';
import 'package:hally/features/exams/exams.dart';
import 'package:hally/features/family/caregiver_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

DateTime get _today => DateUtils.dateOnly(DateTime.now());

FamilyDetails _family({bool canPropose = true, bool canProposeDelete = false}) => FamilyDetails(
      id: 'f1',
      name: 'Yılmaz',
      timeZoneId: 'Europe/Istanbul',
      members: [
        const FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Owner'),
        FamilyMember(
            userId: 'u3', displayName: 'Ayşe', role: 'Caregiver', childIds: const ['c1'], canSeeHealth: false, canPropose: canPropose, canProposeDelete: canProposeDelete),
      ],
      children: const [ChildProfile(id: 'c1', firstName: 'Ela', color: 'sky')],
    );

class _Approvals implements ApprovalsRepository {
  _Approvals([this.pending = const []]);

  final List<PendingChange> pending;
  final calls = <String>[];

  @override
  Future<List<PendingChange>> list(String familyId) async => pending;

  @override
  Future<PendingChange> propose(String familyId, String kind, {String? targetId, Map<String, dynamic> body = const {}}) async {
    calls.add('propose $kind ${targetId ?? '-'} ${body.keys.join(',')}');
    return PendingChange(id: 'p9', kind: kind, title: 'x', requestedByUserId: 'u3', requestedByName: 'Ayşe', createdAt: DateTime.now());
  }

  @override
  Future<PendingChange> approve(String familyId, String changeId, {int? cherries}) async {
    calls.add('approve $changeId ${cherries ?? '-'}');
    return pending.firstWhere((c) => c.id == changeId);
  }

  @override
  Future<PendingChange> reject(String familyId, String changeId) async {
    calls.add('reject $changeId');
    return pending.firstWhere((c) => c.id == changeId);
  }

  @override
  Future<void> withdraw(String familyId, String changeId) async => calls.add('withdraw $changeId');
}

class _Exams implements ExamsRepository {
  final calls = <String>[];
  final exams = [
    Exam(id: 'e1', childId: 'c1', childName: 'Ela', subject: 'Matematik', date: _today.add(const Duration(days: 4)), daysLeft: 4, createdByUserId: 'u3'),
  ];

  @override
  Future<List<Exam>> list(String familyId, {String? childId}) async => exams;

  @override
  Future<Exam> get(String familyId, String examId) async => exams.first;

  @override
  Future<Exam> create(String familyId, ExamDraft draft) async {
    calls.add('create');
    return exams.first;
  }

  @override
  Future<Exam> update(String familyId, String examId, ExamDraft draft) async {
    calls.add('update');
    return exams.first;
  }

  @override
  Future<void> delete(String familyId, String examId) async => calls.add('delete');

  @override
  Future<Exam> result(String familyId, String examId, {required String outcome, int? score, int cherries = 0}) async {
    calls.add('result');
    return exams.first;
  }

  @override
  Future<void> startStudy(String familyId, String childId, String examId, {int? checkInMinutes}) async {}
}

class _FamilyRepo implements FamilyRepository {
  final calls = <String>[];

  @override
  Future<FamilyMember> setCaregiverAccess(String familyId, String userId, CaregiverAccess access) async {
    calls.add('access $userId propose=${access.canPropose} delete=${access.canProposeDelete}');
    return FamilyMember(userId: userId, displayName: 'Ayşe', role: 'Caregiver');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Widget _app(Widget home, {String me = 'u1', _Approvals? approvals, _Exams? exams, FamilyDetails? family, _FamilyRepo? familyRepo}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => Me(
            id: me,
            displayName: me == 'u1' ? 'Güler' : 'Ayşe',
            locale: 'tr',
            families: [FamilyRef(id: 'f1', name: 'Yılmaz', role: me == 'u1' ? 'Owner' : 'Caregiver')])),
        familyProvider.overrideWith((ref, id) async => family ?? _family()),
        if (familyRepo != null) familyRepositoryProvider.overrideWithValue(familyRepo),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
        approvalsRepositoryProvider.overrideWithValue(approvals ?? _Approvals()),
        examsRepositoryProvider.overrideWithValue(exams ?? _Exams()),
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
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

PendingChange _change(String id, String kind, String title, {String? targetId, Map<String, dynamic> payload = const {}}) =>
    PendingChange(id: id, kind: kind, title: title, childId: 'c1', childName: 'Ela', targetId: targetId, requestedByUserId: 'u3', requestedByName: 'Ayşe',
        createdAt: DateTime.now(), payload: payload);

void main() {
  test('suggestion pushes open Today', () {
    expect(pushRoute({'kind': 'ChangeProposed'}), '/today');
    expect(pushRoute({'kind': 'ChangeDecided'}), '/today');
  });

  testWidgets('a parent decides on the caregiver page whether they may suggest changes and deletes', (tester) async {
    _phone(tester);
    final repo = _FamilyRepo();
    await tester.pumpWidget(_app(const CaregiverScreen(familyId: 'f1', userId: 'u3'), familyRepo: repo));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.byKey(const Key('caregiver.proposeDelete')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Kayıt izinleri'), findsOneWidget);
    expect(find.text('Ekleme ve düzenleme önerebilsin'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('caregiver.propose'))).value, isTrue);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('caregiver.proposeDelete'))).value, isFalse);

    await tester.ensureVisible(find.byKey(const Key('caregiver.proposeDelete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('caregiver.proposeDelete')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('caregiver.propose')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('caregiver.propose')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['access u3 propose=null delete=true', 'access u3 propose=false delete=null']);
  });

  testWidgets('a caregiver sends a new exam for approval and sees it waiting; delete stays hidden', (tester) async {
    _phone(tester);
    final approvals = _Approvals([
      _change('p1', ChangeKind.examCreate, 'Fen', payload: {'childId': 'c1', 'subject': 'Fen', 'date': '2099-01-10', 'topics': 'Maddenin halleri'}),
    ]);
    final exams = _Exams();
    await tester.pumpWidget(_app(const ExamsScreen(), me: 'u3', approvals: approvals, exams: exams));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('exam.pending.p1')), findsOneWidget);
    expect(find.text('Onay bekliyor'), findsOneWidget);
    expect(find.text('Ayşe ekledi'), findsOneWidget, reason: 'the approved Matematik came from the caregiver');

    await tester.tap(find.byKey(const Key('exams.add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exam.subject.Fen')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('exam.save')));
    expect(find.text('Onaya gönder'), findsOneWidget);
    await tester.tap(find.byKey(const Key('exam.save')));
    await tester.pumpAndSettle();
    expect(approvals.calls, ['propose ExamCreate - exam']);
    expect(exams.calls, isEmpty, reason: 'nothing is saved before a parent approves');

    await tester.tap(find.text('Matematik'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam.delete')), findsNothing, reason: 'deleting was not allowed');
  });

  testWidgets('with delete allowed the caregiver suggests a delete', (tester) async {
    _phone(tester);
    final approvals = _Approvals();
    await tester.pumpWidget(_app(const ExamsScreen(), me: 'u3', approvals: approvals, family: _family(canProposeDelete: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Matematik'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exam.delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change.deleteAsk.send')));
    await tester.pumpAndSettle();
    expect(approvals.calls, ['propose ExamDelete e1 ']);
  });

  testWidgets('a caregiver whose suggestions are off cannot add exams', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const ExamsScreen(), me: 'u3', family: _family(canPropose: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exams.add')), findsNothing);
  });

  testWidgets('a parent approves on Today and gives the cherries for a result', (tester) async {
    _phone(tester);
    final approvals = _Approvals([
      _change('p1', ChangeKind.habitCreate, 'Dişlerini fırçala'),
      _change('p2', ChangeKind.examResult, 'İngilizce', targetId: 'e1', payload: {'outcome': 'Good', 'score': 85}),
    ]);
    await tester.pumpWidget(_app(const Scaffold(body: SingleChildScrollView(child: ParentApprovalsCard(familyId: 'f1'))), approvals: approvals));
    await tester.pumpAndSettle();

    expect(find.text('Onay bekleyen öneriler'), findsOneWidget);
    expect(find.text('Ayşe · Yeni alışkanlık · Ela'), findsOneWidget);
    expect(find.text('Ayşe · Sınav sonucu · Ela'), findsOneWidget);

    await tester.tap(find.byKey(const Key('change.approve.p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change.approve.p2')));
    await tester.pumpAndSettle();
    expect(find.text('Kaç kiraz verilsin?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('change.cherries.3')));
    await tester.tap(find.byKey(const Key('change.cherries.ok')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change.reject.p1')));
    await tester.pumpAndSettle();
    expect(approvals.calls, ['approve p1 -', 'approve p2 3', 'reject p1']);
  });
}
