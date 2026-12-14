import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/design/brand.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import 'package:hally/core/design/icons.dart';

/// A shortcut on Today ("Senin kısayolların"): an existing screen, opened with push.
class FocusShortcut {
  const FocusShortcut(this.key, this.icon, this.route);

  final String key;
  final IconData icon;

  /// `{familyId}` is filled in by [routeFor].
  final String route;

  String routeFor(String familyId) => route.replaceAll('{familyId}', familyId);
}

/// The setup wizard's areas ("Hally en çok neyde yardım etsin?"). Each groups existing features, so choosing one
/// only changes what Today puts first; nothing is turned off. Ids match the server's FocusArea constants.
enum FocusArea {
  school('school', HallyIcons.graduationCap, HallyModule.study, [
    FocusShortcut('study', HallyIcons.bookOpen, '/study'),
    FocusShortcut('exams', HallyIcons.notePencil, '/exams'),
    FocusShortcut('timetable', HallyIcons.backpack, '/timetable'),
    FocusShortcut('schoolRun', HallyIcons.car, '/school-run'),
  ]),
  tasks('tasks', HallyIcons.checkCircle, HallyModule.tasks, [
    FocusShortcut('tasks', HallyIcons.listChecks, '/tasks'),
  ]),
  screen('screen', HallyIcons.deviceMobile, HallyModule.screenTime, [
    FocusShortcut('screenTime', HallyIcons.deviceMobile, '/screen-time'),
  ]),
  baby('baby', HallyIcons.babyCarriage, HallyModule.feeding, [
    FocusShortcut('sleep', HallyIcons.moon, '/sleep'),
    FocusShortcut('feeding', HallyIcons.baby, '/feeding'),
  ]),
  health('health', HallyIcons.pill, HallyModule.health, [
    FocusShortcut('medications', HallyIcons.pill, '/medications'),
    FocusShortcut('healthCard', HallyIcons.firstAidKit, '/health'),
  ]),
  cherries('cherries', HallyIcons.sparkle, HallyModule.rewards, [
    FocusShortcut('cherries', HallyIcons.sparkle, '/stars'),
    FocusShortcut('familyGoal', HallyIcons.flag, '/family-goal?familyId={familyId}'),
  ]),
  routines('routines', HallyIcons.moon, HallyModule.habits, [
    FocusShortcut('habits', HallyIcons.repeat, '/habits'),
    FocusShortcut('activities', HallyIcons.puzzlePiece, '/activities?familyId={familyId}'),
  ]),
  shopping('shopping', HallyIcons.shoppingCart, HallyModule.shopping, [
    FocusShortcut('shopping', HallyIcons.basket, '/shopping'),
    FocusShortcut('expenses', HallyIcons.wallet, '/expenses'),
  ]),
  teamwork('teamwork', HallyIcons.handshake, HallyModule.duties, [
    FocusShortcut('balance', HallyIcons.scales, '/balance'),
    FocusShortcut('handoffs', HallyIcons.clipboardText, '/handoffs'),
    FocusShortcut('specialDays', HallyIcons.cake, '/special-days'),
    FocusShortcut('prep', HallyIcons.backpack, '/prep'),
  ]),

  /// Yakınım: daily "İyiyim" check-in and the Help call.
  elderDaily('elderDaily', HallyIcons.handWaving, HallyModule.messages, [
    FocusShortcut('elderProfile', HallyIcons.heart, '/elder'),
    FocusShortcut('shopping', HallyIcons.basket, '/shopping'),
    FocusShortcut('expenses', HallyIcons.wallet, '/expenses'),
    FocusShortcut('map', HallyIcons.mapPin, '/map'),
  ]),

  /// Yakınım: medicines and measurements.
  elderHealth('elderHealth', HallyIcons.heartbeat, HallyModule.health, [
    FocusShortcut('medications', HallyIcons.pill, '/medications'),
    FocusShortcut('measurements', HallyIcons.heartbeat, '/measurements'),
    FocusShortcut('healthCard', HallyIcons.firstAidKit, '/health'),
  ]),

  /// Yakınım: who calls and visits when.
  elderVisits('elderVisits', HallyIcons.phoneCall, HallyModule.calendar, [
    FocusShortcut('elderProfile', HallyIcons.heart, '/elder'),
  ]);

  /// Areas about an elderly relative ("Yakınım").
  static const elderAreas = [elderDaily, elderHealth, elderVisits];

  /// Areas that only make sense for children.
  static const childAreas = [school, screen, baby, health, cherries, routines];

  /// Areas for the whole family.
  static const sharedAreas = [tasks, shopping, teamwork];

  bool get isElder => elderAreas.contains(this);

  const FocusArea(this.id, this.icon, this.color, this.shortcuts);

  final String id;
  final IconData icon;
  final Color color;
  final List<FocusShortcut> shortcuts;

  static FocusArea? byId(String id) => values.where((a) => a.id == id).firstOrNull;

  /// The shortcuts that make sense for this family: "Devir teslim" only when someone hands the day over.
  List<FocusShortcut> shortcutsFor({required bool hasCaregiver}) => hasCaregiver ? shortcuts : shortcuts.where((s) => s.key != 'handoffs').toList();

