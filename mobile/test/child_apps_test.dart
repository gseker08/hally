import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/child_mode/child_apps.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/notifications/push.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

class _FakeApps implements ChildAppsRepository {
  final calls = <String>[];
  var apps = [
    const ChildApp(package: 'com.roblox.client', label: 'Roblox', rule: AppRule.blocked, pending: true),
    const ChildApp(package: 'com.google.android.youtube', label: 'YouTube', rule: AppRule.allowed, todaySeconds: 48 * 60),
    const ChildApp(package: 'com.duolingo', label: 'Duolingo', rule: AppRule.free),
  ];

  @override
  Future<List<ChildApp>> list(String familyId, String childId) async => apps;

  @override
  Future<List<ChildApp>> set(String familyId, String childId, String package, AppRule rule) async {
    calls.add('$package ${rule.api}');
    return apps = [
      for (final a in apps)
        a.package == package ? ChildApp(package: a.package, label: a.label, rule: rule, todaySeconds: a.todaySeconds) : a,
    ];
  }
}

Widget _app(_FakeApps repo) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        childAppsRepositoryProvider.overrideWithValue(repo),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [], children: [])),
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
        home: const ChildAppsScreen(childId: 'c1'),
      ),
    );

void main() {
  test('a new app push opens the child\'s apps', () {
    expect(pushRoute({'kind': 'ChildAppInstalled', 'targetId': 'c1'}), '/child/c1/apps');
  });

  testWidgets('new apps wait on top; each app is open, closed or free', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = _FakeApps();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('Yeni uygulama: Roblox'), findsOneWidget);
    expect(find.text('Bugün 48 dk'), findsOneWidget);
    expect(find.text('Süreye sayılmaz'), findsOneWidget);

    await tester.tap(find.byKey(const Key('apps.new.com.roblox.client.allow')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['com.roblox.client Allowed']);
    expect(find.text('Yeni uygulama: Roblox'), findsNothing);

    await tester.tap(find.byKey(const Key('apps.com.google.android.youtube.blocked')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'com.google.android.youtube Blocked');
    await tester.pumpWidget(const SizedBox());
  });
}
