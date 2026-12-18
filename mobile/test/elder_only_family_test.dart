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
import 'package:hally/features/family/caregiver_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/family/invite_partner_screen.dart';
import 'package:hally/features/family/kinship.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:hally/l10n/gen/app_localizations_tr.dart';

/// A family that looks after an elderly relative only ("Hally ile kime bakıyorsun?" = Yakınım): the adults are
/// "Bakım veren", the invite cards speak about relatives, and a relative has no "Babaanne"-style kinship.
class _Repo implements FamilyRepository {
  final calls = <String>[];

  @override
  Future<Invitation> invite(String familyId, {CaregiverAccess? caregiver}) async {
    calls.add(caregiver == null
        ? 'invite parent'
        : 'invite caregiver ${caregiver.childIds.join(',')} until=${caregiver.until != null} kinship=${caregiver.kinship}');
    return const Invitation(url: 'https://hally.test/i/t', shareText: 'x', whatsAppUrl: 'https://wa.me/?text=x');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _elderOnly = FamilyDetails(
  id: 'f1',
  name: 'Şeker',
  timeZoneId: 'Europe/Istanbul',
  caresForChildren: false,
  caresForElders: true,
  members: [
    FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner'),
    FamilyMember(userId: 'u2', displayName: 'Mehmet', role: 'Adult'),
    FamilyMember(userId: 'u3', displayName: 'Zeynep', role: 'Caregiver', canSeeHealth: true),
    FamilyMember(userId: 'u4', displayName: 'Elif', role: 'Caregiver', canSeeHealth: false, kinship: 'Other'),
  ],
  children: [ChildProfile(id: 'e1', firstName: 'Hatice', kind: 'Elder', relation: 'Mother')],
);

Widget _app(_Repo repo, Widget home, {FamilyDetails family = _elderOnly, Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        familyRepositoryProvider.overrideWithValue(repo),
        familyProvider.overrideWith((ref, id) async => family),
        meProvider.overrideWith((ref) async =>
            Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker', role: 'Owner')])),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildHallyTheme(brightness),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: RepaintBoundary(child: home),
      ),
    );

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

  test('only a family with no children and a relative to look after is elder-only', () {
    expect(_elderOnly.caresOnlyForElders, isTrue);
    // A family that also looks after children, or has a child profile, keeps "Ebeveyn".
    const both = FamilyDetails(id: 'f', name: 'x', timeZoneId: 'UTC', members: [], caresForChildren: true, caresForElders: true);
    expect(both.caresOnlyForElders, isFalse);
    const withChild = FamilyDetails(id: 'f', name: 'x', timeZoneId: 'UTC', members: [], caresForChildren: false, caresForElders: true,
        children: [ChildProfile(id: 'c1', firstName: 'Ela')]);
    expect(withChild.caresOnlyForElders, isFalse);
    const kidsOnly = FamilyDetails(id: 'f', name: 'x', timeZoneId: 'UTC', members: []);
    expect(kidsOnly.caresOnlyForElders, isFalse);
  });

  test('member pills: Bakım veren for parents, Aile üyesi for relatives, Bakıcı stays', () {
    final l10n = AppLocalizationsTr();
    final m = _elderOnly.members;
    expect(memberRoleLabel(l10n, m[0], elderOnly: true), 'Bakım veren');
    expect(memberRoleLabel(l10n, m[1], elderOnly: true), 'Bakım veren');
    expect(memberRoleLabel(l10n, m[2], elderOnly: true), 'Bakıcı');
    expect(memberRoleLabel(l10n, m[3], elderOnly: true), 'Aile üyesi');
    expect(memberRoleLabel(l10n, m[0]), 'Ebeveyn');
  });

  for (final brightness in Brightness.values) {
    final dark = brightness == Brightness.dark;
    testWidgets('elder-only invite cards speak about the relative (${brightness.name})', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_Repo(), const InvitePartnerScreen(familyId: 'f1'), brightness: brightness));
      await tester.pumpAndSettle();

      expect(find.text('Bakım veren'), findsOneWidget);
      expect(find.text('Ebeveyn'), findsNothing);
      expect(find.text('Yaşlı bakıcısı, yardımcı. Günü görür; ilaç, ölçüm ve ziyaretleri işaretler.'), findsOneWidget);
      expect(find.text('Yakınımın telefonu'), findsOneWidget);
      expect(find.text('Çocuk'), findsNothing);
      await _shot(tester, dark ? '1-davet-kartlari-koyu' : '1-davet-kartlari');
    });
  }

  testWidgets('elder-only: inviting a caregiver asks "Kimlere bakacak?" with the relative', (tester) async {
    _phone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo, const InvitePartnerScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite.role.caregiver')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('invite.child.e1')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Kimlere bakacak?'), findsOneWidget);
    await _shot(tester, '2-bakici-davet');
  });

  testWidgets('elder-only: a relative is invited without a kinship question', (tester) async {
    _phone(tester);
    final repo = _Repo();
    await tester.pumpWidget(_app(repo, const InvitePartnerScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite.role.relative')));
    await tester.pumpAndSettle();
    expect(find.text('Çocukların neyi oluyor?'), findsNothing);
    await _shot(tester, '3-aile-uyesi-davet');
    await tester.scrollUntilVisible(find.byKey(const Key('invite.copy')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('invite.copy')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['invite caregiver  until=false kinship=Other']);
  });

  testWidgets('elder-only: the phone card lists the relative and has no "Yeni çocuk"', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_Repo(), const InvitePartnerScreen(familyId: 'f1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('invite.role.child')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite.role.child')));
    await tester.pumpAndSettle();
    expect(find.text('Hangi yakının?'), findsOneWidget);
    expect(find.byKey(const Key('invite.kid.e1')), findsOneWidget);
    expect(find.byKey(const Key('invite.kid.new')), findsNothing);
    expect(find.byKey(const Key('invite.kid.name')), findsNothing);
    await _shot(tester, '4-yakinin-telefonu');
  });

  testWidgets('elder-only with no relative added yet: no phone card', (tester) async {
    _phone(tester);
    const empty = FamilyDetails(id: 'f1', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: [], caresForChildren: false, caresForElders: true);
    await tester.pumpWidget(_app(_Repo(), const InvitePartnerScreen(familyId: 'f1'), family: empty));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invite.role.child')), findsNothing);
    expect(find.text('Bakım veren'), findsOneWidget);
  });

  testWidgets('elder-only: a relative\'s page shows "Aile üyesi" and no kinship chips', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(_Repo(), const CaregiverScreen(familyId: 'f1', userId: 'u4')));
    await tester.pumpAndSettle();
    expect(find.text('Aile üyesi'), findsOneWidget);
    expect(find.text('Yakınlık'), findsNothing);
    await _shot(tester, '5-aile-uyesi-sayfasi');
  });
}
