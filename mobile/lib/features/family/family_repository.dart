import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/faces.dart';

class FamilyMember {
  const FamilyMember({
    required this.userId,
    required this.displayName,
    required this.role,
    this.accessUntil,
    this.childIds = const [],
    this.canSeeHealth = true,
    this.kinship,
    this.departing = false,
    this.askHandoff = false,
    this.askNote = false,
    this.photoUrl,
    this.canPropose = true,
    this.canProposeDelete = true,
    this.look,
  });

  factory FamilyMember.fromJson(Map<String, dynamic> m) => FamilyMember(
        userId: m['userId'] as String,
        displayName: m['displayName'] as String,
        role: m['role'] as String,
        accessUntil: m['accessUntil'] == null ? null : DateTime.parse(m['accessUntil'] as String).toLocal(),
        childIds: [for (final id in m['childIds'] as List? ?? const []) id as String],
        canSeeHealth: m['canSeeHealth'] as bool? ?? true,
        kinship: m['kinship'] as String?,
        departing: m['departing'] as bool? ?? false,
        askHandoff: m['askHandoff'] as bool? ?? false,
        askNote: m['askNote'] as bool? ?? false,
        photoUrl: m['photoUrl'] as String?,
        canPropose: m['canPropose'] as bool? ?? true,
        canProposeDelete: m['canProposeDelete'] as bool? ?? true,
        look: m['look'] as String?,
      );

  final String userId;
  final String displayName;

  /// Owner or Adult (parents, equal rights) or Caregiver.
  final String role;

  /// Caregivers: when access ends (null = until a parent removes them).
  final DateTime? accessUntil;

  /// Caregivers: the children they look after; empty means all.
  final List<String> childIds;

  /// Caregivers: may read the health card. Always true for parents.
  final bool canSeeHealth;

  /// Relatives ("Aile üyesi"): how they are related, e.g. "PaternalGrandmother". Null for others.
  final String? kinship;

  /// Caregivers: a parent planned their departure ("Ayrılık planla"); [accessUntil] is the end of the last day.
  final bool departing;

  /// Departing: asked for a last "Günü bitir" report on the last day.
  final bool askHandoff;

  /// Departing: asked for a "Bilmeniz gerekenler" note on the last day.
  final bool askNote;

  /// Departing: the last day (local), i.e. the day before access ends at midnight.
  DateTime? get lastDay {
    if (!departing || accessUntil == null) return null;
    final d = accessUntil!.subtract(const Duration(minutes: 1));
    return DateTime(d.year, d.month, d.day);
  }

  /// Relative API path of the member's own photo in this family; it changes whenever the photo does. Null shows the initial.
  final String? photoUrl;

  /// Caregivers: may suggest adding or changing timetable, exam, habit, task and chore records ("Ekleme ve düzenleme
  /// önerebilsin"); every suggestion waits for a parent. Always true for parents.
  final bool canPropose;

  /// Caregivers: may also suggest deleting them ("Silme önerebilsin"). Always true for parents.
  final bool canProposeDelete;

  /// "Profil görünümü": the drawn avatar ("drawing:background", see HallyLooks), or null for the initial.
  final String? look;

  bool get isCaregiver => role == 'Caregiver';

  /// A relative: a caregiver's rights, shown with their kinship, no departure flow.
  bool get isRelative => isCaregiver && kinship != null;
}

/// What a caregiver can reach. Null [until] = no end; empty [childIds] = every child.
class CaregiverAccess {
  const CaregiverAccess({this.until, this.childIds = const [], this.canSeeHealth = false, this.kinship, this.canPropose, this.canProposeDelete});

  final DateTime? until;
  final List<String> childIds;
  final bool canSeeHealth;

  /// Set for a relative; null leaves it unchanged on update.
  final String? kinship;

  /// "Ekleme ve düzenleme önerebilsin" / "Silme önerebilsin"; null leaves them unchanged (new invites: on / off).
  final bool? canPropose;
  final bool? canProposeDelete;

