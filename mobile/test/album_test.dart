import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/album/album.dart';
import 'package:hally/features/album/album_screen.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

const _me = Me(id: 'u1', displayName: 'Güler', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Şeker')]);

// 1x1 transparent PNG.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=');

class _FakeAlbum implements AlbumRepository {
  _FakeAlbum(this.data);

  final List<AlbumPhoto> data;
  final removed = <String>[];

  @override
  Future<List<AlbumPhoto>> list(String familyId) async => List.of(data);

  @override
  Future<AlbumPhoto> update(String familyId, String id, {bool? favorite, List<String>? childIds}) async {
    final i = data.indexWhere((p) => p.id == id);
    return data[i] = data[i].copyWith(favorite: favorite, childIds: childIds);
  }

  @override
  Future<void> remove(String familyId, String id) async {
    removed.add(id);
    data.removeWhere((p) => p.id == id);
  }

  @override
  Future<Uint8List> photo(String familyId, String id) async => _png;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<AlbumPhoto> _photos() => [
      AlbumPhoto(
          id: 'p1',
          messageId: 'm1',
          chatKey: 'family',
          senderUserId: 'u2',
          senderName: 'Mehmet',
          caption: 'Anneannenin pastası',
          takenAt: DateTime(2026, 11, 28, 15)),
      AlbumPhoto(id: 'p2', messageId: 'm2', chatKey: 'family', senderUserId: 'u1', senderName: 'Güler', takenAt: DateTime(2026, 11, 20, 9), canRemove: true),
      AlbumPhoto(
          id: 'p3',
          messageId: 'm3',
          fromFamilyChat: false,
          senderUserId: 'u2',
          senderName: 'Mehmet',
          takenAt: DateTime(2026, 10, 3, 12),
          favorite: true,
          childIds: const ['c1']),
    ];

Widget _app(Widget home, _FakeAlbum repo) => ProviderScope(
      overrides: [
        meProvider.overrideWith((ref) async => _me),
        albumRepositoryProvider.overrideWithValue(repo),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(
            id: 'f1',
            name: 'Şeker',
            timeZoneId: 'Europe/Istanbul',
            members: [],
            children: [ChildProfile(id: 'c1', firstName: 'Ela'), ChildProfile(id: 'c2', firstName: 'Can')])),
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
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  test('photos are grouped by month, newest first', () {
    final months = groupByMonth(_photos());
    expect(months.map((m) => m.month), [DateTime(2026, 11), DateTime(2026, 10)]);
    expect(months.first.photos.map((p) => p.id), ['p1', 'p2']);
    expect(filterAlbum(_photos(), const AlbumChild('c1')).map((p) => p.id), ['p3']);
    expect(filterAlbum(_photos(), const AlbumFavorites()).map((p) => p.id), ['p3']);
  });

  testWidgets('the album shows months with counts and filters by child and favourites', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(const AlbumScreen(), _FakeAlbum(_photos())));
    await tester.pumpAndSettle();
    expect(find.text('Aile albümü'), findsOneWidget);
    expect(find.textContaining('Kasım 2026'), findsOneWidget);
    expect(find.textContaining('2 fotoğraf'), findsOneWidget);
    expect(find.textContaining('Ekim 2026'), findsOneWidget);
    expect(find.byKey(const Key('album.photo.p1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('album.filter.c1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('album.photo.p1')), findsNothing);
    expect(find.byKey(const Key('album.photo.p3')), findsOneWidget);

    await tester.tap(find.byKey(const Key('album.filter.favorites')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('album.photo.p3')), findsOneWidget);

    await tester.tap(find.byKey(const Key('album.filter.c2')));
    await tester.pumpAndSettle();
    expect(find.text('Burada fotoğraf yok'), findsOneWidget);
  });

  testWidgets('a photo shows its caption and offers only the actions I may use', (tester) async {
    _phone(tester);
    final repo = _FakeAlbum(_photos());
    await tester.pumpWidget(_app(const AlbumPhotoPage(familyId: 'f1', photoId: 'p1'), repo));
    await tester.pumpAndSettle();
    expect(find.text('“Anneannenin pastası”'), findsOneWidget);
    expect(find.text('Mehmet · Aile sohbeti'), findsOneWidget);
    expect(find.byKey(const Key('album.chat')), findsOneWidget);
    expect(find.byKey(const Key('album.remove')), findsNothing, reason: 'not mine and I am not a parent here');

    await tester.tap(find.byKey(const Key('album.tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('childPicker.c1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('childPicker.c2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('album.tag.save')));
    await tester.pumpAndSettle();
    expect(repo.data.first.childIds, ['c1', 'c2']);
    expect(find.text('Mehmet · Aile sohbeti · Ela, Can etiketli'), findsOneWidget);

    await tester.tap(find.byKey(const Key('album.favorite')));
    await tester.pumpAndSettle();
    expect(repo.data.first.favorite, isTrue);
  });

  testWidgets('a direct-chat photo from a chat I am not in has no "Sohbette gör"; my own can be removed', (tester) async {
    _phone(tester);
    final repo = _FakeAlbum(_photos());
    await tester.pumpWidget(_app(const AlbumPhotoPage(familyId: 'f1', photoId: 'p3'), repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('album.chat')), findsNothing);
    expect(find.text('Mehmet · Birebir sohbet · Ela etiketli'), findsOneWidget);

    await tester.pumpWidget(_app(const AlbumPhotoPage(familyId: 'f1', photoId: 'p2'), repo));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('album.remove')));
    await tester.pumpAndSettle();
    expect(find.text('Fotoğraf sadece albümden kalkar; sohbetteki mesaj olduğu gibi durur.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('album.remove.confirm')));
    await tester.pumpAndSettle();
    expect(repo.removed, ['p2']);
  });
}
