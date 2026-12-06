import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import 'rides.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// "🚗 Güler · 🏠 ?" under a child's event; tapping opens [showRidesSheet]. Nothing when the event needs no rides.
class EventRideRow extends ConsumerWidget {
  const EventRideRow({super.key, required this.familyId, required this.eventId, required this.day});

  final String familyId;
  final String eventId;
  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slots = ref.watch(ridesProvider(ridesKey(familyId, day))).valueOrNull ?? const <RideSlot>[];
    final slot = slots.where((s) => s.eventId == eventId).firstOrNull;
    if (slot == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        key: Key('rides.$eventId'),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
        onTap: () => showRidesSheet(context, familyId: familyId, slot: slot),
        child: Wrap(spacing: 6, runSpacing: 4, children: [
          _LegChip(leg: RideLeg.dropOff, holder: slot.dropOff),
          _LegChip(leg: RideLeg.pickUp, holder: slot.pickUp),
        ]),
      ),
    );
  }
}

class _LegChip extends StatelessWidget {
  const _LegChip({required this.leg, required this.holder});

  final RideLeg leg;
  final RideHolder? holder;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final emoji = leg == RideLeg.dropOff ? '🚗' : '🏠';
    // Open legs are orange (attention), never red.
    return HallyPill(
      label: '$emoji ${holder?.name ?? l10n.ridesNobody}',
      color: holder == null ? HallyColors.apricot : HallyColors.sage,
    );
  }
}

/// Götüren / getiren for one occurrence: "Ben alırım", give it to someone (parents), clear, or "Ulaşım gerekmiyor".
Future<void> showRidesSheet(BuildContext context, {required String familyId, required RideSlot slot}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _RidesSheet(familyId: familyId, slot: slot),
    );

class _RidesSheet extends ConsumerStatefulWidget {
  const _RidesSheet({required this.familyId, required this.slot});

  final String familyId;
  final RideSlot slot;

  @override
  ConsumerState<_RidesSheet> createState() => _RidesSheetState();
}

class _RidesSheetState extends ConsumerState<_RidesSheet> {
  late RideSlot _slot = widget.slot;
  bool _busy = false;

  Future<void> _run(Future<RideSlot?> Function(RidesRepository repo) fn, {bool close = false}) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final next = await fn(ref.read(ridesRepositoryProvider));
      ref.invalidate(ridesProvider(ridesKey(widget.familyId, _slot.day)));
      if (!mounted) return;
      if (close) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _busy = false;
        if (next != null) _slot = next;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  Future<void> _pick(RideLeg leg, List<FamilyMember> members, bool parent) async {
    final l10n = AppLocalizations.of(context);
    final current = _slot.holder(leg);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final m in members)
            ListTile(
              key: Key('rides.pick.${m.userId}'),
              leading: CircleAvatar(child: Text(m.displayName.isEmpty ? '?' : m.displayName.characters.first)),
              title: Text(m.displayName),
              subtitle: m.isCaregiver ? Text(l10n.roleCaregiver) : null,
              trailing: current?.userId == m.userId ? const Icon(HallyIcons.check) : null,
              onTap: () => Navigator.of(context).pop(m.userId),
            ),
          if (current != null)
            ListTile(
              key: const Key('rides.pick.clear'),
              leading: const Icon(HallyIcons.minusCircle),
              title: Text(l10n.ridesClear),
              onTap: () => Navigator.of(context).pop(''),
            ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice.isEmpty) {
      await _run((r) async {
        await r.clear(widget.familyId, _slot.eventId, _slot.day, leg);
        return (await r.list(widget.familyId, _slot.day)).where((s) => s.eventId == _slot.eventId).firstOrNull;
      });
    } else {
      await _run((r) => r.assign(widget.familyId, _slot.eventId, _slot.day, leg, userId: choice));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final me = ref.watch(meProvider).valueOrNull;
    final parent = !ref.watch(isCaregiverProvider);
    final members = ref.watch(familyProvider(widget.familyId)).valueOrNull?.members ?? const <FamilyMember>[];

    Widget leg(RideLeg leg) {
      final holder = _slot.holder(leg);
      final b = theme.brightness;
      final mine = holder != null && holder.userId == me?.id;
      return Container(
        key: Key('rides.leg.${leg.wire}'),
        margin: const EdgeInsets.only(bottom: HallySpace.sm),
        padding: const EdgeInsets.all(HallySpace.sm + 2),
        decoration: BoxDecoration(
          color: holder == null ? HallyColors.softOf(HallyColors.apricot, b) : HallyColors.softOf(HallyColors.sage, b),
          borderRadius: BorderRadius.circular(HallyRadius.md),
          border: Border.all(color: holder == null ? HallyColors.apricot.withValues(alpha: .5) : HallyColors.softOf(HallyColors.sage, b), width: 1.5),
        ),
        child: InkWell(
          onTap: _busy || !parent ? null : () => _pick(leg, members, parent),
          child: Row(children: [
            Text(leg == RideLeg.dropOff ? '🚗' : '🏠', style: const TextStyle(fontSize: 24)),
            const SizedBox(width: HallySpace.sm + 2),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(leg == RideLeg.dropOff ? l10n.ridesDropOff : l10n.ridesPickUp, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(holder?.name ?? l10n.ridesOpen, style: theme.textTheme.bodySmall),
              ]),
            ),
            if (holder == null)
              FilledButton(
                key: Key('rides.take.${leg.wire}'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: _busy ? null : () => _run((r) => r.assign(widget.familyId, _slot.eventId, _slot.day, leg)),
                child: Text(l10n.ridesTake),
              )
            else if (mine && !parent)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run((r) async {
                          await r.clear(widget.familyId, _slot.eventId, _slot.day, leg);
                          return (await r.list(widget.familyId, _slot.day)).where((s) => s.eventId == _slot.eventId).firstOrNull;
                        }),
                child: Text(l10n.ridesClear),
              ),
          ]),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.sm, HallySpace.lg, HallySpace.lg),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_slot.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(
          [DateFormat.MMMMEEEEd(locale).add_Hm().format(_slot.startsAt), if (_slot.location != null) _slot.location!].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: HallySpace.md),
        leg(RideLeg.dropOff),
        leg(RideLeg.pickUp),
        if (parent) ...[
          Text(l10n.ridesAssignHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: HallySpace.md),
          OutlinedButton(
            key: const Key('rides.off'),
            onPressed: _busy ? null : () => _run((r) async {
                  await r.setOff(widget.familyId, _slot.eventId, true);
                  return null;
                }, close: true),
            child: Text(l10n.ridesNotNeeded),
          ),
        ],
      ]),
    );
  }
}