  Map<String, dynamic> toJson() => {
        'accessUntil': until?.toUtc().toIso8601String(),
        'childIds': childIds,
        'canSeeHealth': canSeeHealth,
        if (kinship != null) 'kinship': kinship,
        if (canPropose != null) 'canPropose': canPropose,
        if (canProposeDelete != null) 'canProposeDelete': canProposeDelete,
      };
}

/// A person the family looks after: a child, or an elderly relative ("Yakınım", [isElder]). First name only, an
/// optional birth year, a colour key (see `childColor`) and an optional photo.
class ChildProfile {
  const ChildProfile(
      {required this.id,
      required this.firstName,
      this.birthYear,
      this.color = 'sky',
      this.photoUrl,
      this.kind = 'Child',
      this.relation,
      this.relationOf,
      this.relationMine = true,
      this.healthConsent = 'none',
      this.pausedAt,
      this.look,
      this.bornOn});

  factory ChildProfile.fromJson(Map<String, dynamic> j) => ChildProfile(
        id: j['id'] as String,
        firstName: j['firstName'] as String,
        birthYear: j['birthYear'] as int?,
        color: j['color'] as String? ?? 'sky',
        photoUrl: j['photoUrl'] as String?,
        kind: j['kind'] as String? ?? 'Child',
        relation: j['relation'] as String?,
        relationOf: j['relationOf'] as String?,
        healthConsent: j['healthConsent'] as String? ?? 'none',
        pausedAt: j['pausedAt'] == null ? null : DateTime.parse(j['pausedAt'] as String).toLocal(),
        look: j['look'] as String?,
        bornOn: j['bornOn'] == null ? null : DateTime.parse(j['bornOn'] as String),
      );

  /// The same profile as [viewerId] sees it: "Annem" is only that member's mother (see [relationMine]).
  ChildProfile forViewer(String? viewerId, {required bool viewerIsOwner}) => ChildProfile(
        id: id,
        firstName: firstName,
        birthYear: birthYear,
        color: color,
        photoUrl: photoUrl,
        kind: kind,
        relation: relation,
        relationOf: relationOf,
        // Profiles from before the server kept it: the family's founder most likely added them.
        relationMine: relationOf != null ? relationOf == viewerId : viewerIsOwner,
        healthConsent: healthConsent,
        pausedAt: pausedAt,
        look: look,
        bornOn: bornOn,
      );

  final String id;
  final String firstName;
  final int? birthYear;
  final String color;

  /// The day a baby added with "Bebek doğdu" was born (local date); null for everyone else.
  final DateTime? bornOn;

  /// A baby in its first year (only known for babies added with "Bebek doğdu"): gets the "Bebeğin günü" card.
  bool isBaby(DateTime now) => bornOn != null && !isElder && now.difference(bornOn!).inDays < 365;

  /// "Profil görünümü": the drawn avatar ("drawing:background", see HallyLooks), or null for the initial.
  final String? look;

  /// "Child" or "Elder".
  final String kind;

  /// Elders: how they are related to the member who added them ("Mother", "Father", "MaternalGrandmother"…); null for
  /// children.
  final String? relation;

  /// Elders: the member [relation] is about.
  final String? relationOf;

  /// Whether [relation] is the signed-in person's own ("Annem"). Everyone else sees the first name.
  final bool relationMine;

  bool get isElder => kind == 'Elder';

  /// "Ara ver": kept with all its records but hidden everywhere except "Kime bakıyoruz?" until turned back on.
  final DateTime? pausedAt;

  bool get paused => pausedAt != null;

  /// Health consent: given, pending (a relative has not answered on their Kolay mod phone yet), declined or none.
  final String healthConsent;

  /// Relative API path of the profile photo; it changes whenever the photo does. Null shows the initial.
  final String? photoUrl;
}

