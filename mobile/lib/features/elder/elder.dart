import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/token_storage.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../expecting/pregnancy.dart';
import '../family/family_repository.dart';

/// How a "Yakınım" profile can be related to the family member who adds them. "Aile büyüğü" is never used.
const elderRelations = [
  'Mother',
  'Father',
  'MaternalGrandmother',
  'PaternalGrandmother',
  'Grandfather',
  'MotherInLaw',
  'FatherInLaw',
  'Other',
];

String relationLabel(AppLocalizations l10n, String? relation) => switch (relation) {
      'Mother' => l10n.relMother,
      'Father' => l10n.relFather,
      'MaternalGrandmother' => l10n.relMaternalGrandmother,
      'PaternalGrandmother' => l10n.relPaternalGrandmother,
      'Grandfather' => l10n.relGrandfather,
      'MotherInLaw' => l10n.relMotherInLaw,
      'FatherInLaw' => l10n.relFatherInLaw,
      _ => l10n.relOther,
    };

/// What the app calls a relative: their relation ("Annem") for the member who added them, otherwise (and for "Diğer")
/// their first name.
String elderName(AppLocalizations l10n, ChildProfile p) =>
    p.relation == null || p.relation == 'Other' || !p.relationMine ? p.firstName : relationLabel(l10n, p.relation);

/// A person's name on screen: a child's first name, a relative's relation.
String personName(AppLocalizations l10n, ChildProfile p) => p.isElder ? elderName(l10n, p) : p.firstName;

abstract interface class ElderRepository {
  /// Adds a "Yakınım" profile. [consentMode]: "self" (they answer on their own Kolay mod phone) or "attested" (the
  /// parent got their agreement in writing or in words; kept with the parent's name).
  Future<ChildProfile> addElder(String familyId,
      {required String firstName, required String relation, int? birthYear, String? color, required String consentMode});

  Future<ChildProfile> updateElder(String familyId, String id,
      {required String firstName, required String relation, int? birthYear, required String color});

  /// Setup wizard "Hally ile kime bakıyorsun?".
  Future<void> setCareFor(String familyId, {required bool children, required bool elders});
}

class ApiElderRepository implements ElderRepository {
  ApiElderRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ChildProfile> addElder(String familyId,
          {required String firstName, required String relation, int? birthYear, String? color, required String consentMode}) =>
      _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/children', data: {
          'firstName': firstName,
          'birthYear': birthYear,
          'color': color,
          'kind': 'Elder',
          'relation': relation,
          'consent': consentMode == 'attested',
          'consentMode': consentMode,
        });
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<ChildProfile> updateElder(String familyId, String id,
          {required String firstName, required String relation, int? birthYear, required String color}) =>
      _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/children/$id',
            data: {'firstName': firstName, 'birthYear': birthYear, 'color': color, 'relation': relation});
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<void> setCareFor(String familyId, {required bool children, required bool elders}) =>
      _call(() => _api.dio.put<dynamic>('/api/v1/families/$familyId/care-for', data: {'children': children, 'elders': elders}));
}

final elderRepositoryProvider = Provider<ElderRepository>((ref) => ApiElderRepository(ref.watch(apiClientProvider)));

/// Where the chosen profile ("Kimin gününe bakıyorsun?") is kept on this phone, so it is the user's own choice.
abstract interface class CareProfileStore {
  Future<(String?, bool)> read();
  Future<void> write(String? elderId, bool remember);
}

class SecureCareProfileStore implements CareProfileStore {
  SecureCareProfileStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  final FlutterSecureStorage _storage;
  static const _idKey = 'care_profile';
  static const _rememberKey = 'care_profile_remember';

  @override
  Future<(String?, bool)> read() async {
    try {
      final remember = await _storage.read(key: _rememberKey) != 'false';
      return (remember ? await _storage.read(key: _idKey) : null, remember);
    } catch (_) {
      return (null, true);
    }
  }

  @override
  Future<void> write(String? elderId, bool remember) async {
    try {
      await _storage.write(key: _rememberKey, value: remember ? 'true' : 'false');
      if (remember && elderId != null) {
        await _storage.write(key: _idKey, value: elderId);
      } else {
        await _storage.delete(key: _idKey);
      }
    } catch (_) {
      // Remembering is a convenience; the switch still works for this session.
    }
  }
}

