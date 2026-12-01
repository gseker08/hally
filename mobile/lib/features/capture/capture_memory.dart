import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/token_storage.dart';

/// Small per-phone memory for captures: the last "for whom" choice, kept in secure storage on this phone.
abstract interface class CaptureMemory {
  Future<List<String>?> lastChildIds(String familyId);
  Future<void> setLastChildIds(String familyId, List<String> childIds);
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
    all[familyId] = {..._family(all, familyId), 'lastChildIds': childIds}..remove('groups'); // drops group links kept by older versions
    await _write(all);
  }
}

/// In-memory version for tests.
class MemoryCaptureMemory implements CaptureMemory {
  final _last = <String, List<String>>{};

  @override
  Future<List<String>?> lastChildIds(String familyId) async => _last[familyId];
  @override
  Future<void> setLastChildIds(String familyId, List<String> childIds) async => _last[familyId] = childIds;
}

final captureMemoryProvider = Provider<CaptureMemory>((ref) => SecureCaptureMemory());