class FamilyDetails {
  const FamilyDetails({
    required this.id,
    required this.name,
    required this.timeZoneId,
    required this.members,
    List<ChildProfile> children = const [],
    this.photoUrl,
    this.caresForChildren = true,
    this.caresForElders = false,
  }) : all = children;

  factory FamilyDetails.fromJson(Map<String, dynamic> json) => FamilyDetails(
        id: json['id'] as String,
        name: json['name'] as String,
        timeZoneId: json['timeZoneId'] as String,
        members: [
          for (final m in json['members'] as List) FamilyMember.fromJson(m as Map<String, dynamic>),
        ],
        children: [for (final c in json['children'] as List? ?? const []) ChildProfile.fromJson(c as Map<String, dynamic>)],
        photoUrl: json['photoUrl'] as String?,
        caresForChildren: json['caresForChildren'] as bool? ?? true,
        caresForElders: json['caresForElders'] as bool? ?? false,
      );

  final String id;
  final String name;
  final String timeZoneId;
  final List<FamilyMember> members;

  /// Everyone the family looks after, paused ones included ("Kime bakıyoruz?"), in the order they were added (the
  /// constructor's `children` argument, which matches the API's field name).
  final List<ChildProfile> all;

  /// Everyone the family looks after now: children and "Yakınım" profiles, without the paused ones.
  List<ChildProfile> get people => [for (final p in all) if (!p.paused) p];

  /// Profiles on a break ("Ara verilenler").
  List<ChildProfile> get paused => [for (final p in all) if (p.paused) p];

  /// Children only. Child-only features (school, screen time, cherries, child mode…) use this list, so an elderly
  /// relative never shows up there.
  List<ChildProfile> get children => [for (final p in people) if (!p.isElder) p];

  /// "Yakınım" profiles.
  List<ChildProfile> get elders => [for (final p in people) if (p.isElder) p];

  /// The family looks after an elderly relative only, no children ("Hally ile kime bakıyorsun?" = Yakınım, and no child
  /// added since). Then the adults are "Bakım veren", not "Ebeveyn", and the invite screen speaks about relatives.
  bool get caresOnlyForElders => !caresForChildren && children.isEmpty && (caresForElders || elders.isNotEmpty);

  /// The family as [viewerId] sees it (see [ChildProfile.relationMine]).
  FamilyDetails forViewer(String? viewerId) {
    final owner = members.any((m) => m.userId == viewerId && m.role == 'Owner');
    return FamilyDetails(
      id: id,
      name: name,
      timeZoneId: timeZoneId,
      members: members,
      children: [for (final p in all) p.forViewer(viewerId, viewerIsOwner: owner)],
      photoUrl: photoUrl,
      caresForChildren: caresForChildren,
      caresForElders: caresForElders,
    );
  }

  /// Setup wizard "Hally ile kime bakıyorsun?".
  final bool caresForChildren;
  final bool caresForElders;

  /// Relative API path of the family's profile photo (parents set it), or null.
  final String? photoUrl;

  /// The member's photo URL, or null when they have none.
  String? photoOf(String? userId) => members.where((m) => m.userId == userId).firstOrNull?.photoUrl;

  /// The member's "Profil görünümü" look, or null.
  String? lookOf(String? userId) => members.where((m) => m.userId == userId).firstOrNull?.look;
}

class Invitation {
  const Invitation({required this.url, required this.shareText, required this.whatsAppUrl});

  final String url;
  final String shareText;
  final String whatsAppUrl;
}

class InvitationPreview {
  const InvitationPreview({required this.familyName, required this.invitedBy, required this.status, this.role = 'parent', this.kinship, this.photoUrl});

  final String familyName;
  final String invitedBy;
  final String status;

  /// "parent" or "caregiver".
  final String role;

  /// Set when a relative is invited.
  final String? kinship;

  /// The family photo while the invitation is pending, or null.
  final String? photoUrl;

  bool get isPending => status == 'pending';
}

