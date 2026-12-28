import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/faces.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../kids/child_day_card.dart';
import '../elder/elder.dart' show careProfileProvider;
import '../kids/kids_screen.dart' show openChildPage;
import '../../l10n/gen/app_localizations.dart';
import '../care/departure_screens.dart';
import '../messages/messages_repository.dart';
import '../profile/profile_screen.dart';
import '../messages/chats_screen.dart';
import 'family_photos.dart';
import 'family_repository.dart';
import 'invite_partner_screen.dart';
import 'kinship.dart';
import 'package:hally/core/design/icons.dart';

class FamilyScreen extends ConsumerWidget {
  const FamilyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    // A caregiver's fourth tab is Messages: family settings, invites and money are for parents.
    if (ref.watch(isCaregiverProvider)) return const ChatsScreen();

    final family = ref.watch(familyProvider(familyId));
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.tabFamily),
        actions: const [ProfileButton(), SizedBox(width: HallySpace.sm)],
      ),
      body: family.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(familyProvider(familyId))),
        data: (f) {
          final unread = ref.watch(chatListProvider(f.id)).value?.totalUnread ?? 0;
          return RefreshIndicator(
            onRefresh: () => ref.refresh(familyProvider(familyId).future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
              children: [
                HallyEntrance(child: _FamilyHero(family: f)),
                const SizedBox(height: HallySpace.sm + 4),
                // The weekly card is the family's own moment, pinned right under the family card.
                HallyEntrance(index: 1, child: _WeeklyCardEntry(onTap: () => context.push('/weekly-report'))),
                if (!ref.watch(isCaregiverProvider)) ...[
                  const SizedBox(height: HallySpace.sm),
                  HallyListCard(children: [
                    HallyModuleRow(
                      key: const Key('family.carePeople'),
                      icon: HallyIcons.usersThree,
                      color: HallyModule.kids,
                      title: l10n.carePeopleTitle,
                      subtitle: l10n.carePeopleTileBody,
                      onTap: () => context.push('/care-people'),
                    ),
                  ]),
                ],
                if (f.children.isNotEmpty) ...[
                  HallySectionHeader(title: l10n.tabKids),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final c in f.children)
                            Padding(
                              padding: const EdgeInsets.only(right: HallySpace.sm),
                              child: ChildDayCard(
                                key: Key('family.child.${c.id}'),
                                familyId: f.id,
                                child: c,
                                width: f.children.length == 1 ? 220 : 150,
                                onTap: () => openChildPage(context, ref, c.id),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (f.members.length > 1) ...[
                  const SizedBox(height: HallySpace.md),
                  Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      key: const Key('family.chats'),
                      leading: const HallyIconBadge(icon: HallyIcons.chatsCircle, color: HallyModule.messages, size: 40),
                      title: Text(l10n.chatsTitle),
                      subtitle: Text(l10n.familyChatsBody),
                      trailing: Badge(
                        isLabelVisible: unread > 0,
                        label: Text('$unread'),
                        backgroundColor: HallyColors.accent(HallyColors.cherry, Theme.of(context).brightness),
                        child: const Icon(HallyIcons.caretRight),
                      ),
                      onTap: () async {
                        await context.push('/chats');
                        ref.invalidate(chatListProvider(f.id));
                      },
                    ),
                  ),
                ],
                HallySectionHeader(title: l10n.familyMembers, count: f.members.length),
                for (final (i, m) in f.members.indexed)
                  HallyEntrance(
                    index: i + 1,
                    child: Card(
                      child: InkWell(
                        key: Key('family.member.${m.userId}'),
                        borderRadius: BorderRadius.circular(HallyRadius.lg),
                        onTap: m.isCaregiver ? () => context.push('/family/${f.id}/caregiver/${m.userId}') : null,
                        child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md - 2, vertical: HallySpace.sm + 2),
                        child: Row(
                          children: [
                            MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 40),
                            const SizedBox(width: HallySpace.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(m.displayName, style: Theme.of(context).textTheme.titleMedium),
                                  if (m.isCaregiver)
                                    Text(_caregiverLine(context, m, f), style: Theme.of(context).textTheme.bodySmall),
                                ],
                              ),
                            ),
                            HallyPill(
                              label: memberRoleLabel(l10n, m, elderOnly: f.caresOnlyForElders),
                              color: memberRoleColor(m),
                            ),
                            if (m.isCaregiver) const Icon(HallyIcons.caretRight),
                          ],
                        ),
                      ),
                      ),
                    ),
                  ),
                FormerCaregiversSection(familyId: f.id),
                const SizedBox(height: HallySpace.sm),
                HallyPressable(
                  onTap: () => context.push('/family/${f.id}/invite'),
                  child: Container(
                    padding: const EdgeInsets.all(HallySpace.md),
                    decoration: BoxDecoration(
                      color: HallyColors.softOf(HallyColors.mint, Theme.of(context).brightness),
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                    ),
                    child: Row(
                      children: [
                        const HallyIconBadge(icon: HallyIcons.userPlus, color: HallyColors.mint, size: 42),
                        const SizedBox(width: HallySpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l10n.familyInviteMore, style: Theme.of(context).textTheme.titleMedium),
                              const SizedBox(height: 2),
                              Text(f.caresOnlyForElders ? l10n.familyInviteBodyElder : l10n.familyInviteBody, style: Theme.of(context).textTheme.bodySmall),
                            ],
                          ),
                        ),
                        Icon(HallyIcons.caretRight, color: HallyColors.readableOn(HallyColors.mint, Theme.of(context).brightness)),
                      ],
                    ),
                  ),
                ),
                HallySectionHeader(title: l10n.familyTogether),
                HallyListCard(
                  children: [
                    HallyModuleRow(key: const Key('family.map'), icon: HallyIcons.mapPin, color: HallyColors.cherry, title: l10n.locTitle, subtitle: l10n.locTileBody, onTap: () => context.push('/map')),
                    HallyModuleRow(key: const Key('family.shopping'), icon: HallyIcons.basket, color: HallyModule.shopping, title: l10n.shoppingTitle, subtitle: l10n.shoppingBody, onTap: () => context.push('/shopping')),
                    // A family that only looks after an elderly relative has no school run or children's cherry goal.
                    if (!f.caresOnlyForElders)
                      HallyModuleRow(key: const Key('family.schoolRun'), icon: HallyIcons.car, color: HallyModule.duties, title: l10n.dutiesTitle, subtitle: l10n.dutiesBody, onTap: () => context.push('/school-run')),
                    HallyModuleRow(key: const Key('family.specialDays'), icon: HallyIcons.cake, color: HallyColors.cherry, title: l10n.specialDaysTitle, subtitle: l10n.specialDaysTileBody, onTap: () => context.push('/special-days')),
                    HallyModuleRow(key: const Key('family.album'), icon: HallyIcons.images, color: HallyColors.mint, title: l10n.albumTitle, subtitle: l10n.albumTileBody, onTap: () => context.push('/album')),
                    HallyModuleRow(key: const Key('family.prep'), icon: HallyIcons.backpack, color: HallyColors.apricot, title: l10n.prepTitle, subtitle: l10n.prepTileBody, onTap: () => context.push('/prep')),
                    if (!(ref.watch(meProvider).value?.primaryFamily?.isRelative ?? false))
                      HallyModuleRow(key: const Key('family.vault'), icon: HallyIcons.lock, color: HallyColors.cherry, title: l10n.vaultTitle, subtitle: l10n.vaultTileBody, onTap: () => context.push('/vault')),
                    HallyModuleRow(key: const Key('family.expenses'), icon: HallyIcons.wallet, color: HallyModule.expenses, title: l10n.expensesTitle, subtitle: l10n.expensesBody, onTap: () => context.push('/expenses')),
                    HallyModuleRow(key: const Key('family.balance'), icon: HallyIcons.scales, color: HallyColors.lavender, title: l10n.balanceTileTitle, subtitle: l10n.balanceTileBody, onTap: () => context.push('/balance')),
                    if (!f.caresOnlyForElders)
                      HallyModuleRow(key: const Key('family.goal'), icon: HallyIcons.flag, color: HallyColors.cherry, title: l10n.goalTitle, subtitle: l10n.goalTileBody, onTap: () => context.push('/family-goal?familyId=${f.id}')),
                  ],
                ),
                const SizedBox(height: HallySpace.sm),
                Center(
                  child: TextButton.icon(
                    key: const Key('family.allFeatures'),
                    onPressed: () => context.push('/features'),
                    icon: const Icon(HallyIcons.squaresFour),
                    label: Text(l10n.allFeaturesTitle),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// "Ela, Deniz · Bitiş: 31 Mart 2027" for a caregiver row.
String _caregiverLine(BuildContext context, FamilyMember m, FamilyDetails f) {
  final l10n = AppLocalizations.of(context);
  final names = m.childIds.isEmpty
      ? l10n.caregiverAllChildren
      : f.children.where((c) => m.childIds.contains(c.id)).map((c) => c.firstName).join(', ');
  if (m.accessUntil == null) return names;
  return '$names · ${l10n.caregiverEnds(formatShortDate(m.accessUntil!, Localizations.localeOf(context).toLanguageTag()))}';
}

/// "Bu haftanın kartı": a lavender row pinned under the family card.
class _WeeklyCardEntry extends StatelessWidget {
  const _WeeklyCardEntry({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyColors.lavender, b);
    return HallyPressable(
      key: const Key('family.weeklyCard'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 4),
        decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.lavender, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(alpha: b == Brightness.dark ? 0.35 : 0.7), borderRadius: BorderRadius.circular(14)),
              child: Icon(HallyIcons.sparkle, size: 20, color: fg),
            ),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.familyWeeklyCard, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  Text(l10n.familyWeeklyReportBody, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: fg)),
                ],
              ),
            ),
            Icon(HallyIcons.caretRight, size: 16, color: fg),
          ],
        ),
      ),
    );
  }
}

