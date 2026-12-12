import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/capture/document_camera.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

/// The overlay with the flash pill wired to [cameraFlashProvider], the way the camera screen uses it.
class _Harness extends ConsumerWidget {
  const _Harness({this.hasFlash = true});

  final bool hasFlash;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        body: CameraOverlay(
          flash: hasFlash ? ref.watch(cameraFlashProvider) : null,
          onClose: () {},
          onFlash: () => ref.read(cameraFlashProvider.notifier).state = ref.read(cameraFlashProvider).next,
          onShutter: () {},
        ),
      );
}

Widget _app(Widget child) => ProviderScope(
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.dark),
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
  testWidgets('flash starts on Otomatik and steps Açık → Fener → Kapalı → Otomatik', (tester) async {
    await tester.pumpWidget(_app(const _Harness()));
    expect(find.text('Flaş otomatik'), findsOneWidget);
    expect(find.byKey(const Key('camera.flash.auto')), findsOneWidget);

    for (final (key, text) in [('on', 'Flaş açık'), ('torch', 'Fener açık'), ('off', 'Flaş kapalı'), ('auto', 'Flaş otomatik')]) {
      await tester.tap(find.byKey(const Key('camera.flash')));
      await tester.pump();
      expect(find.byKey(Key('camera.flash.$key')), findsOneWidget);
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('Kâğıdın tamamını çerçeveye sığdır'), findsOneWidget);
    expect(find.byKey(const Key('camera.shutter')), findsOneWidget);
  });

  testWidgets('no flash on the camera: the flash button is hidden', (tester) async {
    await tester.pumpWidget(_app(const _Harness(hasFlash: false)));
    expect(find.byKey(const Key('camera.flash')), findsNothing);
    expect(find.byKey(const Key('camera.close')), findsOneWidget);
  });

  testWidgets('touch targets are at least 48pt', (tester) async {
    await tester.pumpWidget(_app(const _Harness()));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });
}