abstract interface class FamilyRepository {
  Future<FamilyDetails> create(String name, String timeZoneId);

  /// Fixes the family's name or time zone (never creates another family).
  Future<FamilyDetails> update(String familyId, {required String name, required String timeZoneId});
  Future<FamilyDetails> get(String familyId);
  /// Invites a parent, or a caregiver when [caregiver] is given (a relative when it has a kinship).
  Future<Invitation> invite(String familyId, {CaregiverAccess? caregiver});

  /// Changes a caregiver's end date, children and health permission. Parents only.
  Future<FamilyMember> setCaregiverAccess(String familyId, String userId, CaregiverAccess access);

  /// Removes a caregiver from the family right away. Parents only.
  Future<void> removeCaregiver(String familyId, String userId);
  Future<InvitationPreview> preview(String token);
  Future<String> accept(String token);
  Future<ChildProfile> addChild(String familyId, {required String firstName, int? birthYear, String? color});
  Future<ChildProfile> updateChild(String familyId, String childId, {required String firstName, int? birthYear, required String color});
  Future<void> deleteChild(String familyId, String childId);
  Future<ChildProfile> setChildPhoto(String familyId, String childId, Uint8List bytes);
  Future<ChildProfile> deleteChildPhoto(String familyId, String childId);

  /// Downloads a photo from [ChildProfile.photoUrl] (or any family, member or invitation photo URL).
  Future<Uint8List> childPhoto(String photoUrl);

  /// Sets the family photo (parents only) and returns its new URL.
  Future<String?> setFamilyPhoto(String familyId, Uint8List bytes);
  Future<void> deleteFamilyPhoto(String familyId);

  /// Sets the signed-in member's own photo in this family and returns its new URL.
  Future<String?> setMyPhoto(String familyId, Uint8List bytes);
  Future<void> deleteMyPhoto(String familyId);

  /// A parent sets or removes a caregiver's or family member's photo (from that person's page) and gets its new URL.
  Future<String?> setMemberPhoto(String familyId, String userId, Uint8List bytes);
  Future<void> deleteMemberPhoto(String familyId, String userId);

  /// "Profil görünümü": the signed-in member's drawn avatar, or null for the initial.
  Future<void> setMyLook(String familyId, String? look);

  /// "Profil görünümü" for a child or relative (parents only).
  Future<void> setChildLook(String familyId, String childId, String? look);
}

