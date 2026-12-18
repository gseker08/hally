import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/token_storage.dart';
import '../capture/capture_models.dart';
import '../planning/planning_repository.dart';
import 'briefing.dart';

class ChatEntry {
  const ChatEntry({required this.id, required this.fromUser, required this.text, this.proposals = const [], this.fallback = false, this.briefing, this.taskSuggestions = const []});

  final String id;
  final bool fromUser;
  final String text;
  final List<Proposal> proposals;
  final bool fallback;

  /// "Bugün ne var?": the day as lines, read aloud with the phone's voice.
  final Briefing? briefing;

  /// "Yüzme çantasını hazırladım": open tasks Hally thinks are done. Shown as a card; nothing completes until the parent taps.
  final List<TaskItem> taskSuggestions;
}

class AssistantReply {
  const AssistantReply({required this.conversationId, required this.reply, this.heavyUseNotice});

  final String conversationId;
  final ChatEntry reply;

  /// Plus: set (300) once the family sent that many messages to Hally this month. Only a note; nothing stops.
  final int? heavyUseNotice;
}

/// Remembers the month the "you used Hally a lot" note was shown on this phone, so it appears once a month.
abstract interface class HeavyUseNoticeStore {
  Future<String?> lastMonth();
  Future<void> remember(String month);
}

class SecureHeavyUseNoticeStore implements HeavyUseNoticeStore {
  SecureHeavyUseNoticeStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _key = 'hally.heavy_use_notice_month';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> lastMonth() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> remember(String month) async {
    try {
      await _storage.write(key: _key, value: month);
    } catch (_) {}
  }
}

final heavyUseNoticeStoreProvider = Provider<HeavyUseNoticeStore>((ref) => SecureHeavyUseNoticeStore());

abstract interface class AssistantRepository {
  Future<AssistantReply> send(String familyId, String text, {String? conversationId});
}

class ApiAssistantRepository implements AssistantRepository {
  ApiAssistantRepository(this._api);

  final ApiClient _api;

  @override
  Future<AssistantReply> send(String familyId, String text, {String? conversationId}) async {
    try {
      final d =
          (await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/assistant/messages', data: {'conversationId': conversationId, 'text': text},
              // Looking things up takes the assistant several rounds.
              options: Options(receiveTimeout: const Duration(minutes: 3))))
              .data!;
      final r = d['reply'] as Map<String, dynamic>;
      return AssistantReply(
        conversationId: d['conversationId'] as String,
        heavyUseNotice: (d['heavyUseNotice'] as num?)?.toInt(),
        reply: ChatEntry(
          id: r['id'] as String,
          fromUser: false,
          text: r['content'] as String,
          fallback: r['fallback'] as bool? ?? false,
          proposals: [for (final p in d['proposals'] as List) Proposal.fromJson(p as Map<String, dynamic>)],
          // Older servers send no taskSuggestions.
          taskSuggestions: [for (final t in d['taskSuggestions'] as List? ?? const []) TaskItem.fromJson(t as Map<String, dynamic>)],
        ),
      );
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }
}

final assistantRepositoryProvider = Provider<AssistantRepository>((ref) => ApiAssistantRepository(ref.watch(apiClientProvider)));