/// On Today: "Yarın 1 etkinlikte götüren yok" with "Ben alırım", and "Yarın kim nerede?" (who drives where tomorrow).
class TomorrowRidesCard extends ConsumerWidget {
  const TomorrowRidesCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final tomorrow = DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1));
    final slots = ref.watch(ridesProvider(ridesKey(familyId, tomorrow))).valueOrNull ?? const <RideSlot>[];
    if (slots.isEmpty) return const SizedBox.shrink();
    final open = slots.where((s) => s.hasOpenLeg).toList();

    // Who drives where: one line per person, in time order.
    final byPerson = <String, List<String>>{};
    final names = <String, RideHolder>{};
    for (final s in slots) {
      final time = TimeOfDay.fromDateTime(s.startsAt).format(context);
      for (final leg in RideLeg.values) {
        final h = s.holder(leg);
        if (h == null) continue;
        names[h.userId] = h;
        final at = leg == RideLeg.pickUp && s.endsAt != null ? TimeOfDay.fromDateTime(s.endsAt!).format(context) : time;
        byPerson.putIfAbsent(h.userId, () => []).add('$at ${leg == RideLeg.dropOff ? l10n.ridesDropOffShort : l10n.ridesPickUpShort} · ${s.title}');
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (open.isNotEmpty)
          Container(
            key: const Key('today.ridesOpen'),
            padding: const EdgeInsets.all(HallySpace.md - 2),
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.apricot, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
            child: Row(children: [
              const Text('🚗', style: TextStyle(fontSize: 20)),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l10n.ridesOpenTomorrow(open.length),
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.readableOn(HallyColors.apricot, b))),
                  Text('${open.first.title} · ${TimeOfDay.fromDateTime(open.first.startsAt).format(context)}',
                      style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.readableOn(HallyColors.apricot, b))),
                ]),
              ),
              FilledButton.tonal(
                key: const Key('today.ridesOpen.open'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () => showRidesSheet(context, familyId: familyId, slot: open.first),
                child: Text(l10n.ridesTake),
              ),
            ]),
          ),
        if (byPerson.isNotEmpty) ...[
          HallySectionHeader(title: l10n.ridesTomorrowWho, color: HallyModule.duties),
          Card(
            key: const Key('today.ridesWho'),
            child: Column(children: [
              for (final (i, e) in byPerson.entries.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: HallySpace.md, endIndent: HallySpace.md),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: HallyColors.softOf(names[e.key]!.caregiver ? HallyColors.mist : HallyColors.powder, b),
                    child: Text(names[e.key]!.name.isEmpty ? '?' : names[e.key]!.name.characters.first),
                  ),
                  title: Text(names[e.key]!.name),
                  subtitle: Text(e.value.join('\n')),
                ),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}
