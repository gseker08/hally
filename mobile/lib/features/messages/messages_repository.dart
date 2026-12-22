import 'dart:collection';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';

/// The family chat's key; a direct chat's key is the other adult's user id; a chat with a child is `child:<childId>`.
const familyChatKey = 'family';

/// The chat with a child's phone.
String childChatKey(String childId) => 'child:$childId';

/// The children's own chats with each other, as a parent sees them (read-only): "siblings" for the group,
/// `sib:<childId>:<childId>` for two children. On a child's phone: `sib:<siblingId>` and `sib:all`.
const siblingsChatKey = 'siblings';

bool isSiblingChatKey(String key) => key == siblingsChatKey || key.startsWith('sib:');

class FamilyChatMessage {
  const FamilyChatMessage({
    required this.id,
    required this.senderUserId,
    this.senderChildId,
    this.senderName,
    required this.body,
    required this.createdAt,
    this.taskId,
    this.eventId,
    this.linkTitle,
    this.hasPhoto = false,
    this.voiceDurationMs,
    this.voiceWaveform,
    this.voiceTranscript,
  });

  factory FamilyChatMessage.fromJson(Map<String, dynamic> j) => FamilyChatMessage(
        id: j['id'] as String,
        // A message from a child's phone has no user id.
        senderUserId: j['senderUserId'] as String? ?? '',
        senderChildId: j['senderChildId'] as String?,
        senderName: j['senderName'] as String?,
        body: j['body'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        taskId: j['taskId'] as String?,
        eventId: j['eventId'] as String?,
        linkTitle: j['linkTitle'] as String?,
        hasPhoto: j['hasPhoto'] as bool? ?? false,
        voiceDurationMs: j['voiceDurationMs'] as int?,
        voiceWaveform: j['voiceWaveform'] as String?,
        voiceTranscript: j['voiceTranscript'] as String?,
      );

  final String id;

  /// Empty for a message written on a child's phone; then [senderChildId] is set.
  final String senderUserId;
  final String? senderChildId;

  /// Null when the sender has left the family.
  final String? senderName;
  final String body;

  /// As sent by the server (UTC). Kept unconverted so it can be passed back as the polling cursor.
  final DateTime createdAt;
  final String? taskId;
  final String? eventId;
  final String? linkTitle;

  /// The message carries a photo; [body] is then its caption and may be empty.
  final bool hasPhoto;

  /// Set for a voice message (then [body] is empty); the recording is fetched separately.
  final int? voiceDurationMs;

  /// Loudness bars of a voice message, digits 0-9.
  final String? voiceWaveform;

  /// The voice message as text, once someone in the chat turned it into text.
  final String? voiceTranscript;

  bool get isVoice => voiceDurationMs != null;
  Duration get voiceDuration => Duration(milliseconds: voiceDurationMs ?? 0);
}

/// How a message reads in a list or notification: its text, "📷 Fotoğraf" (or the caption), or "🎤 Sesli mesaj 0:12".
String chatPreview(FamilyChatMessage m, {required String photo, required String voice}) {
  if (m.isVoice) {
    final s = (m.voiceDuration.inMilliseconds / 1000).round();
    return '🎤 $voice ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
  if (!m.hasPhoto) return m.body;
  return '📷 ${m.body.isEmpty ? photo : m.body}';
}

class ChatSummary {
  const ChatSummary(
      {required this.key,
      required this.isFamily,
      this.isChild = false,
      this.isSibling = false,
      this.isSiblingGroup = false,
      this.childId,
      this.childBId,
      this.paired = true,
      this.otherUserId,
      this.otherName,
      this.lastMessage,
      required this.unread});

  factory ChatSummary.fromJson(Map<String, dynamic> j) => ChatSummary(
        key: j['key'] as String,
        isFamily: j['kind'] == 'Family',
        isChild: j['kind'] == 'Child',
        isSibling: j['kind'] == 'Sibling',
        isSiblingGroup: j['kind'] == 'Siblings',
        childId: j['childId'] as String?,
        childBId: j['childBId'] as String?,
        paired: j['paired'] as bool? ?? true,
        otherUserId: j['otherUserId'] as String?,
        otherName: j['otherName'] as String?,
        lastMessage: j['lastMessage'] == null ? null : FamilyChatMessage.fromJson(j['lastMessage'] as Map<String, dynamic>),
        unread: j['unread'] as int? ?? 0,
      );

  final String key;
  final bool isFamily;

  /// A chat between an adult and a child's phone. On the child's phone every chat is one.
  final bool isChild;

  /// A chat between two children (on a child's phone: with this sibling; for a parent: read-only).
  final bool isSibling;

  /// The "Kardeşler" group of all children with a paired phone.
  final bool isSiblingGroup;

  bool get isSiblings => isSibling || isSiblingGroup;

  /// Child chats: the child. A sibling chat: the sibling (child's phone) or the first child (parent).
  final String? childId;

  /// A parent's view of a sibling chat: the second child.
  final String? childBId;

  /// Child chats: the child has a paired phone, so messages and calls reach them.
  final bool paired;
  final String? otherUserId;
  final String? otherName;
  final FamilyChatMessage? lastMessage;
  final int unread;
}

class ChatList {
  const ChatList({required this.chats, required this.totalUnread});

  final List<ChatSummary> chats;
  final int totalUnread;
}

abstract interface class MessagesRepository {
  Future<ChatList> chats(String familyId);

  /// The latest page, or the messages after [after] (polling), or before [before] (history). Oldest first.
  Future<List<FamilyChatMessage>> messages(String familyId, String key, {DateTime? after, DateTime? before});
  Future<FamilyChatMessage> send(String familyId, String key, String body, {String? taskId, String? eventId});
  Future<void> markRead(String familyId, String key);

  /// Sends a photo (JPEG, PNG, WebP or HEIC, up to 10 MB) with an optional caption.
  Future<FamilyChatMessage> sendPhoto(String familyId, String key, List<int> bytes, String fileName, String contentType, {String? caption});

  /// The photo of a message. Photos never change, so implementations may cache them.
  Future<Uint8List> photo(String familyId, String key, String messageId);

  /// Deletes one of my own messages for everyone (a photo also leaves the family album).
  Future<void> deleteMessage(String familyId, String key, String messageId);

  /// Sends a voice message (M4A, up to two minutes) with its loudness bars.
  Future<FamilyChatMessage> sendVoice(String familyId, String key, List<int> bytes, Duration duration, String waveform);

  /// The recording of a voice message. Recordings never change, so implementations may cache them.
  Future<Uint8List> voice(String familyId, String key, String messageId);

  /// Turns a voice message into text (AI service; ask for AI consent first). Kept on the server for the whole chat.
  Future<String> transcribe(String familyId, String key, String messageId);
}

/// Multipart body of a voice message upload, shared by the adult and child endpoints.
FormData voiceForm(List<int> bytes, Duration duration, String waveform) => FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: 'voice.m4a', contentType: DioMediaType.parse('audio/mp4')),
      'durationMs': duration.inMilliseconds.toString(),
      if (waveform.isNotEmpty) 'waveform': waveform,
    });

