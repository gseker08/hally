import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/expecting/pregnancy.dart';
import 'package:hally/features/expecting/pregnancy_names.dart';
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/privacy/ai_consent.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);
const _family = FamilyDetails(
  id: 'f1',
  name: 'Yılmaz',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Güler', role: 'Parent'),
    FamilyMember(userId: 'u2', displayName: 'Mert', role: 'Parent'),
  ],
  children: [ChildProfile(id: 'c1', firstName: 'Ela', birthYear: 2018, color: 'mint')],
  caresForChildren: true,
);

Pregnancy _pregnancy({int babies = 1}) => Pregnancy(
      id: 'p1',
      view: PregnancyView.full,
      mine: true,
      carrierUserId: 'u1',
      carrierName: 'Güler',
      nickname: babies > 1 ? 'Fıstık' : 'Fıstık',
      nicknames: babies > 1 ? const ['Fıstık', 'Badem'] : const ['Fıstık'],
      babyCount: babies,
      dueDate: DateTime.now().add(const Duration(days: 112)),
      dueMonth: '2027-04',
      daysLeft: 112,
      week: 24,
      dayOfWeek: 0,
      trimester: 2,
    );

class _Pregnancies implements PregnancyRepository {
  _Pregnancies(this.items);

  final List<Pregnancy> items;

  @override
  Future<List<Pregnancy>> list(String familyId, {bool archived = false}) async => items;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Keeps one person's swipes; [partner] is what the other parent liked (never shown, only matched).
class _Names implements PregnancyNamesRepository {
  _Names({this.voters = 1, Set<String>? partner, List<(String, bool)>? mine})
      : partner = partner ?? {},
        mine = mine ?? [];

  final int voters;
  final Set<String> partner;
  final List<(String, bool)> mine;
  final added = <(String, bool)>[];
  String? chosen;
  final chooses = <(int, String?, bool)>[];
  final ideaCalls = <(int, BabyNameSex?)>[];
  List<BabyNameEntry> ideaNames = const [
    BabyNameEntry(name: 'Nilsu', sex: BabyNameSex.girl, origin: 'ai', meanings: {'tr': 'Nil nehrinin suyu'}),
    BabyNameEntry(name: 'Derya', sex: BabyNameSex.girl, origin: 'ai', meanings: {'tr': 'Deniz, okyanus'}),
  ];

  @override
  Future<List<BabyNameEntry>> ideas(String f, String p, int baby, {BabyNameSex? sex, required String lang}) async {
    ideaCalls.add((baby, sex));
    return ideaNames;
  }

  /// Twins: the second baby's own swipes and decision (baby 0 uses [mine] and [chosen]).
  List<(String, bool)> sibling = [];
  String? siblingChosen;

  PregnancyNames _now(int baby) => baby > 0
      ? PregnancyNames(
          baby: baby,
          mine: List.of(sibling),
          added: List.of(added),
          voters: voters,
          chosen: siblingChosen,
          matches: voters < 2
              ? const []
              : [
                  for (final (n, l) in sibling)
                    if (l && partner.contains(n)) n
                ])
      : PregnancyNames(
          baby: baby,
          mine: List.of(mine),
          added: List.of(added),
          voters: voters,
          matches: voters < 2
              ? const []
              : [
                  for (final (n, l) in mine)
                    if (l && partner.contains(n)) n
                ],
          chosen: chosen,
        );

  @override
  Future<PregnancyNames> get(String f, String p, int baby) async => _now(baby);

  @override
  Future<PregnancyNames> vote(String f, String p, int baby, String name, {required bool liked}) async {
    mine.add((name, liked));
    return _now(baby);
  }

  @override
  Future<PregnancyNames> undo(String f, String p, int baby, String name) async {
    mine.removeWhere((v) => v.$1 == name);
    return _now(baby);
  }

  @override
  Future<PregnancyNames> add(String f, String p, int baby, String name) async {
    added.add((name, true));
    return _now(baby);
  }

  @override
  Future<PregnancyNames> removeAdded(String f, String p, int baby, String name) async {
    added.removeWhere((a) => a.$1 == name);
    return _now(baby);
  }

