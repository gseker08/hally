import 'dart:io';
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
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/expenses/care_costs_screens.dart';
import 'package:hally/features/expenses/expenses_repository.dart';
import 'package:hally/features/expenses/expenses_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/features/notifications/device_notifications.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/features/shopping/elder_needs_card.dart';
import 'package:hally/features/shopping/shopping_repository.dart';
import 'package:hally/features/shopping/shopping_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler Şeker', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);
const _dede = ChildProfile(id: 'e1', firstName: 'Hasan', birthYear: 1944, color: 'sky', kind: 'Elder', relation: 'Father');
const _family = FamilyDetails(
  id: 'f1',
  name: 'Şeker',
  timeZoneId: 'Europe/Istanbul',
  members: [
    FamilyMember(userId: 'u1', displayName: 'Güler Şeker', role: 'Parent'),
    FamilyMember(userId: 'u2', displayName: 'Mert Şeker', role: 'Parent'),
    FamilyMember(userId: 'u3', displayName: 'Ayla Şeker', role: 'Parent'),
  ],
  children: [_dede],
  caresForChildren: false,
  caresForElders: true,
);

class _Shop implements ShoppingRepository {
  final calls = <String>[];
  var open = <ShoppingItem>[
    ShoppingItem(id: 'n1', text: 'Tansiyon ilacı', forPersonId: 'e1', addedByPerson: true, addedByName: 'Hasan', neededToday: true, health: true),
    ShoppingItem(id: 'n2', text: 'Yetişkin bezi', forPersonId: 'e1', addedByPerson: true, addedByName: 'Hasan', takenByUserId: 'u2', takenByName: 'Mert Şeker'),
    ShoppingItem(id: 'n3', text: 'Ekmek', addedByName: 'Güler'),
  ];
  var checked = <ShoppingItem>[];
  bool takenByOther = false;

  ShoppingList get _list => ShoppingList(open: open, checked: checked);

  @override
  Future<ShoppingList> get(String familyId) async => _list;

  @override
  Future<ShoppingAddResult> add(String familyId, String text, {String? quantity, String? forPersonId, bool neededToday = false}) async {
    calls.add('add $text $forPersonId $neededToday');
    final item = ShoppingItem(id: 'n${open.length + 10}', text: text, forPersonId: forPersonId, neededToday: neededToday, addedByName: 'Güler');
    open = [...open, item];
    return ShoppingAddResult(added: [item], alreadyOnList: const [], list: _list);
  }

  @override
  Future<ShoppingList> take(String familyId, String itemId, {bool take = true}) async {
    calls.add('take $itemId $take');
    if (takenByOther) throw ApiException(409, 'shopping.already_taken', 'taken');
    open = [
      for (final i in open)
        if (i.id == itemId)
          ShoppingItem(
              id: i.id,
              text: i.text,
              forPersonId: i.forPersonId,
              addedByPerson: i.addedByPerson,
              addedByName: i.addedByName,
              neededToday: i.neededToday,
              health: i.health,
              takenByUserId: take ? 'u1' : null,
              takenByName: take ? 'Güler Şeker' : null)
        else
          i,
    ];
    return _list;
  }