class ApiMessagesRepository implements MessagesRepository {
  ApiMessagesRepository(this._api);

  final ApiClient _api;

  Future<T> _guard<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  String _base(String familyId) => '/api/v1/families/$familyId/chats';

  @override
  Future<ChatList> chats(String familyId) => _guard(() async {
        final res = await _api.dio.get<Map<String, dynamic>>(_base(familyId));
        final d = res.data!;
        return ChatList(
          chats: [for (final c in d['chats'] as List) ChatSummary.fromJson(c as Map<String, dynamic>)],
          totalUnread: d['totalUnread'] as int? ?? 0,
        );
      });

  @override
  Future<List<FamilyChatMessage>> messages(String familyId, String key, {DateTime? after, DateTime? before}) => _guard(() async {
        final res = await _api.dio.get<List<dynamic>>('${_base(familyId)}/$key/messages', queryParameters: {
          if (after != null) 'after': after.toUtc().toIso8601String(),
          if (before != null) 'before': before.toUtc().toIso8601String(),
        });
        return [for (final m in res.data!) FamilyChatMessage.fromJson(m as Map<String, dynamic>)];
      });

  @override
  Future<FamilyChatMessage> send(String familyId, String key, String body, {String? taskId, String? eventId}) => _guard(() async {
        final res =
            await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$key/messages', data: {'body': body, 'taskId': taskId, 'eventId': eventId});
        return FamilyChatMessage.fromJson(res.data!);
      });

