import 'dart:collection';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

/// A chat photo in the family album.
class AlbumPhoto {
  const AlbumPhoto({
    required this.id,
    required this.messageId,
    this.chatKey,
    this.fromFamilyChat = true,
    required this.senderUserId,
    this.senderName,
    this.caption = '',
    required this.takenAt,
    this.favorite = false,
    this.childIds = const [],
    this.canRemove = false,
  });

  factory AlbumPhoto.fromJson(Map<String, dynamic> j) => AlbumPhoto(
        id: j['id'] as String,
        messageId: j['messageId'] as String,
        chatKey: j['chatKey'] as String?,
        fromFamilyChat: j['fromFamilyChat'] as bool? ?? true,
        senderUserId: j['senderUserId'] as String? ?? '',
        senderName: j['senderName'] as String?,
        caption: j['caption'] as String? ?? '',
        takenAt: DateTime.parse(j['takenAt'] as String),
        favorite: j['favorite'] as bool? ?? false,
        childIds: [for (final c in j['childIds'] as List? ?? const []) c as String],
        canRemove: j['canRemove'] as bool? ?? false,
      );

  final String id;
  final String messageId;

  /// My key for the chat it came from; null when it came from a direct chat I am not in.
  final String? chatKey;
  final bool fromFamilyChat;
  final String senderUserId;

  /// Null when the sender has left the family.
  final String? senderName;
  final String caption;
  final DateTime takenAt;
  final bool favorite;
  final List<String> childIds;

  /// I may take it out of the album (a parent, the sender, or whoever added it).
  final bool canRemove;

  AlbumPhoto copyWith({bool? favorite, List<String>? childIds}) => AlbumPhoto(
        id: id,
        messageId: messageId,
        chatKey: chatKey,
        fromFamilyChat: fromFamilyChat,
        senderUserId: senderUserId,
        senderName: senderName,
        caption: caption,
        takenAt: takenAt,
        favorite: favorite ?? this.favorite,
        childIds: childIds ?? this.childIds,
        canRemove: canRemove,
      );
}

/// One month of the album, newest month first.
class AlbumMonth {
  const AlbumMonth(this.month, this.photos);

  /// The first day of the month (local time).
  final DateTime month;
  final List<AlbumPhoto> photos;
}

List<AlbumMonth> groupByMonth(List<AlbumPhoto> photos) {
  final months = <DateTime, List<AlbumPhoto>>{};
  for (final p in photos) {
    final local = p.takenAt.toLocal();
    months.putIfAbsent(DateTime(local.year, local.month), () => []).add(p);
  }
  final keys = months.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final k in keys) AlbumMonth(k, months[k]!..sort((a, b) => b.takenAt.compareTo(a.takenAt))),
  ];
}

/// Which photos the album shows: everything, one child's, or the favourites.
sealed class AlbumFilter {
  const AlbumFilter();
}

class AlbumAll extends AlbumFilter {
  const AlbumAll();
}

class AlbumChild extends AlbumFilter {
  const AlbumChild(this.childId);

  final String childId;
}

class AlbumFavorites extends AlbumFilter {
  const AlbumFavorites();
}

List<AlbumPhoto> filterAlbum(List<AlbumPhoto> photos, AlbumFilter filter) => switch (filter) {
      AlbumAll() => photos,
      AlbumChild(:final childId) => photos.where((p) => p.childIds.contains(childId)).toList(),
      AlbumFavorites() => photos.where((p) => p.favorite).toList(),
    };

abstract interface class AlbumRepository {
  Future<List<AlbumPhoto>> list(String familyId);

  /// "Albüme ekle" for a direct-chat photo.
  Future<AlbumPhoto> add(String familyId, String messageId);
  Future<AlbumPhoto> update(String familyId, String id, {bool? favorite, List<String>? childIds});

  /// "Albümden çıkar": the chat message stays.
  Future<void> remove(String familyId, String id);

  /// The photo, decrypted. Photos never change, so it may be cached.
  Future<Uint8List> photo(String familyId, String id);
}

class ApiAlbumRepository implements AlbumRepository {
  ApiAlbumRepository(this._api);

  final ApiClient _api;

  String _base(String familyId) => '/api/v1/families/$familyId/album';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<AlbumPhoto>> list(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_base(familyId));
        return [for (final p in res.data!) AlbumPhoto.fromJson(p as Map<String, dynamic>)];
      });

  @override
  Future<AlbumPhoto> add(String familyId, String messageId) => _call(() async =>
      AlbumPhoto.fromJson((await _api.dio.post<Map<String, dynamic>>(_base(familyId), data: {'messageId': messageId})).data!));

  @override
  Future<AlbumPhoto> update(String familyId, String id, {bool? favorite, List<String>? childIds}) => _call(() async => AlbumPhoto.fromJson(
      (await _api.dio.put<Map<String, dynamic>>('${_base(familyId)}/$id', data: {'favorite': favorite, 'childIds': childIds})).data!));

  @override
  Future<void> remove(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('${_base(familyId)}/$id'));

  final _photos = LinkedHashMap<String, Future<Uint8List>>();
  static const _cacheSize = 60;

  @override
  Future<Uint8List> photo(String familyId, String id) {
    final cached = _photos.remove(id);
    if (cached != null) return _photos[id] = cached;
    final future = _call(() async {
      final res = await _api.dio.get<List<int>>('${_base(familyId)}/$id/photo', options: Options(responseType: ResponseType.bytes));
      return Uint8List.fromList(res.data!);
    });
    _photos[id] = future;
    future.catchError((Object _) {
      _photos.remove(id);
      return Uint8List(0);
    });
    while (_photos.length > _cacheSize) {
      _photos.remove(_photos.keys.first);
    }
    return future;
  }
}

final albumRepositoryProvider = Provider<AlbumRepository>((ref) => ApiAlbumRepository(ref.watch(apiClientProvider)));

final albumProvider = FutureProvider.autoDispose.family<List<AlbumPhoto>, String>((ref, familyId) => ref.watch(albumRepositoryProvider).list(familyId));

final albumPhotoBytesProvider =
    FutureProvider.autoDispose.family<Uint8List, (String, String)>((ref, key) => ref.watch(albumRepositoryProvider).photo(key.$1, key.$2));