class ApiFamilyRepository implements FamilyRepository {
  ApiFamilyRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<FamilyDetails> create(String name, String timeZoneId) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/families', data: {'name': name, 'timeZoneId': timeZoneId});
        return FamilyDetails.fromJson(res.data!);
      });

  @override
  Future<FamilyDetails> update(String familyId, {required String name, required String timeZoneId}) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId', data: {'name': name, 'timeZoneId': timeZoneId});
        return FamilyDetails.fromJson(res.data!);
      });

  @override
  Future<FamilyDetails> get(String familyId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId');
        return FamilyDetails.fromJson(res.data!);
      });

  @override
  Future<Invitation> invite(String familyId, {CaregiverAccess? caregiver}) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/invitations',
            data: caregiver == null ? null : {'role': caregiver.kinship != null ? 'relative' : 'caregiver', ...caregiver.toJson()});
        final d = res.data!;
        return Invitation(url: d['url'] as String, shareText: d['shareText'] as String, whatsAppUrl: d['whatsAppUrl'] as String);
      });

  @override
  Future<InvitationPreview> preview(String token) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/invitations/$token');
        final d = res.data!;
        return InvitationPreview(
          familyName: d['familyName'] as String,
          invitedBy: d['invitedBy'] as String,
          status: d['status'] as String,
          role: d['role'] as String? ?? 'parent',
          kinship: d['kinship'] as String?,
          photoUrl: d['photoUrl'] as String?,
        );
      });

  @override
  Future<FamilyMember> setCaregiverAccess(String familyId, String userId, CaregiverAccess access) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/members/$userId/access', data: access.toJson());
        return FamilyMember.fromJson(res.data!);
      });

  @override
  Future<void> removeCaregiver(String familyId, String userId) =>
      _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/members/$userId'));

  @override
  Future<String> accept(String token) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/invitations/$token/accept');
        return res.data!['familyId'] as String;
      });

  @override
  Future<ChildProfile> addChild(String familyId, {required String firstName, int? birthYear, String? color}) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/children',
            data: {'firstName': firstName, 'birthYear': birthYear, 'color': color});
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<ChildProfile> updateChild(String familyId, String childId, {required String firstName, int? birthYear, required String color}) =>
      _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/children/$childId',
            data: {'firstName': firstName, 'birthYear': birthYear, 'color': color});
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<void> deleteChild(String familyId, String childId) =>
      _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/children/$childId'));

  @override
  Future<ChildProfile> setChildPhoto(String familyId, String childId, Uint8List bytes) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/children/$childId/photo',
            data: FormData.fromMap({'file': MultipartFile.fromBytes(bytes, filename: 'child.png', contentType: DioMediaType.parse('image/png'))}));
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<ChildProfile> deleteChildPhoto(String familyId, String childId) => _call(() async {
        final res = await _api.dio.delete<Map<String, dynamic>>('/api/v1/families/$familyId/children/$childId/photo');
        return ChildProfile.fromJson(res.data!);
      });

  @override
  Future<Uint8List> childPhoto(String photoUrl) => _call(() async {
        final res = await _api.dio.get<List<int>>(photoUrl, options: Options(responseType: ResponseType.bytes));
        return Uint8List.fromList(res.data!);
      });

  Future<String?> _putPhoto(String path, Uint8List bytes) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>(path,
            data: FormData.fromMap({'file': MultipartFile.fromBytes(bytes, filename: 'photo.png', contentType: DioMediaType.parse('image/png'))}));
        return res.data!['photoUrl'] as String?;
      });

  @override
  Future<String?> setFamilyPhoto(String familyId, Uint8List bytes) => _putPhoto('/api/v1/families/$familyId/photo', bytes);

  @override
  Future<void> deleteFamilyPhoto(String familyId) => _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/photo'));

  @override
  Future<String?> setMyPhoto(String familyId, Uint8List bytes) => _putPhoto('/api/v1/families/$familyId/members/me/photo', bytes);

  @override
  Future<void> deleteMyPhoto(String familyId) => _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/members/me/photo'));

  @override
  Future<String?> setMemberPhoto(String familyId, String userId, Uint8List bytes) =>
      _putPhoto('/api/v1/families/$familyId/members/$userId/photo', bytes);

  @override
  Future<void> deleteMemberPhoto(String familyId, String userId) =>
      _call(() => _api.dio.delete<dynamic>('/api/v1/families/$familyId/members/$userId/photo'));

  @override
  Future<void> setMyLook(String familyId, String? look) =>
      _call(() => _api.dio.put<dynamic>('/api/v1/families/$familyId/members/me/look', data: {'look': look}));

  @override
  Future<void> setChildLook(String familyId, String childId, String? look) =>
      _call(() => _api.dio.put<dynamic>('/api/v1/families/$familyId/children/$childId/look', data: {'look': look}));
}

final familyRepositoryProvider = Provider<FamilyRepository>((ref) => ApiFamilyRepository(ref.watch(apiClientProvider)));

final familyProvider = FutureProvider.family<FamilyDetails, String>((ref, id) async {
  final family = (await ref.watch(familyRepositoryProvider).get(id)).forViewer(ref.read(meProvider).value?.id);
  // Places that only know a name (chats, calls, approvals…) draw the chosen look from here.
  HallyLooks.byName.value = {
    for (final m in family.members)
      if (m.look != null) m.displayName: m.look!,
    for (final c in family.all)
      if (c.look != null) c.firstName: c.look!,
  };
  return family;
});

