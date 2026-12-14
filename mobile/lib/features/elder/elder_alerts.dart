import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calls/call_screen.dart' show startCall;
import '../easy_mode/easy_mood.dart' show easyMoodEmoji, easyMoodLabel, easyReasonLabel;
import '../family/family_repository.dart';
import '../location/location_screens.dart' show directionsLauncherProvider;
import 'elder.dart';
import 'elder_care_repository.dart';
import 'package:hally/core/design/icons.dart';
import '../notifications/notification_routes.dart' show recordErrorState;

const _callPrefix = 'child:';

/// The family's side of Kolay mod on Today: an open help call (cherry, on top), a missed daily "İyiyim" (orange),
/// "iyi hissetmiyor" (orange) and, quietly, today's other answers to "Bugün nasılsın?". [personId] limits it to one relative (their own Today page).
class ElderAlertsCard extends ConsumerStatefulWidget {
  const ElderAlertsCard({super.key, required this.familyId, this.personId});

  final String familyId;
  final String? personId;

  @override
  ConsumerState<ElderAlertsCard> createState() => _ElderAlertsCardState();
}

class _ElderAlertsCardState extends ConsumerState<ElderAlertsCard> {
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    // A help call can come in while Today is open; the push also refreshes, this is the fallback.
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) => ref.invalidate(elderStatusProvider(widget.familyId)));
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final family = ref.watch(familyProvider(widget.familyId)).value;
    if (family == null || family.elders.isEmpty) return const SizedBox.shrink();
    final all = ref.watch(elderStatusProvider(widget.familyId)).value ?? const <ElderStatus>[];
    final list = [
      for (final s in all)
        if (widget.personId == null || s.personId == widget.personId) s,
    ];
    final l10n = AppLocalizations.of(context);
    String name(ElderStatus s) {
      final p = family.elders.where((e) => e.id == s.personId).firstOrNull;
      return p == null ? s.firstName : elderName(l10n, p);
    }

    final talked = ref.watch(elderMoodTalkedProvider);
    bool unwell(ElderStatus s) => s.mood == 'Unwell' && !talked.contains(elderMoodTalkedKey(s));
    return Column(children: [
      for (final s in list)
        if (s.activeHelp != null) Padding(padding: const EdgeInsets.only(top: HallySpace.sm), child: HelpCallCard(familyId: widget.familyId, help: s.activeHelp!, name: name(s), canCall: s.hasEasyPhone)),
      for (final s in list)
        if (s.late) Padding(padding: const EdgeInsets.only(top: HallySpace.sm), child: CheckInLateCard(familyId: widget.familyId, status: s, name: name(s))),
      for (final s in list)
        if (unwell(s)) Padding(padding: const EdgeInsets.only(top: HallySpace.sm), child: ElderUnwellCard(status: s, name: name(s))),
      // On Today the relative's strip shows the calm answers; their own page shows them here.
      for (final s in list)
        if (widget.personId != null && s.mood != null && !unwell(s)) Padding(padding: const EdgeInsets.only(top: HallySpace.sm), child: ElderMoodRow(status: s, name: name(s))),
    ]);
  }
}

/// "Konuştum" on an "iyi hissetmiyor" card, for today, on this phone.
final elderMoodTalkedProvider = StateProvider<Set<String>>((ref) => const {});

String elderMoodTalkedKey(ElderStatus s) => '${s.personId}:${s.moodAt?.toIso8601String()}';

/// "Babam bugün iyi hissetmiyor": orange, never red (red is Yardım). Call, video call, or "Konuştum" to fold it.
class ElderUnwellCard extends ConsumerWidget {
  const ElderUnwellCard({super.key, required this.status, required this.name});

