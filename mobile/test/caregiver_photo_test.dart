import 'dart:io';
import 'dart:typed_data';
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
import 'package:hally/features/family/child_photo.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

/// A parent adds a photo for a caregiver from the caregiver's page (the caregiver may never add one themselves).
class _Repo implements FamilyRepository {
  final calls = <String>[];

  @override
  Future<String?> setMemberPhoto(String familyId, String userId, Uint8List bytes) async {
    calls.add('member $userId');
    return '/m/$userId?v=2';
  }

  @override
  Future<void> deleteMemberPhoto(String familyId, String userId) async => calls.add('unmember $userId');

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

FamilyDetails _family({String? photoUrl}) => FamilyDetails(
      id: 'f1',
      name: 'Yılmaz',
      timeZoneId: 'Europe/Istanbul',
      members: [
        const FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner'),
        FamilyMember(userId: 'u3', displayName: 'Zeynep', role: 'Caregiver', canSeeHealth: true, photoUrl: photoUrl),
      ],
      children: const [ChildProfile(id: 'c1', firstName: 'Ela', color: 'mint'), ChildProfile(id: 'c2', firstName: 'Can', color: 'sky')],
    );

final _face = Platform.environment['SHOTS'] == null || !File('test/_tmp_face.png').existsSync()
    ? Uint8List.fromList(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 13, 0x49, 0x44, 0x41, 0x54, 0x78, 0xDA, 0x63, 0xFC, 0xCF, 0xC0, 0x50, 0x0F, 0, 0x04, 0x85, 0x01, 0x80, 0x84, 0xA9, 0x8C, 0x21, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
    : File('test/_tmp_face.png').readAsBytesSync();

Widget _app(_Repo repo, FamilyDetails family, {String role = 'Owner', Brightness brightness = Brightness.light}) => ProviderScope(
      overrides: [
        familyRepositoryProvider.overrideWithValue(repo),
        familyProvider.overrideWith((ref, id) async => family),
        childPhotoProvider.overrideWith((ref, url) async => _face),
        childPhotoPickerProvider.overrideWithValue((context, source) async => _face),
        meProvider.overrideWith((ref) async => Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz', role: role)])),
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
        // Around the navigator, so the photo sheet is in the screenshot too.
        builder: (context, child) => RepaintBoundary(child: child),
        home: const CaregiverScreen(familyId: 'f1', userId: 'u3'),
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

  for (final brightness in Brightness.values) {
    final suffix = brightness == Brightness.dark ? '-koyu' : '';
    testWidgets('a parent adds the caregiver\'s photo from her page (${brightness.name})', (tester) async {
      _phone(tester);
      final repo = _Repo();
      await tester.pumpWidget(_app(repo, _family(), brightness: brightness));
      await tester.pumpAndSettle();
      expect(find.text('Fotoğraf eklemek için dokun. Sadece ailendekiler görür.'), findsOneWidget);
      await _shot(tester, '1-bakici-fotografsiz$suffix');

      await tester.tap(find.byKey(const Key('caregiver.photo')));
      await tester.pumpAndSettle();
      await _shot(tester, '2-secenekler$suffix');
      await tester.tap(find.byKey(const Key('child.photo.gallery')));
      await tester.pumpAndSettle();
      expect(repo.calls, ['member u3']);
    });

    testWidgets('with a photo it can be changed (${brightness.name})', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(_Repo(), _family(photoUrl: '/m/u3?v=1'), brightness: brightness));
      await tester.pumpAndSettle();
      // Let the photo decode before the screenshot.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      expect(find.text('Fotoğrafı değiştirmek için dokun. Sadece ailendekiler görür.'), findsOneWidget);
      await _shot(tester, '3-bakici-fotografli$suffix');
    });
  }
}