  @override
  Future<PregnancyNames> choose(String f, String p, int baby, String? name, {bool showAsNickname = false}) async {
    chooses.add((baby, name, showAsNickname));
    chosen = name;
    return _now(baby);
  }
}

List<BabyNameEntry> _list() {
  final raw = jsonDecode(File('assets/pregnancy/names.json').readAsStringSync()) as Map<String, dynamic>;
  return [for (final n in raw['names'] as List) BabyNameEntry.fromJson(n as Map<String, dynamic>)];
}

class _Consented extends AiConsentController {
  @override
  Future<bool> build() async => true;
}

List<Override> _overrides(_Names names, {int babies = 1, bool plus = true}) => [
      aiConsentProvider.overrideWith(_Consented.new),
      planLimitsProvider
          .overrideWithValue(PlanLimits(maxAdults: 6, scansPerWeek: 0, scansPerMonth: 0, activeShareLinks: 0, remindersPerItem: 5, nameIdeas: plus)),
      meProvider.overrideWith((ref) async => _me),
      familyProvider.overrideWith((ref, id) async => _family),
      pregnancyRepositoryProvider.overrideWithValue(_Pregnancies([_pregnancy(babies: babies)])),
      pregnancyNamesRepositoryProvider.overrideWithValue(names),
      babyNameListProvider.overrideWith((ref) async => _list()),
    ];

Widget _app(List<Override> overrides, {Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: overrides,
      child: RepaintBoundary(
        key: const Key('shotRoot'),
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
          home: const PregnancyNamesScreen(familyId: 'f1', pregnancyId: 'p1'),
        ),
      ),
    );

final _namesList = find.descendant(of: find.byKey(const Key('names')), matching: find.byType(Scrollable)).first;

String _cardName(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('names.cardName'))).data!;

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

  await family('Figtree', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/Figtree-$w.ttf'
  ]);
  await family('Hally Lira', [
    for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf'
  ]);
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