/// In-memory store for tests.
class MemoryCareProfileStore implements CareProfileStore {
  MemoryCareProfileStore([this.elderId, this.remember = true]);

  String? elderId;
  bool remember;

  @override
  Future<(String?, bool)> read() async => (elderId, remember);

  @override
  Future<void> write(String? elderId, bool remember) async {
    this.elderId = remember ? elderId : null;
    this.remember = remember;
  }
}

final careProfileStoreProvider = Provider<CareProfileStore>((ref) => SecureCareProfileStore());

/// The chosen profile: [elderId] null = the children's day, else a relative's.
class CareProfile {
  const CareProfile({this.elderId, this.remember = true});

  final String? elderId;

  /// "Açılışta son seçtiğimi hatırla".
  final bool remember;
}

class CareProfileNotifier extends StateNotifier<CareProfile> {
  CareProfileNotifier(this._store) : super(const CareProfile()) {
    _store.read().then((v) {
      if (mounted && !_changed) state = CareProfile(elderId: v.$1, remember: v.$2);
    });
  }

  final CareProfileStore _store;
  bool _changed = false;

  void select(String? elderId) {
    _changed = true;
    state = CareProfile(elderId: elderId, remember: state.remember);
    _store.write(elderId, state.remember);
  }

  void setRemember(bool remember) {
    _changed = true;
    state = CareProfile(elderId: state.elderId, remember: remember);
    _store.write(state.elderId, remember);
  }
}

final careProfileProvider = StateNotifierProvider<CareProfileNotifier, CareProfile>((ref) => CareProfileNotifier(ref.watch(careProfileStoreProvider)));

/// The relative whose day the app shows, or null for the children's. A family with no children always shows a
/// relative; the choice is only kept while that relative is still in the family.
final activeElderProvider = Provider.family<ChildProfile?, String>((ref, familyId) {
  final family = ref.watch(familyProvider(familyId)).value;
  if (family == null) return null;
  final elders = family.elders;
  if (elders.isEmpty) return null;
  final id = ref.watch(careProfileProvider).elderId;
  final picked = elders.where((e) => e.id == id).firstOrNull;
  if (picked != null) return picked;
  // "Bebeğimiz" is picked instead.
  if (ref.watch(activePregnancyProvider(familyId)) != null) return null;
  if (family.children.isEmpty) return elders.first;
  return null;
});

/// Whether the profile switcher is worth showing: there is a relative or a pregnancy ("Bebeğimiz", [pregnancies]
/// profiles) and something else to switch to.
bool showsCareSwitcher(FamilyDetails family, [int pregnancies = 0]) {
  if (pregnancies == 0) return family.elders.isNotEmpty && (family.children.isNotEmpty || family.elders.length > 1);
  return (family.children.isNotEmpty ? 1 : 0) + family.elders.length + pregnancies > 1;
}

/// Today, Calendar and Tasks for the chosen profile, then the child filter chip. A relative's profile shows what is
/// tagged with them plus whole-family items; the children's profile leaves out what only concerns a relative.
List<T> filterForProfile<T>(WidgetRef ref, String familyId, List<T> items, List<String> Function(T) idsOf) {
  final family = ref.watch(familyProvider(familyId)).value;
  final child = ref.watch(childFilterProvider);
  // "Bebeğimiz": what concerns the whole family (nothing tagged with a child or relative).
  if (ref.watch(activePregnancyProvider(familyId)) != null) return items.where((i) => idsOf(i).isEmpty).toList();
  if (family == null || family.elders.isEmpty) return filterByChild(items, idsOf, child);
  final elder = ref.watch(activeElderProvider(familyId));
  if (elder != null) {
    return items.where((i) {
      final ids = idsOf(i);
      return ids.isEmpty || ids.contains(elder.id);
    }).toList();
  }
  final elderIds = {for (final e in family.elders) e.id};
  final forKids = items.where((i) {
    final ids = idsOf(i);
    return ids.isEmpty || ids.any((id) => !elderIds.contains(id));
  }).toList();
  // A relative picked on a shared screen (medicines) is not a child filter here.
  return elderIds.contains(child) ? forKids : filterByChild(forKids, idsOf, child);
}
