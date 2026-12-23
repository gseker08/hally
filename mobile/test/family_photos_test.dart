import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/brand.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/core/design/widgets.dart';
import 'package:hally/features/family/child_photo.dart';
import 'package:hally/features/family/family_photos.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Repo implements FamilyRepository {
  final calls = <String>[];
  bool fail = false;

  @override
  Future<String?> setFamilyPhoto(String familyId, Uint8List bytes) async {
    if (fail) throw Exception('offline');
    calls.add('family $familyId ${bytes.length}');
    return '/api/v1/families/$familyId/photo?v=2';
  }

  @override
  Future<void> deleteFamilyPhoto(String familyId) async => calls.add('unfamily $familyId');

  @override
  Future<String?> setMyPhoto(String familyId, Uint8List bytes) async {
    calls.add('me $familyId ${bytes.length}');
    return '/x?v=1';
  }

  @override
  Future<void> deleteMyPhoto(String familyId) async => calls.add('unme $familyId');

  @override
  Future<String?> setMemberPhoto(String familyId, String userId, Uint8List bytes) async {
    calls.add('member $familyId $userId ${bytes.length}');
    return '/m/$userId?v=2';
  }

  @override
  Future<void> deleteMemberPhoto(String familyId, String userId) async => calls.add('unmember $familyId $userId');

  @override
  Future<void> setMyLook(String familyId, String? look) async => calls.add('look $familyId $look');

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

// A valid 1x1 PNG.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

FamilyDetails _family({String? photoUrl}) => FamilyDetails(
      id: 'f1',
      name: 'Yılmaz',
      timeZoneId: 'Europe/Istanbul',
      photoUrl: photoUrl,
      members: const [
        FamilyMember(userId: 'u1', displayName: 'Ayşe', role: 'Owner', photoUrl: '/m/u1?v=1'),
        FamilyMember(userId: 'u2', displayName: 'Zeynep', role: 'Caregiver'),
      ],
    );

Widget _host(_Repo repo, Widget Function(BuildContext context, WidgetRef ref) builder) => ProviderScope(
      overrides: [
        familyRepositoryProvider.overrideWithValue(repo),
        childPhotoProvider.overrideWith((ref, url) async => _png),
        childPhotoPickerProvider.overrideWithValue((context, source) async => _png),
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
        home: Scaffold(body: Center(child: Consumer(builder: (context, ref, _) => builder(context, ref)))),
      ),
    );

void main() {
  testWidgets('a parent picks a family photo from the gallery', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_host(repo, (context, ref) => TextButton(onPressed: () => changeFamilyPhoto(context, ref, _family()), child: const Text('open'))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Aile fotoğrafı'), findsOneWidget);
    expect(find.byKey(const Key('child.photo.remove')), findsNothing, reason: 'nothing to remove yet');
    await tester.tap(find.byKey(const Key('child.photo.gallery')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['family f1 ${_png.length}']);
  });

  testWidgets('a family photo can be removed', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_host(
        repo, (context, ref) => TextButton(onPressed: () => changeFamilyPhoto(context, ref, _family(photoUrl: '/f?v=1')), child: const Text('open'))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('child.photo.remove')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['unfamily f1']);
  });

  testWidgets('a failed upload says so', (tester) async {
    final repo = _Repo()..fail = true;
    await tester.pumpWidget(_host(repo, (context, ref) => TextButton(onPressed: () => changeFamilyPhoto(context, ref, _family()), child: const Text('open'))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('child.photo.camera')));
    await tester.pumpAndSettle();
    expect(find.text('Fotoğraf yüklenemedi. Tekrar dene.'), findsOneWidget);
  });

  testWidgets('any adult sets their own photo', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_host(repo, (context, ref) => TextButton(onPressed: () => changeMyPhoto(context, ref, 'f1', hasPhoto: true, name: 'Ayşe'), child: const Text('open'))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('child.photo.gallery')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['me f1 ${_png.length}']);
  });

  testWidgets('a parent adds a photo for the caregiver', (tester) async {
    final repo = _Repo();
    final zeynep = _family().members.last;
    await tester.pumpWidget(_host(repo, (context, ref) => TextButton(onPressed: () => changeMemberPhoto(context, ref, 'f1', zeynep), child: const Text('open'))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('child.photo.remove')), findsNothing, reason: 'nothing to remove yet');
    await tester.tap(find.byKey(const Key('child.photo.camera')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['member f1 u2 ${_png.length}']);
  });

  testWidgets('choosing a drawing saves the look and replaces the photo', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(_host(repo, (context, ref) => TextButton(onPressed: () => changeMyPhoto(context, ref, 'f1', hasPhoto: true, name: 'Ayşe'), child: const Text('open'))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('child.photo.drawing')));
    await tester.pumpAndSettle();
    expect(find.text('Profil görünümü'), findsOneWidget);
    await tester.tap(find.byKey(const Key('look.drawing.womanBob')));
    await tester.ensureVisible(find.byKey(const Key('look.bg.sage')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('look.bg.sage')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('look.save')));
    await tester.tap(find.byKey(const Key('look.save')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['look f1 womanBob:sage', 'unme f1']);
  });

  testWidgets('members show their photo, or their initial when they have none', (tester) async {
    final family = _family();
    await tester.pumpWidget(_host(
      _Repo(),
      (context, ref) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final m in family.members) MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 40),
        const FamilyPhoto(photoUrl: null, size: 40),
      ]),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Z'), findsOneWidget);
    expect(find.byType(HallyAvatar), findsOneWidget);
    expect(find.byType(HallyMark), findsOneWidget);
    expect(family.photoOf('u1'), '/m/u1?v=1');
    expect(family.photoOf('u2'), isNull);
  });
}