  @override
  Future<void> markRead(String familyId, String key) => _guard(() => _api.dio.post<dynamic>('${_base(familyId)}/$key/read'));

  @override
  Future<FamilyChatMessage> sendPhoto(String familyId, String key, List<int> bytes, String fileName, String contentType, {String? caption}) =>
      _guard(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$key/photos',
            data: FormData.fromMap({
              'file': MultipartFile.fromBytes(bytes, filename: fileName, contentType: DioMediaType.parse(contentType)),
              if (caption != null && caption.trim().isNotEmpty) 'caption': caption.trim(),
            }));
        return FamilyChatMessage.fromJson(res.data!);
      });

  @override
  Future<void> deleteMessage(String familyId, String key, String messageId) =>
      _guard(() => _api.dio.delete<dynamic>('${_base(familyId)}/$key/messages/$messageId'));

  @override
  Future<FamilyChatMessage> sendVoice(String familyId, String key, List<int> bytes, Duration duration, String waveform) => _guard(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$key/voice', data: voiceForm(bytes, duration, waveform));
        return FamilyChatMessage.fromJson(res.data!);
      });

  @override
  Future<String> transcribe(String familyId, String key, String messageId) => _guard(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('${_base(familyId)}/$key/messages/$messageId/transcript');
        return res.data!['text'] as String? ?? '';
      });

  final _voices = LinkedHashMap<String, Future<Uint8List>>();

  @override
  Future<Uint8List> voice(String familyId, String key, String messageId) {
    final cached = _voices.remove(messageId);
    if (cached != null) return _voices[messageId] = cached;
    final future = _guard(() async {
      final res =
          await _api.dio.get<List<int>>('${_base(familyId)}/$key/messages/$messageId/voice', options: Options(responseType: ResponseType.bytes));
      return Uint8List.fromList(res.data!);
    });
    _voices[messageId] = future;
    future.catchError((Object _) {
      _voices.remove(messageId);
      return Uint8List(0);
    });
    while (_voices.length > 20) {
      _voices.remove(_voices.keys.first);
    }
    return future;
  }

  /// Recently viewed photos, so scrolling back and forth does not download them again.
  final _photos = LinkedHashMap<String, Future<Uint8List>>();
  static const _cacheSize = 40;

  @override
  Future<Uint8List> photo(String familyId, String key, String messageId) {
    final cached = _photos.remove(messageId);
    if (cached != null) return _photos[messageId] = cached;
    final future = _guard(() async {
      final res =
          await _api.dio.get<List<int>>('${_base(familyId)}/$key/messages/$messageId/photo', options: Options(responseType: ResponseType.bytes));
      return Uint8List.fromList(res.data!);
    });
    _photos[messageId] = future;
    // A failed download is not kept, so the next try fetches again.
    future.catchError((Object _) {
      _photos.remove(messageId);
      return Uint8List(0);
    });
    while (_photos.length > _cacheSize) {
      _photos.remove(_photos.keys.first);
    }
    return future;
  }
}

final messagesRepositoryProvider = Provider<MessagesRepository>((ref) => ApiMessagesRepository(ref.watch(apiClientProvider)));

final chatListProvider =
    FutureProvider.autoDispose.family<ChatList, String>((ref, familyId) => ref.watch(messagesRepositoryProvider).chats(familyId));
