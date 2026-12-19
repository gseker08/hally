import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/features/notifications/notification_routes.dart';

/// The app's start in small: everything goes to "/" until the intro is over, then to Today.
void main() {
  for (final route in ['/capture?mode=photo', '/today']) {
    testWidgets('a shortcut pressed while the app starts opens once Today is there: $route', (tester) async {
      final ready = ValueNotifier(false);
      final router = GoRouter(
        refreshListenable: ready,
        redirect: (_, s) => !ready.value ? (s.matchedLocation == '/' ? null : '/') : (s.matchedLocation == '/' ? '/today' : null),
        routes: [
          GoRoute(path: '/', builder: (_, __) => const Text('INTRO')),
          GoRoute(path: '/today', builder: (_, __) => const Text('BUGÜN')),
          GoRoute(path: '/capture', builder: (_, s) => Text('ÇEKİM ${s.uri.queryParameters['mode']}')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(child: MaterialApp.router(routerConfig: router)));
      openNotificationRoute(router, route);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('INTRO'), findsOneWidget);
      ready.value = true;
      await tester.pumpAndSettle();
      expect(find.text(route == '/today' ? 'BUGÜN' : 'ÇEKİM photo'), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
    });
  }
}