/// Soft powder card with the family photo, the family name and overlapping member avatars.
class _FamilyHero extends ConsumerWidget {
  const _FamilyHero({required this.family});

  final FamilyDetails family;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Container(
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyColors.powder, b),
        borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          const Positioned(
            right: -30,
            bottom: -50,
            child: Opacity(
              opacity: 0.16,
              child: HallyMark(size: 170, colors: HallyMarkColors.onLight),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(HallySpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // The family screen is parents only (a caregiver's tab is Messages), so this can always edit.
                    EditablePhoto(
                      key: const Key('family.photo'),
                      size: 84,
                      label: l10n.familyPhotoChange,
                      onTap: () => changeFamilyPhoto(context, ref, family),
                      child: FamilyPhoto(photoUrl: family.photoUrl, size: 84, ring: true),
                    ),
                    const SizedBox(width: HallySpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(family.name, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: HallySpace.xs),
                          Row(
                            children: [
                              Icon(HallyIcons.heart, size: 16, color: HallyColors.accent(HallyColors.cherry, b)),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  l10n.familyHeroBody(family.members.length),
                                  style: TextStyle(color: HallyColors.readableOn(HallyColors.powder, b), fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: HallySpace.md),
                // Everyone as a tall "capsule" portrait: their drawn look, their photo or their initial.
                SizedBox(
                  height: 122 + textGrowth(context, 18),
                  child: ListView(
                    key: const Key('family.capsules'),
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    children: [
                      for (final m in family.members)
                        _PersonCapsule(key: Key('family.capsule.${m.userId}'), name: m.displayName, look: m.look, photoUrl: m.photoUrl),
                      // A child opens their page on the Kids tab; a relative opens their "Yakınım" page.
                      for (final c in family.people)
                        _PersonCapsule(
                          key: Key('family.capsule.${c.id}'),
                          name: c.firstName,
                          look: c.look,
                          photoUrl: c.photoUrl,
                          onTap: c.isElder
                              ? () {
                                  ref.read(careProfileProvider.notifier).select(c.id);
                                  context.go('/kids');
                                }
                              : () => openChildPage(context, ref, c.id),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One person on the family card: a tall rounded portrait with their name under it. A drawn look fills the capsule;
/// a photo or the initial sits in a circle on a soft background.
class _PersonCapsule extends StatelessWidget {
  const _PersonCapsule({super.key, required this.name, required this.look, required this.photoUrl, this.onTap});

  final String name;
  final String? look;
  final String? photoUrl;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const w = 58.0;
    const h = 90.0;
    final face = HallyLooks.face(look);
    final Widget portrait = face != null
        ? HallyFaceCapsule(face: face, width: w, height: h)
        : Container(
            width: w,
            height: h,
            alignment: Alignment.bottomCenter,
            padding: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(w / 2),
              boxShadow: HallyShadows.lift(theme.brightness),
            ),
            child: photoUrl == null
                ? HallyAvatar(name: name, size: w - 12)
                : MemberAvatar(name: name, photoUrl: photoUrl, size: w - 12),
          );
    return Padding(
      padding: const EdgeInsets.only(right: HallySpace.sm + 2),
      child: Semantics(
        label: name,
        button: onTap != null,
        onTap: onTap,
        child: ExcludeSemantics(
          child: HallyPressable(
            onTap: onTap,
            child: Column(
              children: [
                portrait,
                const SizedBox(height: 6),
                SizedBox(
                  width: w + 8,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
