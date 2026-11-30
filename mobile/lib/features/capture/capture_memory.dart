import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/token_storage.dart';

/// A WhatsApp group the parent linked to children ("3-A Veliler" → Elif), kept only on this phone.
class ChatGroupLink {
  const ChatGroupLink({required this.childIds, this.lastMessageAt});

  factory ChatGroupLink.fromJson(Map<String, dynamic> j) => ChatGroupLink(
        childIds: [for (final c in (j['childIds'] as List? ?? const [])) c as String],
        lastMessageAt: DateTime.tryParse(j['lastMessageAt'] as String? ?? ''),
      );

  final List<String> childIds;

  /// Newest message already read; the next export of this group only reads newer ones.
  final DateTime? lastMessageAt;

  Map<String, dynamic> toJson() => {'childIds': childIds, if (lastMessageAt != null) 'lastMessageAt': lastMessageAt!.toIso8601String()};
}

/// Small per-phone memory for captures: the last "for whom" choice and linked WhatsApp groups.
/// Group names are the parent's own data, so they stay in secure storage and never go to the server.
abstract interface class CaptureMemory {
  Future<List<String>?> lastChildIds(String familyId);
  Future<void> setLastChildIds(String familyId, List<String> childIds);
  Future<ChatGroupLink?> group(String familyId, String groupName);
  Future<void> setGroup(String familyId, String groupName, ChatGroupLink? link);
}

class SecureCaptureMemory implements CaptureMemory {
  SecureCaptureMemory([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _key = 'hally.capture_memory';
  final FlutterSecureStorage _storage;

  Future<Map<String, dynamic>> _read() async {
    try {
      final raw = await _storage.read(key: _key);
      return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, dynamic> data) async {
    try {
      await _storage.write(key: _key, value: jsonEncode(data));
    } catch (_) {}
  }

  Map<String, dynamic> _family(Map<String, dynamic> all, String familyId) =>
      (all[familyId] as Map<String, dynamic>?) ?? <String, dynamic>{};

  @override
  Future<List<String>?> lastChildIds(String familyId) async {
    final last = _family(await _read(), familyId)['lastChildIds'] as List?;
    return last == null ? null : [for (final c in last) c as String];
  }

  @override
  Future<void> setLastChildIds(String familyId, List<String> childIds) async {
    final all = await _read();
    all[familyId] = {..._family(all, familyId), 'lastChildIds': childIds};
    await _write(all);
  }

  @override
  Future<ChatGroupLink?> group(String familyId, String groupName) async {
    final groups = _family(await _read(), familyId)['groups'] as Map<String, dynamic>?;
    final g = groups?[groupName] as Map<String, dynamic>?;
    return g == null ? null : ChatGroupLink.fromJson(g);
  }

  @override
  Future<void> setGroup(String familyId, String groupName, ChatGroupLink? link) async {
    final all = await _read();
    final family = _family(all, familyId);
    final groups = {...?(family['groups'] as Map<String, dynamic>?)};
    if (link == null) {
      groups.remove(groupName);
    } else {
      groups[groupName] = link.toJson();
    }
    all[familyId] = {...family, 'groups': groups};
    await _write(all);
  }
}

/// In-memory version for tests.
class MemoryCaptureMemory implements CaptureMemory {
  final _last = <String, List<String>>{};
  final _groups = <String, ChatGroupLink>{};

  @override
  Future<List<String>?> lastChildIds(String familyId) async => _last[familyId];
  @override
  Future<void> setLastChildIds(String familyId, List<String> childIds) async => _last[familyId] = childIds;
  @override
  Future<ChatGroupLink?> group(String familyId, String groupName) async => _groups['$familyId/$groupName'];
  @override
  Future<void> setGroup(String familyId, String groupName, ChatGroupLink? link) async =>
      link == null ? _groups.remove('$familyId/$groupName') : _groups['$familyId/$groupName'] = link;
}

final captureMemoryProvider = Provider<CaptureMemory>((ref) => SecureCaptureMemory());