  final ElderStatus status;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final orange = HallyColors.accent(HallyColors.peach, b);
    final ink = HallyColors.readableOn(HallyColors.peach, b);
    final time = status.moodAt == null ? '' : TimeOfDay.fromDateTime(status.moodAt!).format(context);
    final body = [l10n.elderUnwellBody(time), for (final r in status.moodReasons) easyReasonLabel(l10n, r)].join(' · ');
    final call = '$_callPrefix${status.personId}';
    return Container(
      key: Key('elderUnwell.${status.personId}'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyColors.peach, b),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        border: Border.all(color: orange.withValues(alpha: 0.5), width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('😟', style: TextStyle(fontSize: 26)),
          const SizedBox(width: HallySpace.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.elderUnwellTitle(name), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: ink)),
              Text(body, style: theme.textTheme.bodySmall),
            ]),
          ),
        ]),
        const SizedBox(height: HallySpace.sm + 2),
        Row(children: [
          if (status.hasEasyPhone) ...[
            Expanded(
              child: FilledButton.icon(
                key: const Key('elderUnwell.call'),
                style: FilledButton.styleFrom(backgroundColor: orange, foregroundColor: b == Brightness.dark ? HallyColors.canvasDark : Colors.white, minimumSize: const Size(0, 44)),
                onPressed: () => startCall(context, ref, call, video: false),
                icon: const Icon(HallyIcons.phone, size: 18),
                label: Text(l10n.checkInCall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('elderUnwell.video'),
                style: OutlinedButton.styleFrom(foregroundColor: ink, minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 8)),
                onPressed: () => startCall(context, ref, call, video: true),
                icon: const Icon(HallyIcons.videoCamera, size: 18),
                label: Text(l10n.elderUnwellVideo, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ]),
        Align(
          alignment: Alignment.center,
          child: TextButton(
            key: const Key('elderUnwell.talked'),
            style: TextButton.styleFrom(foregroundColor: ink, textStyle: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            onPressed: () => ref.read(elderMoodTalkedProvider.notifier).update((s) => {...s, elderMoodTalkedKey(status)}),
            child: Text(l10n.elderUnwellTalked),
          ),
        ),
      ]),
    );
  }
}

/// "Annem · Eh işte · 10:02": quiet, no notification; opens the person's mood page.
class ElderMoodRow extends StatelessWidget {
  const ElderMoodRow({super.key, required this.status, required this.name});

  final ElderStatus status;
  final String name;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final mood = status.mood!;
    final time = status.moodAt == null ? null : TimeOfDay.fromDateTime(status.moodAt!).format(context);
    return Material(
      color: theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(HallyRadius.lg),
      child: InkWell(
        key: Key('elderMood.${status.personId}'),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: () => context.push('/child/${status.personId}/moods'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
          child: Row(children: [
            Text(easyMoodEmoji(mood), style: const TextStyle(fontSize: 28)),
            const SizedBox(width: HallySpace.sm + 2),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l10n.elderMoodRow(name, mood == 'Unwell' ? l10n.moodUnwell : easyMoodLabel(l10n, mood)),
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                if (time != null) Text(time, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
            const Icon(HallyIcons.caretRight, size: 18),
          ]),
        ),
      ),
    );
  }
}

/// "Annem yardım istiyor": where, the battery, call them, 112, and "Ben ilgileniyorum".
class HelpCallCard extends ConsumerStatefulWidget {
  const HelpCallCard({super.key, required this.familyId, required this.help, required this.name, required this.canCall});

  final String familyId;
  final HelpCall help;
  final String name;
  final bool canCall;

  @override
  ConsumerState<HelpCallCard> createState() => _HelpCallCardState();
}

class _HelpCallCardState extends ConsumerState<HelpCallCard> {
  bool _busy = false;