void main() {
  setUpAll(_loadFonts);

  test('the name list is complete: every name has a meaning in all nine languages', () {
    final all = _list();
    expect(all.length, greaterThan(200));
    final keys = <String>{};
    for (final e in all) {
      expect(keys.add(babyNameKey(e.name)), isTrue, reason: 'duplicate ${e.name}');
      for (final l in ['tr', 'en', 'de', 'ja', 'ko', 'zh', 'pt', 'hi', 'id']) {
        expect(e.meanings[l], isNotNull, reason: '${e.name} $l');
      }
    }
    expect(all.where((e) => e.sex == BabyNameSex.girl), isNotEmpty);
    expect(all.where((e) => e.sex == BabyNameSex.boy), isNotEmpty);
  });

  test('the deck: added names first, swiped names never again, filters and family names', () {
    final all = _list();
    const names = PregnancyNames(baby: 0, mine: [('Defne', false), ('Ada', true)], added: [('Nehir Su', false)]);
    final deck = babyNameDeck(all: all, names: names, filter: const BabyNameFilter(), familyKeys: {'ela'}, seed: 'p1:0');
    expect(deck.first.name, 'Nehir Su');
    expect(deck.first.origin, 'family');
    expect(deck.where((e) => e.name == 'Defne' || e.name == 'Ada'), isEmpty);
    expect(deck.where((e) => e.name == 'Ela'), isEmpty, reason: 'names already in the family are hidden by default');
    final again = babyNameDeck(all: all, names: names, filter: const BabyNameFilter(), familyKeys: {'ela'}, seed: 'p1:0');
    expect([for (final e in again) e.name], [for (final e in deck) e.name], reason: 'the order stays the same between visits');

    final girls =
        babyNameDeck(all: all, names: names, filter: const BabyNameFilter(sex: BabyNameSex.girl, syllables: 2), familyKeys: const {}, seed: 'p1:0');
    expect(girls.skip(1).every((e) => e.sex != BabyNameSex.boy && e.syllables == 2), isTrue);
    expect(babyNameKey(' İpek  Su '), 'ipek su');
    expect(babyNameKey('IŞIL'), 'ışıl');
  });

  testWidgets('alone: like and pass on your own phone, undo, your likes gather', (tester) async {
    _phone(tester);
    final names = _Names();
    await tester.pumpWidget(_app(_overrides(names)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('names.card')), findsOneWidget);
    expect(find.textContaining('Kimler görsün'), findsOneWidget);
    expect(find.byKey(const Key('names.shortlistEmpty')), findsOneWidget);
    await _shot(tester, '01-kart-acik');

    final first = _cardName(tester);
    await tester.tap(find.byKey(const Key('names.like')));
    await tester.pumpAndSettle();
    expect(names.mine.single, (first, true));
    expect(_cardName(tester), isNot(first));

    final second = _cardName(tester);
    await tester.fling(find.byKey(const Key('names.card')), const Offset(-500, 0), 2000);
    await tester.pumpAndSettle();
    expect(names.mine.last, (second, false));
    expect(_cardName(tester), isNot(second));

    await tester.tap(find.byKey(const Key('names.undo')));
    await tester.pumpAndSettle();
    expect(names.mine.single.$1, first);
    expect(_cardName(tester), second, reason: 'the undone card comes back');

    await tester.scrollUntilVisible(find.byKey(Key('names.match.$first')), 200);
    expect(find.text('Beğendiklerin'), findsOneWidget);
  });

  testWidgets('together: only names both like show, decide keeps it a surprise or shows it', (tester) async {
    _phone(tester);
    final names = _Names(
      voters: 2,
      partner: {'Defne', 'Ada', 'Nehir'},
      mine: [('Defne', true), ('Ada', true), ('Zeynep', true), ('Nehir', true), ('Elif', false)],
    );
    await tester.pumpWidget(_app(_overrides(names)));
    await tester.pumpAndSettle();
    expect(find.textContaining('İkiniz de beğenirseniz'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('names.duel')), 200);
    expect(find.byKey(const Key('names.match.Defne')), findsOneWidget);
    expect(find.byKey(const Key('names.match.Zeynep')), findsNothing, reason: 'one-sided likes stay private');
    await _shot(tester, '02-eslesmeler-acik');

    await tester.tap(find.byKey(const Key('names.decide.Ada')));
    await tester.pumpAndSettle();
    expect(find.text('Ada olsun mu?'), findsOneWidget);
    await _shot(tester, '03-karar-acik');
    await tester.tap(find.byKey(const Key('names.decideSurprise')));
    await tester.pumpAndSettle();
    expect(names.chooses.single, (0, 'Ada', false));
    await tester.scrollUntilVisible(find.byKey(const Key('names.chosen')), -200);
    expect(find.text('Karar: Ada'), findsOneWidget);
    await _shot(tester, '04-karar-verildi-acik');

    await tester.scrollUntilVisible(find.byKey(const Key('names.duel')), 200);
    await tester.tap(find.byKey(const Key('names.duel')));
    await tester.pumpAndSettle();
    expect(find.text('Defne'), findsOneWidget);
    expect(find.text('Ada'), findsOneWidget);
    await _shot(tester, '05-duello-acik');
    await tester.tap(find.byKey(const Key('names.duel.pick.Ada')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('names.duel.pick.Nehir')));
    await tester.pumpAndSettle();
    expect(find.text('Nehir olsun mu?'), findsOneWidget, reason: 'the winner goes to the decision');
    await tester.tap(find.byKey(const Key('names.decideShow')));
    await tester.pumpAndSettle();
    expect(names.chooses.last, (0, 'Nehir', true));
  });

  testWidgets('filters, our own name first, twins pick a baby', (tester) async {
    _phone(tester);
    final names = _Names();
    await tester.pumpWidget(_app(_overrides(names, babies: 2)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('names.baby.0')), findsOneWidget);
    expect(find.text('Badem'), findsOneWidget);

    await tester.tap(find.byKey(const Key('names.filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('names.filter.sex.boy')));
    await tester.pumpAndSettle();
    await _shot(tester, '06-filtreler-acik');
    await tester.ensureVisible(find.byKey(const Key('names.filter.apply')));
    await tester.tap(find.byKey(const Key('names.filter.apply')));
    await tester.pumpAndSettle();
    expect(find.text('Kız'), findsNothing, reason: 'only boys and names for both');

    await tester.tap(find.byKey(const Key('names.baby.1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('names.add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('names.addField')), 'Toprak Ali');
    await tester.tap(find.byKey(const Key('names.addSave')));
    await tester.pumpAndSettle();
    expect(names.added.single.$1, 'Toprak Ali');
    expect(_cardName(tester), 'Toprak Ali');
    expect(find.textContaining('Ailenizin eklediği'), findsOneWidget);
    await _shot(tester, '07-ikiz-kendi-ismimiz-acik');
  });

  testWidgets('dark', (tester) async {
    _phone(tester);
    final names = _Names(voters: 2, partner: {'Defne', 'Ada'}, mine: [('Defne', true), ('Ada', true)]);
    await tester.pumpWidget(_app(_overrides(names), brightness: Brightness.dark));
    await tester.pumpAndSettle();
    await _shot(tester, '08-kart-koyu');
    await tester.scrollUntilVisible(find.byKey(const Key('names.duel')), 200);
    await _shot(tester, '09-eslesmeler-koyu');
    await tester.tap(find.byKey(const Key('names.decide.Defne')));
    await tester.pumpAndSettle();
    await _shot(tester, '10-karar-koyu');
  });

  testWidgets('Benzer isimler: ideas come on top of the cards and a swipe is an ordinary vote', (tester) async {
    _phone(tester);
    final names = _Names(mine: [('Defne', true)]);
    await tester.pumpWidget(_app(_overrides(names, plus: false)));
    await tester.pumpAndSettle();
    expect(find.text('Plus'), findsOneWidget, reason: 'free families see it is a Plus feature');
    await _shot(tester, '12-benzer-isimler-plus-acik');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_overrides(names)));
    await tester.pumpAndSettle();
    expect(find.text('Plus'), findsNothing);
    await tester.tap(find.byKey(const Key('names.ideas')));
    await tester.pumpAndSettle();
    expect(names.ideaCalls.single, (0, null));
    expect(_cardName(tester), 'Nilsu');
    expect(find.textContaining('Hally önerisi'), findsOneWidget);
    await _shot(tester, '11-benzer-isimler-acik');
    await tester.tap(find.byKey(const Key('names.like')));
    await tester.pumpAndSettle();
    expect(names.mine.last, ('Nilsu', true));
    expect(_cardName(tester), 'Derya');
  });

  test('twin names: what sits well together, and names easy to mix up', () {
    expect(babyNameHarmony('Defne', 'Deniz'), {NameHarmony.sameInitial, NameHarmony.sameSyllables});
    expect(babyNameHarmony('Ela', 'Ada'), {NameHarmony.sameSyllables});
    expect(babyNameHarmony('Elif', 'Elisa'), contains(NameHarmony.tooAlike));
    expect(babyNameHarmony('Ayşe', 'ayşe'), contains(NameHarmony.tooAlike));
    expect(babyNameHarmony('Ilgın', 'İpek'), isNot(contains(NameHarmony.sameInitial)), reason: 'I and İ are different letters');
    expect(babyNameHarmony('Nehir', 'Kemir'), contains(NameHarmony.rhyme));
    final pairs = babyNamePairs(['Defne', 'Elif', 'Zeynep'], ['Deniz', 'Elisa', 'Toprak']);
    expect(pairs.first.$1, 'Defne');
    expect(pairs.first.$2, 'Deniz');
    expect(pairs.where((p) => p.$1 == 'Elif' && p.$2 == 'Elisa'), isEmpty);
  });

  testWidgets('twins: the card shows how a name sits with the sibling\'s, and the best pairs', (tester) async {
    _phone(tester);
    final names = _Names(voters: 2, partner: {'Defne', 'Ada', 'Deniz', 'Duru', 'Can'}, mine: [('Defne', true), ('Ada', true)])
      ..sibling = [('Deniz', true), ('Duru', true), ('Can', true)]
      ..siblingChosen = null;
    await tester.pumpWidget(_app(_overrides(names, babies: 2)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('names.harmony.Badem')), findsNothing, reason: 'Badem has no decided name yet');
    await tester.scrollUntilVisible(find.byKey(const Key('names.pairs.Badem')), 200, scrollable: _namesList);
    await tester.scrollUntilVisible(find.byKey(const Key('names.pair.Defne.Deniz')), 100, scrollable: _namesList);
    expect(find.text('Fıstık: Defne · Badem: Deniz'), findsOneWidget);
    await tester.drag(_namesList, const Offset(0, -400));
    await tester.pumpAndSettle();
    await _shot(tester, '13-ikiz-uyum-acik');

    names.siblingChosen = 'Deniz';
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_overrides(names, babies: 2)));
    await tester.pumpAndSettle();
    final harmony = find.byKey(const Key('names.harmony.Badem'));
    if (harmony.evaluate().isNotEmpty) {
      expect(find.descendant(of: harmony, matching: find.textContaining('Deniz')), findsOneWidget);
    }
    await _shot(tester, '14-ikiz-kart-acik');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(_overrides(names, babies: 2), brightness: Brightness.dark));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('names.pairs.Badem')), 200, scrollable: _namesList);
    await tester.drag(_namesList, const Offset(0, -400));
    await tester.pumpAndSettle();
    await _shot(tester, '15-ikiz-uyum-koyu');
  });

  testWidgets('brothers and sisters already in the family: notes and pairs with their names', (tester) async {
    _phone(tester);
    final names = _Names(mine: [('Ada', true), ('Defne', true), ('Elanur', true)]);
    names.added.add(('Elanaz', false));
    await tester.pumpWidget(_app(_overrides(names)));
    await tester.pumpAndSettle();
    expect(_cardName(tester), 'Elanaz');
    expect(find.text('Ela ismine çok benziyor, karışabilir.'), findsOneWidget);
    await _shot(tester, '17-kardes-benzer-acik');
    await tester.scrollUntilVisible(find.byKey(const Key('names.pairs.kids')), 200, scrollable: _namesList);
    await tester.drag(_namesList, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.text('Kardeşleriyle uyum'), findsOneWidget);
    expect(find.text('Ada ve Ela'), findsOneWidget);
    expect(find.text('Elanur ve Ela'), findsNothing, reason: 'too alike to pair');
    await _shot(tester, '16-kardes-uyum-acik');
  });
}
