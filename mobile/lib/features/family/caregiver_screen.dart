import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design/brand.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../care/departure_screens.dart';
import 'family_photos.dart';
import 'family_repository.dart';
import 'invite_partner_screen.dart';
import 'kinship.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// A parent's view of one caregiver or relative ("Babaanne": no end date, kinship instead): what they can and can't do, their end date, children and health permission.
class CaregiverScreen extends ConsumerStatefulWidget {
  const CaregiverScreen({super.key, required this.familyId, required this.userId});

  final String familyId;
  final String userId;

  @override
  ConsumerState<CaregiverScreen> createState() => _CaregiverScreenState();
}

class _CaregiverScreenState extends ConsumerState<CaregiverScreen> {
  bool _busy = false;

  Future<void> _save(FamilyMember m,
      {DateTime? until, bool clearUntil = false, List<String>? childIds, bool? health, String? kinship, bool? propose, bool? proposeDelete}) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(familyRepositoryProvider).setCaregiverAccess(
            widget.familyId,
            m.userId,
            CaregiverAccess(
              until: clearUntil ? null : (until ?? m.accessUntil),
              childIds: childIds ?? m.childIds,
              canSeeHealth: health ?? m.canSeeHealth,
              kinship: kinship,
              canPropose: propose,
              canProposeDelete: proposeDelete,
            ),
          );
      ref.invalidate(familyProvider(widget.familyId));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.caregiverSaved)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _period(FamilyMember m, AccessPeriod p) async {
    final now = DateTime.now();
    switch (p) {
      case AccessPeriod.forever:
        await _save(m, clearUntil: true);
      case AccessPeriod.oneMonth:
        await _save(m, until: DateTime(now.year, now.month + 1, now.day, 23, 59));
      case AccessPeriod.threeMonths:
        await _save(m, until: DateTime(now.year, now.month + 3, now.day, 23, 59));
      case AccessPeriod.custom:
        final picked = await showDatePicker(
          context: context,
          initialDate: m.accessUntil ?? now.add(const Duration(days: 30)),
          firstDate: now.add(const Duration(days: 1)),
          lastDate: now.add(const Duration(days: 3 * 365)),
        );
        if (picked != null) await _save(m, until: DateTime(picked.year, picked.month, picked.day, 23, 59));
    }
  }

  Future<void> _remove(FamilyMember m) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.caregiverRemoveConfirm(m.displayName)),
        content: m.isRelative ? null : Text(l10n.departureChatWarning),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancel)),
          FilledButton(key: const Key('caregiver.remove.confirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.caregiverRemove)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(familyRepositoryProvider).removeCaregiver(widget.familyId, m.userId);
      ref.invalidate(familyProvider(widget.familyId));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m.isRelative ? l10n.relativeRemoved : l10n.caregiverRemoved)));
      context.pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final family = ref.watch(familyProvider(widget.familyId)).value;
    final m = family?.members.where((x) => x.userId == widget.userId).firstOrNull;
    if (family == null || m == null) return const Scaffold(body: HallyLoading());
    final locale = Localizations.localeOf(context).toLanguageTag();
    final period = m.accessUntil == null ? AccessPeriod.forever : AccessPeriod.custom;

    Widget list(String text, IconData icon, Color color) => Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm),
            child: Column(
              children: [
                for (final line in text.split('\n'))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [Icon(icon, size: 18, color: color), const SizedBox(width: HallySpace.sm), Expanded(child: Text(line))]),
                  ),
              ],
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(m.displayName),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HallySpace.md),
            child: HallyPill(label: memberRoleLabel(l10n, m, elderOnly: family.caresOnlyForElders), color: memberRoleColor(m)),
          ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
          children: [
            // Their photo: a parent can add one for a caregiver or family member who has not added their own.
            Padding(
              padding: const EdgeInsets.only(bottom: HallySpace.md),
              child: Row(
                children: [
                  if (ref.watch(isCaregiverProvider))
                    MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 72)
                  else
                    EditablePhoto(
                      key: const Key('caregiver.photo'),
                      size: 72,
                      label: l10n.memberPhotoChange,
                      onTap: () => changeMemberPhoto(context, ref, widget.familyId, m),
                      child: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 72),
                    ),
                  const SizedBox(width: HallySpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.displayName, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        if (!ref.watch(isCaregiverProvider))
                          Text(m.photoUrl == null ? l10n.memberPhotoAddHint : l10n.memberPhotoHint,
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (m.departing && m.lastDay != null) ...[
              DeparturePlannedCard(familyId: widget.familyId, member: m),
              const SizedBox(height: HallySpace.sm),
            ],
            if (m.isRelative) ...[
              // Kinships (Babaanne, dede…) name a tie to children: not asked in an elder-only family.
              if (!family.caresOnlyForElders) ...[
                HallySectionHeader(title: l10n.relativeKinshipTitle),
                KinshipChips(value: m.kinship, onChanged: (k) => _save(m, kinship: k)),
              ],
            ] else ...[
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(HallySpace.md),
                child: Text(
                  m.accessUntil == null ? l10n.caregiverDetailNoEnd : l10n.caregiverDetailEnds(formatShortDate(m.accessUntil!, locale)),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ),
            HallySectionHeader(title: l10n.caregiverEndTitle),
            AccessPeriodChips(period: period, customUntil: m.accessUntil, onChanged: (p) => _period(m, p), onPickDate: () => _period(m, AccessPeriod.custom)),
            ],
            if (family.people.isNotEmpty) ...[
              HallySectionHeader(
                  title: family.elders.isNotEmpty
                      ? (m.isRelative ? l10n.inviteRelativePeople : l10n.inviteCaregiverPeople)
                      : (m.isRelative ? l10n.inviteRelativeChildren : l10n.inviteCaregiverChildren)),
              Wrap(
                spacing: HallySpace.sm,
                runSpacing: HallySpace.sm,
                children: [
                  for (final c in family.people)
                    FilterChip(
                      key: Key('caregiver.child.${c.id}'),
                      label: Text(c.firstName),
                      selected: m.childIds.isEmpty || m.childIds.contains(c.id),
                      onSelected: (on) {
                        final ids = {...(m.childIds.isEmpty ? family.people.map((x) => x.id) : m.childIds)};
                        on ? ids.add(c.id) : ids.remove(c.id);
                        if (ids.isEmpty) return; // a caregiver looks after at least one child
                        _save(m, childIds: ids.length == family.people.length ? const [] : ids.toList());
                      },
                    ),
                ],
              ),
            ],
            HallySectionHeader(title: l10n.caregiverCanTitle),
            list(l10n.caregiverCanList, HallyIcons.check, HallyColors.readableOn(HallyColors.sage, theme.brightness)),
            HallySectionHeader(title: l10n.caregiverCannotTitle),
            list(l10n.caregiverCannotList, HallyIcons.x, theme.colorScheme.onSurfaceVariant),
            // "Kayıt izinleri": what they may suggest; every suggestion still waits for a parent.
            HallySectionHeader(title: l10n.caregiverRecordsTitle),
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: [
                SwitchListTile(
                  key: const Key('caregiver.propose'),
                  value: m.canPropose,
                  onChanged: (v) => _save(m, propose: v),
                  title: Text(l10n.caregiverProposeTitle),
                  subtitle: Text(l10n.caregiverProposeBody),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  key: const Key('caregiver.proposeDelete'),
                  value: m.canPropose && m.canProposeDelete,
                  onChanged: m.canPropose ? (v) => _save(m, proposeDelete: v) : null,
                  title: Text(l10n.caregiverProposeDeleteTitle),
                  subtitle: Text(l10n.caregiverProposeDeleteBody),
                ),
              ]),
            ),
            const SizedBox(height: HallySpace.sm),
            Container(
              padding: const EdgeInsets.all(HallySpace.sm + 4),
              decoration: BoxDecoration(
                color: HallyColors.softOf(HallyColors.apricot, theme.brightness),
                borderRadius: BorderRadius.circular(HallyRadius.md),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const CherryIcon(size: 18),
                const SizedBox(width: HallySpace.sm),
                Expanded(
                  child: Text(l10n.caregiverProposeInfo,
                      style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.readableOn(HallyColors.apricot, theme.brightness))),
                ),
              ]),
            ),
            const SizedBox(height: HallySpace.sm),
            SwitchListTile(
              key: const Key('caregiver.health'),
              contentPadding: EdgeInsets.zero,
              value: m.canSeeHealth,
              onChanged: (v) => _save(m, health: v),
              title: Text(l10n.caregiverHealthTitle),
              subtitle: Text(l10n.caregiverHealthBody),
            ),
            const SizedBox(height: HallySpace.md),
            if (m.isRelative)
              OutlinedButton.icon(
                key: const Key('caregiver.remove'),
                onPressed: () => _remove(m),
                icon: const Icon(HallyIcons.userMinus),
                label: Text(l10n.relativeRemove),
              )
            else ...[
              // A caregiver's departure is planned (last day, handover); "Hemen çıkar" stays for urgent cases.
              if (!m.departing)
                FilledButton.icon(
                  key: const Key('departure.plan'),
                  onPressed: () => showDepartureSheet(context, ref, familyId: widget.familyId, member: m),
                  icon: const Icon(HallyIcons.calendarCheck),
                  label: Text(l10n.departurePlan),
                ),
              TextButton(
                key: const Key('caregiver.remove'),
                onPressed: () => _remove(m),
                child: Text(l10n.departureNow),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