  Future<void> _take() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(elderCareRepositoryProvider).handleHelp(widget.familyId, widget.help.id);
      ref.invalidate(elderStatusProvider(widget.familyId));
      ref.invalidate(helpCallProvider((widget.familyId, widget.help.id)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final h = widget.help;
    final me = ref.watch(meProvider).value?.id;
    final bg = dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong;
    final fg = dark ? HallyColors.canvasDark : Colors.white;
    final time = TimeOfDay.fromDateTime(h.createdAt).format(context);
    final minutes = DateTime.now().difference(h.createdAt).inMinutes;
    final details = [
      if (h.hasLocation) l10n.helpLocationAgo(minutes < 1 ? 1 : minutes) else l10n.helpNoLocation,
      if (h.battery != null) l10n.helpBattery(h.battery!),
    ].join(' · ');
    final takenBy = h.handled ? (h.handledByUserId == me ? l10n.helpTakenByMe : l10n.helpTakenBy(h.handledByName ?? '')) : null;
    final light = OutlinedButton.styleFrom(
      foregroundColor: fg,
      side: BorderSide(color: fg.withValues(alpha: 0.6)),
      minimumSize: const Size(0, 48),
    );
    return Container(
      key: Key('help.${h.id}'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l10n.helpNow(time), style: theme.textTheme.labelMedium?.copyWith(color: fg.withValues(alpha: 0.85), fontWeight: FontWeight.w700, letterSpacing: 0.6)),
        const SizedBox(height: 2),
        Text(l10n.helpTitle(widget.name), style: theme.textTheme.headlineSmall?.copyWith(color: fg, fontWeight: FontWeight.w700)),
        Text(details, style: theme.textTheme.bodyMedium?.copyWith(color: fg.withValues(alpha: 0.9))),
        const SizedBox(height: HallySpace.md),
        if (h.hasLocation)
          Padding(
            padding: const EdgeInsets.only(bottom: HallySpace.sm),
            child: FilledButton.icon(
              key: const Key('help.map'),
              style: FilledButton.styleFrom(backgroundColor: fg, foregroundColor: bg, minimumSize: const Size.fromHeight(48)),
              onPressed: () => ref.read(directionsLauncherProvider)(h.latitude!, h.longitude!),
              icon: const Icon(HallyIcons.mapPin),
              label: Text(l10n.helpOpenMap),
            ),
          ),
        Row(children: [
          if (widget.canCall) ...[
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('help.call'),
                style: light,
                onPressed: () => startCall(context, ref, '$_callPrefix${h.personId}', video: false),
                icon: const Icon(HallyIcons.phone, size: 18),
                label: Text(l10n.checkInCall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: HallySpace.sm),
          ],
          Expanded(
            child: OutlinedButton(
              key: const Key('help.112'),
              style: light,
              onPressed: () => launchUrl(Uri.parse('tel:112')),
              child: Text(l10n.helpCall112),
            ),
          ),
        ]),
        const SizedBox(height: HallySpace.sm),
        if (takenBy != null)
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(HallyIcons.checkCircle, color: fg, size: 20),
            const SizedBox(width: HallySpace.xs + 2),
            Flexible(child: Text(takenBy, key: const Key('help.takenBy'), style: theme.textTheme.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w700))),
          ])
        else
          TextButton(
            key: const Key('help.take'),
            style: TextButton.styleFrom(foregroundColor: fg, textStyle: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            onPressed: _busy ? null : _take,
            child: Text('${l10n.helpTake} ›'),
          ),
      ]),
    );
  }
}

/// "Annem bugün İyiyim demedi": call them, or "Konuştum, iyi" when someone already talked to them.
class CheckInLateCard extends ConsumerWidget {
  const CheckInLateCard({super.key, required this.familyId, required this.status, required this.name});

  final String familyId;
  final ElderStatus status;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final orange = HallyColors.accent(HallyColors.peach, b);
    return Container(
      key: Key('checkInLate.${status.personId}'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        border: Border.all(color: orange, width: 2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(HallyIcons.alarm, color: orange),
          const SizedBox(width: HallySpace.sm),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.checkInLateTitle(name), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (status.checkInBy != null) Text(l10n.checkInLateBody(status.checkInBy!), style: theme.textTheme.bodySmall),
            ]),
          ),
        ]),
        const SizedBox(height: HallySpace.sm + 2),
        Row(children: [
          if (status.hasEasyPhone) ...[
            Expanded(
              child: FilledButton.icon(
                key: const Key('checkIn.call'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => startCall(context, ref, '$_callPrefix${status.personId}', video: false),
                icon: const Icon(HallyIcons.phone, size: 18),
                label: Text(l10n.checkInCall),
              ),
            ),
            const SizedBox(width: HallySpace.sm),
          ],
          Expanded(
            child: OutlinedButton(
              key: const Key('checkIn.talked'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  await ref.read(elderCareRepositoryProvider).checkIn(familyId, status.personId);
                  ref.invalidate(elderStatusProvider(familyId));
                } catch (e) {
                  messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
                }
              },
              child: Text(l10n.checkInTalked),
            ),
          ),
        ]),
      ]),
    );
  }
}