  String label(AppLocalizations l10n) => switch (this) {
        school => l10n.focusSchool,
        tasks => l10n.focusTasks,
        screen => l10n.focusScreen,
        baby => l10n.focusBaby,
        health => l10n.focusHealth,
        cherries => l10n.focusCherries,
        routines => l10n.focusRoutines,
        shopping => l10n.focusShopping,
        teamwork => l10n.focusTeamwork,
        elderDaily => l10n.focusElderDaily,
        elderHealth => l10n.focusElderHealth,
        elderVisits => l10n.focusElderVisits,
      };
}

/// The areas that fit this family: child areas only when it looks after children, relative areas only when it looks
/// after a relative. [elderProfile] true ("Annem" chosen on Today) leaves the child areas out.
List<FocusArea> areasForFamily(FamilyDetails? f, {bool elderProfile = false}) {
  if (f == null) return FocusArea.values;
  final kids = !elderProfile && (f.caresForChildren || f.children.isNotEmpty);
  final elders = f.caresForElders || f.elders.isNotEmpty;
  return [
    for (final a in FocusArea.values)
      if (FocusArea.sharedAreas.contains(a) || (a.isElder ? elders : kids)) a,
  ];
}

String shortcutLabel(AppLocalizations l10n, String key) => switch (key) {
      'study' => l10n.shortcutStudy,
      'exams' => l10n.shortcutExams,
      'timetable' => l10n.shortcutTimetable,
      'schoolRun' => l10n.shortcutSchoolRun,
      'tasks' => l10n.shortcutTasks,
      'screenTime' => l10n.shortcutScreenTime,
      'sleep' => l10n.shortcutSleep,
      'feeding' => l10n.shortcutFeeding,
      'medications' => l10n.shortcutMedications,
      'healthCard' => l10n.shortcutHealthCard,
      'cherries' => l10n.shortcutCherries,
      'familyGoal' => l10n.shortcutFamilyGoal,
      'habits' => l10n.shortcutHabits,
      'activities' => l10n.shortcutActivities,
      'shopping' => l10n.shortcutShopping,
      'expenses' => l10n.shortcutExpenses,
      'balance' => l10n.shortcutBalance,
      'handoffs' => l10n.shortcutHandoffs,
      'specialDays' => l10n.shortcutSpecialDays,
      'prep' => l10n.shortcutPrep,
      'elderProfile' => l10n.shortcutElderProfile,
      'map' => l10n.shortcutMap,
      'measurements' => l10n.shortcutMeasurements,
      _ => key,
    };

/// A first guess from the children's ages; the parent changes it. Babies → sleep and feeding, school age → school,
/// 9+ → screen time, preschoolers → routines. Tasks always fit. The parent can pick as many as they like. A family that
/// looks after a relative ([elders]) gets the daily check-in and medicines first; [kids] false leaves child areas out.
List<FocusArea> suggestFocus(List<int> ages, {bool elders = false, bool kids = true}) {
  final out = <FocusArea>[if (elders) ...[FocusArea.elderDaily, FocusArea.elderHealth]];
  if (!kids) return [...out, FocusArea.tasks];
  if (ages.any((a) => a >= 6)) out.add(FocusArea.school);
  out.add(FocusArea.tasks);
  if (ages.any((a) => a <= 3)) out.add(FocusArea.baby);
  if (ages.any((a) => a >= 9)) out.add(FocusArea.screen);
  if (ages.any((a) => a >= 3 && a <= 5)) out.add(FocusArea.routines);
  if (ages.isEmpty) out.addAll([FocusArea.shopping, FocusArea.teamwork]);
  return out;
}

/// This parent's choice. [areas] empty = Today shows everything (skipped, or chose nothing).
class FocusSettings {
  const FocusSettings({required this.areas, required this.setupDone});

  factory FocusSettings.fromJson(Map<String, dynamic> j) => FocusSettings(
        areas: [for (final id in (j['areas'] as List? ?? const [])) FocusArea.byId(id as String)].whereType<FocusArea>().toList(),
        setupDone: j['setupDone'] as bool? ?? false,
      );

  final List<FocusArea> areas;
  final bool setupDone;

  /// Whether Today shows [area]'s own cards: always when nothing was chosen.
  bool shows(FocusArea area) => areas.isEmpty || areas.contains(area);
}

abstract interface class FocusRepository {
  Future<FocusSettings> get(String familyId);
  Future<FocusSettings> set(String familyId, List<FocusArea> areas);
}

class ApiFocusRepository implements FocusRepository {
  ApiFocusRepository(this._api);

  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<FocusSettings> get(String familyId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/focus');
        return FocusSettings.fromJson(res.data!);
      });

  @override
  Future<FocusSettings> set(String familyId, List<FocusArea> areas) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/api/v1/families/$familyId/focus', data: {
          'areas': [for (final a in areas) a.id],
        });
        return FocusSettings.fromJson(res.data!);
      });
}

final focusRepositoryProvider = Provider<FocusRepository>((ref) => ApiFocusRepository(ref.watch(apiClientProvider)));

final focusProvider = FutureProvider.family<FocusSettings, String>((ref, familyId) => ref.watch(focusRepositoryProvider).get(familyId));

/// An area's mark: the cherry for cherries, else its icon in the area's colour.
class FocusAreaIcon extends StatelessWidget {
  const FocusAreaIcon({super.key, required this.area, this.size = 24});

  final FocusArea area;
  final double size;

  @override
  Widget build(BuildContext context) => area == FocusArea.cherries
      ? CherryIcon(size: size + 2)
      : Icon(area.icon, size: size, color: HallyColors.readableOn(area.color, Theme.of(context).brightness));
}
