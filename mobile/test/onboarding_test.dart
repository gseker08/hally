import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/capture/capture_models.dart';
import 'package:hally/features/demo/demo_repository.dart';
import 'package:hally/features/demo/demo_scan_screen.dart';
import 'package:hally/features/onboarding/trust_screen.dart';
import 'package:hally/features/onboarding/welcome_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';
import 'package:image_picker/image_picker.dart';

class _Demo implements DemoRepository {
  final images = <String>[];

  static const _found = [
    DemoItem(isEvent: false, payload: ProposalPayload(title: 'Kırmızı tişört giydir', date: '2026-11-13')),
    DemoItem(isEvent: true, payload: ProposalPayload(title: 'Veli toplantısı', date: '2026-11-18', time: '18:00')),
    DemoItem(isEvent: false, payload: ProposalPayload(title: 'Kermes için kek')),
  ];

  @override
  Future<List<DemoItem>> scanSample(String sampleId, String locale) async => _found;

  @override
  Future<List<DemoItem>> scanImage(List<int> bytes, String fileName, String contentType, String locale) async {
    images.add('$fileName|$contentType|${bytes.length}');
    return _found.take(1).toList();
  }
}

Widget _wrap(Widget child, {List<Override> overrides = const []}) => ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          // ignore: deprecated_member_use
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );

void main() {
  testWidgets('each intro step shows its place in the three dots', (tester) async {
    await tester.pumpWidget(_wrap(const WelcomeScreen()));
    expect(find.byKey(const Key('onboarding.dots.1')), findsOneWidget);
    expect(find.byKey(const Key('welcome.child')), findsOneWidget);
    expect(find.byKey(const Key('welcome.easy')), findsOneWidget);
    expect(find.bySemanticsLabel('Adım 1 / 3'), findsOneWidget);

    await tester.pumpWidget(_wrap(const TrustScreen()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('onboarding.dots.2')), findsOneWidget);
  });

  testWidgets('the demo result opens as review-style cards; a missing date is an orange chip', (tester) async {
    final demo = _Demo();
    await tester.pumpWidget(_wrap(const DemoScanScreen(), overrides: [demoRepositoryProvider.overrideWithValue(demo)]));
    expect(find.byKey(const Key('onboarding.dots.3')), findsOneWidget);
    await tester.tap(find.byKey(const Key('demo.scan')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('demo.item.0')), findsOneWidget);
    expect(find.text('Veli toplantısı'), findsOneWidget);
    expect(find.text('Etkinlik'), findsOneWidget);
    expect(find.text('Eksik: tarih'), findsOneWidget);
    expect(find.byKey(const Key('demo.save')), findsOneWidget);
  });

  testWidgets('"Kendi kağıdımı dene" scans a gallery photo without an account', (tester) async {
    final demo = _Demo();
    await tester.pumpWidget(_wrap(const DemoScanScreen(), overrides: [
      demoRepositoryProvider.overrideWithValue(demo),
      demoImagePickerProvider
          .overrideWithValue(() async => XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'duyuru.jpg', mimeType: 'image/jpeg')),
    ]));
    await tester.tap(find.byKey(const Key('demo.own')));
    await tester.pumpAndSettle();

    expect(demo.images.single, endsWith('|image/jpeg|3'));
    expect(find.text('Kırmızı tişört giydir'), findsOneWidget);
  });
}