/// True when the signed-in person is a caregiver in their family: parent-only actions are hidden then.
/// Parents (mother, father) have equal rights.
final isCaregiverProvider = Provider<bool>((ref) => ref.watch(meProvider).value?.primaryFamily?.isCaregiver ?? false);

/// True when the signed-in person is a relative (a caregiver with a kinship): only labels differ.
final isRelativeProvider = Provider<bool>((ref) => ref.watch(meProvider).value?.primaryFamily?.isRelative ?? false);

/// Whether the family has someone who hands the day over (a caregiver or a family member such as a grandmother).
/// Without one, "Devir teslim" is hidden. A caregiver themselves always has one: themselves.
final familyHasCaregiverProvider = Provider<bool>((ref) {
  final family = ref.watch(meProvider).value?.primaryFamily;
  if (family == null) return false;
  if (family.isCaregiver) return true;
  return ref.watch(familyProvider(family.id)).value?.members.any((m) => m.isCaregiver) ?? false;
});

/// Whether the signed-in person may read the health card: parents always, caregivers when a parent allowed it.
final canSeeHealthProvider = Provider<bool>((ref) {
  final me = ref.watch(meProvider).value;
  final family = me?.primaryFamily;
  if (family == null || !family.isCaregiver) return true;
  final details = ref.watch(familyProvider(family.id)).value;
  return details?.members.where((m) => m.userId == me!.id).firstOrNull?.canSeeHealth ?? false;
});

/// Whether the signed-in person gets the medicines from the server: a caregiver gives them, a relative ("Aile üyesi")
/// needs the health permission.
final canSeeMedicinesProvider = Provider<bool>((ref) => !ref.watch(isRelativeProvider) || ref.watch(canSeeHealthProvider));

/// The signed-in person's own member row in their family (null while loading).
final myMemberProvider = Provider<FamilyMember?>((ref) {
  final me = ref.watch(meProvider).value;
  final family = me?.primaryFamily;
  if (family == null) return null;
  return ref.watch(familyProvider(family.id)).value?.members.where((m) => m.userId == me!.id).firstOrNull;
});

/// How the signed-in person changes timetable, exam, habit, task and chore records: parents directly; a caregiver by
/// suggesting (each waits for a parent, "Onay bekliyor") when a parent allowed it.
enum EditMode { direct, suggest, none }

final editModeProvider = Provider<EditMode>((ref) {
  if (!ref.watch(isCaregiverProvider)) return EditMode.direct;
  return ref.watch(myMemberProvider)?.canPropose == true ? EditMode.suggest : EditMode.none;
});

/// Whether the signed-in person may delete such records: parents directly, a caregiver by suggesting when allowed.
final canDeleteRecordsProvider = Provider<bool>((ref) {
  if (!ref.watch(isCaregiverProvider)) return true;
  final m = ref.watch(myMemberProvider);
  return m != null && m.canPropose && m.canProposeDelete;
});

/// "Ayşe ekledi": the name to show under a record a caregiver or relative added, or null (a parent added it, or unknown).
String? addedByCaregiver(FamilyDetails? family, String? userId) {
  if (family == null || userId == null) return null;
  final m = family.members.where((x) => x.userId == userId).firstOrNull;
  return m != null && m.isCaregiver ? m.displayName : null;
}

/// A child's (or family's, or member's) photo by its URL. Kept for the session: the URL changes when the photo does, so it never goes stale.
final childPhotoProvider = FutureProvider.family<Uint8List, String>((ref, url) => ref.watch(familyRepositoryProvider).childPhoto(url));

/// Extracts the token from a pasted invite link (https://…/i/{token}) or a bare token.
String parseInviteToken(String input) {
  final trimmed = input.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.pathSegments.length >= 2 && uri.pathSegments[uri.pathSegments.length - 2] == 'i') {
    return uri.pathSegments.last;
  }
  return trimmed;
}