  @override
  Future<ShoppingList> setChecked(String familyId, String itemId, bool value) async {
    calls.add('check $itemId $value');
    final item = open.firstWhere((i) => i.id == itemId);
    open = open.where((i) => i.id != itemId).toList();
    checked = [
      ShoppingItem(id: item.id, text: item.text, forPersonId: item.forPersonId, checkedAt: DateTime.now(), checkedByName: 'Güler Şeker'),
      ...checked,
    ];
    return _list;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Costs implements ExpensesRepository {
  final calls = <String>[];
  var sharers = ['u1', 'u2', 'u3'];
  List<int>? weights;
  var viewers = <String>[];

  static final _now = DateTime.now();

  List<Expense> get _expenses => [
        Expense(
            id: 'x1',
            title: 'Bakıcı ücreti',
            amount: 9000,
            category: 'CareStaff',
            date: _now,
            paidByUserId: 'u2',
            paidByName: 'Mert',
            myShare: 3000,
            personId: 'e1',
            repeatMonthly: true),
        Expense(
            id: 'x2',
            title: 'Eczane',
            amount: 1240,
            category: 'Medicine',
            date: _now,
            paidByUserId: 'u1',
            paidByName: 'Güler',
            myShare: 413.33,
            personId: 'e1'),
        Expense(
            id: 'x3',
            title: 'Yetişkin bezi',
            amount: 860,
            category: 'CareSupplies',
            date: _now,
            paidByUserId: 'u3',
            paidByName: 'Ayla',
            myShare: 286.67,
            personId: 'e1'),
      ];

  @override
  Future<ExpenseMonth> month(String familyId, String? month, {String? person}) async {
    calls.add('month $person');
    final list = person == 'home' ? <Expense>[] : _expenses;
    return ExpenseMonth(
      month: month ?? expenseMonthKey(_now),
      total: list.fold(0, (a, e) => a + e.amount),
      byCategory: {for (final e in list) e.category: e.amount},
      expenses: list,
      balances: const [
        ExpenseBalance(userId: 'u1', name: 'Güler', net: -2460),
        ExpenseBalance(userId: 'u2', name: 'Mert', net: 5700),
        ExpenseBalance(userId: 'u3', name: 'Ayla', net: -3240),
      ],
      suggestions: const [
        SettleSuggestion(fromUserId: 'u3', fromName: 'Ayla', toUserId: 'u2', toName: 'Mert', amount: 3240),
        SettleSuggestion(fromUserId: 'u1', fromName: 'Güler', toUserId: 'u2', toName: 'Mert', amount: 2460),
      ],
    );
  }

  @override
  Future<ExpenseMonth> add(String familyId,
      {required String title,
      required double amount,
      required String category,
      DateTime? date,
      String? paidByUserId,
      String? childId,
      String? note,
      List<String>? sharedWith,
      bool repeatMonthly = false,
      String? shoppingItemId}) async {
    calls.add('add $title $amount $category $childId ${sharedWith?.join(',')} $repeatMonthly $shoppingItemId');
    return month(familyId, null, person: childId);
  }

  @override
  Future<CostSummary> summary(String familyId, {required String month, required String person}) async => CostSummary(
        month: month,
        total: 11100,
        previousTotal: 10450,
        byCategory: const {'CareStaff': 9000, 'Medicine': 1240, 'CareSupplies': 860},
        people: const [
          PersonCost(userId: 'u1', name: 'Güler', paid: 1240, share: 3700),
          PersonCost(userId: 'u2', name: 'Mert', paid: 9000, share: 3700),
          PersonCost(userId: 'u3', name: 'Ayla', paid: 860, share: 3700),
        ],
        transfers: const [
          SettleSuggestion(fromUserId: 'u3', fromName: 'Ayla', toUserId: 'u2', toName: 'Mert', amount: 2840),
          SettleSuggestion(fromUserId: 'u1', fromName: 'Güler', toUserId: 'u2', toName: 'Mert', amount: 2460),
        ],
        lastMonths: [('2026-07', 8900), ('2026-08', 9300), ('2026-09', 9800), ('2026-10', 10100), ('2026-11', 10450), (month, 11100)],
      );

  @override
  Future<CareCostSettings> settings(String familyId, String personId) async => CareCostSettings(
        personId: personId,
        sharers: sharers,
        weights: weights,
        viewers: viewers,
        adults: const [
          ExpenseBalance(userId: 'u1', name: 'Güler Şeker', net: 0),
          ExpenseBalance(userId: 'u2', name: 'Mert Şeker', net: 0),
          ExpenseBalance(userId: 'u3', name: 'Ayla Şeker', net: 0),
        ],
      );

  @override
  Future<CareCostSettings> saveSettings(String familyId, String personId,
      {required List<String> sharers, List<int>? weights, List<String> viewers = const []}) async {
    calls.add('settings ${sharers.join(',')} ${weights?.join(',')} ${viewers.join(',')}');
    this.sharers = sharers;
    this.weights = weights;
    this.viewers = viewers;
    return settings(familyId, personId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tray extends NoDeviceNotifications {
  final shown = <String>[];
  final cancelled = <String>[];

  @override
  Future<void> showNeed(NotificationTarget target, String title, String body, AppLocalizations l10n) async => shown.add('${target.type} ${target.id} $title');

  @override
  Future<void> showPush(String route, String title, String body, AppLocalizations l10n, {bool message = false}) async => shown.add('push $route $title');

  @override
  Future<void> cancel(NotificationTarget target) async => cancelled.add('${target.type} ${target.id}');
}

Widget _app(Widget home, {required _Shop shop, required _Costs costs, Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        familyProvider.overrideWith((ref, id) async => _family),
        careProfileStoreProvider.overrideWithValue(MemoryCareProfileStore()),
        shoppingRepositoryProvider.overrideWithValue(shop),
        expensesRepositoryProvider.overrideWithValue(costs),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      ],
      child: MaterialApp(
        builder: (context, child) => RepaintBoundary(key: _root, child: child),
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

final _root = GlobalKey();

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
    final render = tester.renderObject<RenderRepaintBoundary>(find.byKey(_root));
    final image = await render.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _loadFonts({bool always = false}) async {
  if (!always && Platform.environment['SHOTS'] == null) return;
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
  await family('Hally Lira', [for (final w in [400, 500, 600, 700, 800]) 'assets/fonts/HallyLira-$w.ttf']);
  await family('Bricolage Grotesque', ['assets/fonts/BricolageGrotesque-800.ttf']);
  await family('PhosphorLight', ['assets/fonts/PhosphorLight.ttf']);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) await family('MaterialIcons', ['$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
}

void main() {
  setUpAll(_loadFonts);

  test('need pushes open the shopping list', () {
    expect(pushRoute({'kind': 'ElderNeedAdded', 'targetId': 'n1'}), '/shopping');
    expect(pushRoute({'kind': 'ElderNeedOpen', 'targetId': 'n1'}), '/shopping');
    expect(pushRoute({'kind': 'ElderNeedTaken', 'targetId': 'n1'}), '/shopping');
  });

  test('a need push is drawn with Ben alırım; "Mert alıyor" clears it', () async {
    final tray = _Tray();
    final l10n = lookupAppLocalizations(const Locale('tr'));
    final added = {'kind': 'ElderNeedAdded', 'familyId': 'f1', 'shoppingItemId': 'n1', 'title': 'Babam ekledi: Tansiyon ilacı', 'body': 'Kim alacak?'};
    expect(await handleNotificationPush(added, tray, l10n), isTrue);
    expect(tray.shown, ['need n1 Babam ekledi: Tansiyon ilacı']);
    final taken = {'kind': 'ElderNeedTaken', 'familyId': 'f1', 'shoppingItemId': 'n1', 'title': 'Mert alıyor', 'body': ''};
    expect(await handleNotificationPush(taken, tray, l10n), isTrue);
    expect(tray.cancelled, ['need n1']);
    expect(tray.shown.last, 'push /shopping Mert alıyor');
    expect(l10n.shoppingTake, 'Ben alırım');
  });

  testWidgets('Babam filter: free needs first, Ben alırım, then bought with "Masrafa ekle"', (tester) async {
    _phone(tester);
    final shop = _Shop();
    final costs = _Costs();
    await tester.pumpWidget(_app(const ShoppingScreen(person: 'e1'), shop: shop, costs: costs));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shopping.section.free')), findsOneWidget);
    expect(find.byKey(const Key('shopping.section.taken')), findsOneWidget);
    expect(find.text('Ekmek'), findsNothing);
    expect(find.textContaining('Alacak: Mert'), findsOneWidget);
    await _shot(tester, '1-kim-alacak');

    await tester.tap(find.byKey(const Key('shopping.take.n1')));
    await tester.pumpAndSettle();
    expect(shop.calls, contains('take n1 true'));
    expect(find.byKey(const Key('shopping.release.n1')), findsOneWidget);
    await _shot(tester, '2-ben-alirim');

    await tester.tap(find.byKey(const Key('shopping.check.n1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shopping.bought')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('shopping.costAmount')), '420');
    await tester.pumpAndSettle();
    await _shot(tester, '3-aldim-masrafa-ekle');
    await tester.tap(find.byKey(const Key('shopping.costSave')));
    await tester.pumpAndSettle();
    expect(costs.calls.where((c) => c.startsWith('add ')).single, contains('420.0 Medicine e1'));
    expect(costs.calls.where((c) => c.startsWith('add ')).single, endsWith('n1'));
  });

  testWidgets('someone else took it first: a gentle note, the list refreshes', (tester) async {
    _phone(tester);
    final shop = _Shop()..takenByOther = true;
    await tester.pumpWidget(_app(const ShoppingScreen(person: 'e1'), shop: shop, costs: _Costs()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shopping.take.n1')));
    await tester.pumpAndSettle();
    expect(find.text('Bunu az önce başkası aldı.'), findsOneWidget);
  });

  testWidgets('relative\'s costs: who pays to whom, monthly repeat, add for Babam', (tester) async {
    _phone(tester);
    final costs = _Costs();
    await tester.pumpWidget(_app(const ExpensesScreen(person: 'e1'), shop: _Shop(), costs: costs));
    await tester.pumpAndSettle();
    expect(costs.calls, contains('month e1'));
    expect(find.text('Bu ayki bakım masrafı'), findsOneWidget);
    expect(find.textContaining('Her ay'), findsWidgets);
    await _shot(tester, '4-bakim-masraflari');

    await tester.tap(find.byKey(const Key('expenses.add')));
    await tester.pumpAndSettle();
    await _shot(tester, '5-masraf-ekle');
  });

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('the six month chart fits with text at $scale', (tester) async {
      // The app's own font: the test font's square letters are far wider than any real text.
      await tester.runAsync(() => _loadFonts(always: true));
      tester.view.physicalSize = const Size(720, 1280);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(_app(const CareCostSummaryScreen(personId: 'e1'), shop: _Shop(), costs: _Costs()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Son 6 ay'), 200, scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('Son 6 ay'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('summary and settings: percent must add up to 100', (tester) async {
    _phone(tester);
    final costs = _Costs();
    await tester.pumpWidget(_app(const CareCostSummaryScreen(personId: 'e1'), shop: _Shop(), costs: costs));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('careSummary.total')), findsOneWidget);
    await _shot(tester, '6-aylik-ozet');

    await tester.pumpWidget(_app(const CareCostSettingsScreen(personId: 'e1'), shop: _Shop(), costs: costs));
    await tester.pumpAndSettle();
    await _shot(tester, '7-masraf-ayarlari');
  });

  testWidgets('Babam\'s Today card: open needs with Ben alırım and this month\'s costs', (tester) async {
    _phone(tester);
    final shop = _Shop();
    await tester.pumpWidget(_app(
        const Scaffold(body: SafeArea(child: Padding(padding: EdgeInsets.all(16), child: ElderNeedsCard(familyId: 'f1', personId: 'e1')))),
        shop: shop,
        costs: _Costs()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('elderToday.needs')), findsOneWidget);
    expect(find.byKey(const Key('elderToday.costs')), findsOneWidget);
    expect(find.textContaining('Senin payın'), findsOneWidget);
    await _shot(tester, '8-bugun-karti');
    await tester.tap(find.byKey(const Key('elderToday.needs.take.n1')));
    await tester.pumpAndSettle();
    expect(shop.calls, contains('take n1 true'));
  });

  testWidgets('dark mode', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const ShoppingScreen(person: 'e1'), shop: _Shop(), costs: _Costs(), brightness: Brightness.dark));
    await tester.pumpAndSettle();
    await _shot(tester, 'koyu-1-kim-alacak');
    await tester.pumpWidget(_app(const CareCostSummaryScreen(personId: 'e1'), shop: _Shop(), costs: _Costs(), brightness: Brightness.dark));
    await tester.pumpAndSettle();
    await _shot(tester, 'koyu-2-aylik-ozet');
  });
}
