import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/api/api_client.dart';
import '../../core/security/parent_lock.dart';
import '../rides/rides.dart' show rideDay;

enum VaultCategory {
  identity('Identity'),
  health('Health'),
  insurance('Insurance'),
  school('School'),
  other('Other');

  const VaultCategory(this.wire);

  final String wire;

  static VaultCategory parse(String? s) => values.firstWhere((c) => c.wire == s, orElse: () => other);
}

class VaultPage {
  const VaultPage({required this.id, required this.contentType, this.size = 0});

  factory VaultPage.fromJson(Map<String, dynamic> j) =>
      VaultPage(id: j['id'] as String, contentType: j['contentType'] as String? ?? 'image/jpeg', size: (j['size'] as num?)?.toInt() ?? 0);

  final String id;
  final String contentType;
  final int size;

  bool get isPdf => contentType == 'application/pdf';
}

class VaultDoc {
  const VaultDoc({
    required this.id,
    required this.title,
    required this.category,
    this.childId,
    this.note,
    this.expiresOn,
    this.daysLeft,
    this.expiring = false,
    this.onHealthCard = false,
    this.caregiverIds = const [],
    this.pages = const [],
  });

  factory VaultDoc.fromJson(Map<String, dynamic> j) => VaultDoc(
        id: j['id'] as String,
        title: j['title'] as String,
        category: VaultCategory.parse(j['category'] as String?),
        childId: j['childId'] as String?,
        note: j['note'] as String?,
        expiresOn: j['expiresOn'] == null ? null : DateTime.parse(j['expiresOn'] as String),
        daysLeft: j['daysLeft'] as int?,
        expiring: j['expiring'] as bool? ?? false,
        onHealthCard: j['onHealthCard'] as bool? ?? false,
        caregiverIds: [for (final c in j['caregiverIds'] as List? ?? const []) c as String],
        pages: [for (final f in j['files'] as List? ?? const []) VaultPage.fromJson(f as Map<String, dynamic>)],
      );

  final String id;
  final String title;
  final VaultCategory category;

  /// Whose document; null for a parent's or the whole family's.
  final String? childId;
  final String? note;
  final DateTime? expiresOn;

  /// Days until [expiresOn]; negative once expired.
  final int? daysLeft;

  /// Expired or expiring within 30 days: shown orange.
  final bool expiring;
  final bool onHealthCard;

  /// Caregivers the document is open to (parents only see this).
  final List<String> caregiverIds;
  final List<VaultPage> pages;
}

abstract interface class VaultRepository {
  Future<List<VaultDoc>> list(String familyId);

  /// Creates a document when [id] is null.
  Future<VaultDoc> save(String familyId, String? id,
      {required String title, required VaultCategory category, String? childId, String? note, DateTime? expiresOn, bool onHealthCard = false});
  Future<void> delete(String familyId, String id);
  Future<VaultDoc> addPage(String familyId, String id, Uint8List bytes, String fileName);
  Future<VaultDoc> deletePage(String familyId, String id, String pageId);
  Future<VaultDoc> setCaregivers(String familyId, String id, List<String> userIds);
  Future<Uint8List> page(String familyId, String id, String pageId);
}

class ApiVaultRepository implements VaultRepository {
  ApiVaultRepository(this._api);

  final ApiClient _api;

  String _v(String familyId) => '/api/v1/families/$familyId/vault';

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<VaultDoc>> list(String familyId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>(_v(familyId));
        return [for (final d in res.data!) VaultDoc.fromJson(d as Map<String, dynamic>)];
      });

  @override
  Future<VaultDoc> save(String familyId, String? id,
          {required String title, required VaultCategory category, String? childId, String? note, DateTime? expiresOn, bool onHealthCard = false}) =>
      _call(() async {
        final body = {
          'title': title,
          'category': category.wire,
          'childId': childId,
          'note': note,
          'expiresOn': expiresOn == null ? null : rideDay(expiresOn),
          'onHealthCard': onHealthCard,
        };
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>(_v(familyId), data: body)
            : await _api.dio.put<Map<String, dynamic>>('${_v(familyId)}/$id', data: body);
        return VaultDoc.fromJson(res.data!);
      });

  @override
  Future<void> delete(String familyId, String id) => _call(() => _api.dio.delete<dynamic>('${_v(familyId)}/$id'));

  @override
  Future<VaultDoc> addPage(String familyId, String id, Uint8List bytes, String fileName) => _call(() async {
        final form = FormData.fromMap({'file': MultipartFile.fromBytes(bytes, filename: fileName)});
        return VaultDoc.fromJson((await _api.dio.post<Map<String, dynamic>>('${_v(familyId)}/$id/files', data: form)).data!);
      });

  @override
  Future<VaultDoc> deletePage(String familyId, String id, String pageId) =>
      _call(() async => VaultDoc.fromJson((await _api.dio.delete<Map<String, dynamic>>('${_v(familyId)}/$id/files/$pageId')).data!));

  @override
  Future<VaultDoc> setCaregivers(String familyId, String id, List<String> userIds) => _call(() async =>
      VaultDoc.fromJson((await _api.dio.put<Map<String, dynamic>>('${_v(familyId)}/$id/caregivers', data: {'userIds': userIds})).data!));

  @override
  Future<Uint8List> page(String familyId, String id, String pageId) => _call(() async {
        final res = await _api.dio.get<List<int>>('${_v(familyId)}/$id/files/$pageId', options: Options(responseType: ResponseType.bytes));
        return Uint8List.fromList(res.data!);
      });
}

final vaultRepositoryProvider = Provider<VaultRepository>((ref) => ApiVaultRepository(ref.watch(apiClientProvider)));

final vaultProvider = FutureProvider.autoDispose.family<List<VaultDoc>, String>((ref, familyId) => ref.watch(vaultRepositoryProvider).list(familyId));

/// One decrypted page, kept only while a screen shows it. Key: (familyId, documentId, pageId).
final vaultPageProvider = FutureProvider.autoDispose.family<Uint8List, (String, String, String)>(
    (ref, key) => ref.watch(vaultRepositoryProvider).page(key.$1, key.$2, key.$3));

/// Asks for the phone's own lock (fingerprint, face or PIN) before the vault opens.
abstract interface class VaultLock {
  /// True when the person passed, or when the phone has no lock to ask for.
  Future<bool> unlock(String reason);
}

/// Uses the Ebeveyn kilidi service, so the app has one phone-lock helper. The vault always asks, even when the
/// parent lock is turned off.
class ParentVaultLock implements VaultLock {
  ParentVaultLock(this._lock);

  final ParentLock _lock;

  @override
  Future<bool> unlock(String reason) => _lock.confirm(reason);
}

final vaultLockProvider = Provider<VaultLock>((ref) => ParentVaultLock(ref.watch(parentLockProvider)));

/// When the vault was last unlocked; it locks again after [vaultUnlockFor].
final vaultUnlockedAtProvider = StateProvider<DateTime?>((ref) => null);

const vaultUnlockFor = Duration(minutes: 5);

bool vaultUnlocked(DateTime? at) => at != null && DateTime.now().difference(at) < vaultUnlockFor;
