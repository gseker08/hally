import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/kids/kids_screen.dart';

void main() {
  // Tapping a child on the Family tab (or Today) must land on that child, even when a "Yakınım" or "Bebeğimiz"
  // profile was picked: that profile takes over the Kids tab, so it switches back to the children first.
  testWidgets('openChildPage picks the child and leaves a relative profile', (tester) async {
    final store = MemoryCareProfileStore('e1');
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, state) => Consumer(
          builder: (context, ref, _) => TextButton(
            key: const Key('open'),
            onPressed: () => openChildPage(context, ref, 'c2'),
            child: Text('profile ${ref.watch(careProfileProvider).elderId}'),
          ),
        ),
      ),
      GoRoute(
        path: '/kids',
        builder: (_, state) => Consumer(
          builder: (context, ref, _) => Text('kids ${ref.watch(kidsSelectedProvider)} ${ref.watch(careProfileProvider).elderId}'),
        ),
      ),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [careProfileStoreProvider.overrideWithValue(store)],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.text('profile e1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('kids c2 null'), findsOneWidget);
    expect(store.elderId, isNull);
  });
}