/// `/help?id=` from the ringing notification.
class HelpCallScreen extends ConsumerWidget {
  const HelpCallScreen({super.key, required this.helpId});

  final String helpId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final help = ref.watch(helpCallProvider((familyId, helpId)));
    final family = ref.watch(familyProvider(familyId)).value;
    final status = ref.watch(elderStatusProvider(familyId)).value ?? const <ElderStatus>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.helpScreenTitle)),
      body: help.when(
        loading: () => const HallyLoading(),
        error: (e, __) => recordErrorState(context, e, () => ref.invalidate(helpCallProvider((familyId, helpId)))),
        data: (h) {
          final person = family?.elders.where((e) => e.id == h.personId).firstOrNull;
          final name = person == null ? h.personName : elderName(l10n, person);
          final phone = status.where((s) => s.personId == h.personId).firstOrNull?.hasEasyPhone ?? false;
          return ListView(padding: const EdgeInsets.all(HallySpace.md), children: [
            HelpCallCard(familyId: familyId, help: h, name: name, canCall: phone),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.helpNote, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: HallySpace.md),
            TextButton(onPressed: () => context.go('/today'), child: Text(l10n.helpToToday)),
          ]);
        },
      ),
    );
  }
}

/// On a relative's page: the daily check-in time and their Kolay mod phone.
class EasyModeSettingsCard extends ConsumerWidget {
  const EasyModeSettingsCard({super.key, required this.familyId, required this.personId, required this.caregiver});

  final String familyId;
  final String personId;
  final bool caregiver;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = (ref.watch(elderStatusProvider(familyId)).value ?? const <ElderStatus>[]).where((s) => s.personId == personId).firstOrNull;
    final time = status?.checkInBy;
    return Card(
      child: Column(children: [
        ListTile(
          key: const Key('elder.checkInTime'),
          leading: const Icon(HallyIcons.smiley),
          title: Text(l10n.checkInTimeTitle),
          subtitle: Text(time == null ? l10n.checkInTimeOffBody : l10n.checkInTimeOnBody(time)),
          trailing: Text(time ?? l10n.checkInTimeOff, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
          onTap: caregiver ? null : () => _pick(context, ref, time),
        ),
        if (!caregiver)
          ListTile(
            key: const Key('elder.easyPhone'),
            leading: const Icon(HallyIcons.deviceMobile),
            title: Text(l10n.easyPhoneTile),
            subtitle: Text(status?.hasEasyPhone ?? false ? l10n.easyPhoneTileOn : l10n.easyPhoneTileOff),
            trailing: const Icon(HallyIcons.caretRight),
            onTap: () async {
              await context.push('/family/$familyId/child/$personId/phone');
              ref.invalidate(elderStatusProvider(familyId));
            },
          ),
        if (status != null && status.checkedInAt != null)
          ListTile(
            dense: true,
            leading: const Icon(HallyIcons.checkCircle, color: HallyColors.sage),
            title: Text(status.checkedInByName == null
                ? l10n.checkInDoneSelf(TimeOfDay.fromDateTime(status.checkedInAt!).format(context))
                : l10n.checkInDoneBy(status.checkedInByName!, TimeOfDay.fromDateTime(status.checkedInAt!).format(context))),
          ),
      ]),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref, String? current) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final parts = (current ?? '10:00').split(':');
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l10n.checkInTimeTitle, style: Theme.of(sheet).textTheme.titleLarge),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.checkInTimeExplain),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('checkInTime.pick'),
              onPressed: () async {
                final t = await showHallyTimePicker(context: sheet, initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])));
                if (t != null && sheet.mounted) {
                  Navigator.pop(sheet, '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                }
              },
              child: Text(l10n.checkInTimePick),
            ),
            if (current != null)
              TextButton(key: const Key('checkInTime.off'), onPressed: () => Navigator.pop(sheet, ''), child: Text(l10n.checkInTimeTurnOff)),
          ]),
        ),
      ),
    );
    if (choice == null) return;
    try {
      await ref.read(elderCareRepositoryProvider).setCheckInTime(familyId, personId, choice.isEmpty ? null : choice);
      ref.invalidate(elderStatusProvider(familyId));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }
}
