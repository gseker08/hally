import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/app_theme_mode.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../core/locale/app_language.dart';
import '../../l10n/gen/app_localizations.dart';
import '../referral/referral.dart' show ReferralCard;
import '../billing/billing_repository.dart';
import '../family/family_photos.dart';
import '../family/family_repository.dart';
import '../family/kinship.dart';
import '../family/language_sheet.dart';
import '../notifications/push.dart';
import 'theme_sheet.dart';
import 'package:hally/core/design/icons.dart';
import '../home/widget_add.dart';
import '../home/widget_privacy.dart';

/// The signed-in parent's avatar; opens Profile and settings. Sits top-right on every tab.
class ProfileButton extends ConsumerWidget {
  const ProfileButton({super.key, this.size = 38, this.ring = false});

  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final name = ref.watch(meProvider).value?.displayName ?? '';
    return Semantics(
      button: true,
      label: l10n.profileTitle,
      child: HallyPressable(
        key: const Key('profile.open'),
        onTap: () => context.push('/profile'),
        child: MemberAvatar(name: name, photoUrl: ref.watch(myPhotoUrlProvider), size: size, ring: ring),
      ),
    );
  }
}

/// Personal settings: plan, language, light/dark look, helper links, privacy and sign-out. These used to sit at the bottom of the
/// Family tab; they are about the signed-in parent, not the family's shared work.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final me = ref.watch(meProvider).value;
    if (me == null) return const Scaffold(body: HallyLoading());
    final family = me.primaryFamily == null ? null : ref.watch(familyProvider(me.primaryFamily!.id)).value;
    final role = family?.members.where((m) => m.userId == me.id).firstOrNull?.role;

    Widget tile(Key key, IconData icon, Color color, String title, String? subtitle, VoidCallback onTap) => ListTile(
          key: key,
          leading: HallyIconBadge(icon: icon, color: color, size: 40),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: const Icon(HallyIcons.caretRight),
          onTap: onTap,
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.profileTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 48),
        children: [
          Row(
            children: [
              if (family == null)
                HallyAvatar(name: me.displayName, size: 64)
              else
                EditablePhoto(
                  key: const Key('profile.photo'),
                  size: 64,
                  label: l10n.myPhotoChange,
                  onTap: () => changeMyPhoto(context, ref, family.id,
                      hasPhoto: family.photoOf(me.id) != null, name: me.displayName, look: family.lookOf(me.id)),
                  child: MemberAvatar(name: me.displayName, photoUrl: family.photoOf(me.id), size: 64),
                ),
              const SizedBox(width: HallySpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(me.displayName, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    if (family != null)
                      Text(
                        role == null
                            ? family.name
                            : '${family.name} · ${me.primaryFamily?.isRelative == true ? l10n.roleRelative : role == 'Caregiver' ? l10n.roleCaregiver : parentRoleLabel(l10n, elderOnly: family.caresOnlyForElders)}',
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (family != null)
            Padding(
              padding: const EdgeInsets.only(top: HallySpace.sm),
              child: Text(l10n.myPhotoHint, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          const SizedBox(height: HallySpace.lg),
          // Free launch: nothing is sold yet, so there is no plan to show.
          if (ref.watch(entitlementProvider).value?.sellingEnabled ?? true) ...[
            _PlanCard(entitlement: ref.watch(entitlementProvider).value),
            const SizedBox(height: HallySpace.md),
          ],
          // Gifting Plus changes the family's plan, so only parents invite (a caregiver is a guest here).
          if (family != null && role != 'Caregiver') ...[
            const ReferralCard(),
            const SizedBox(height: HallySpace.md),
          ],
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                if (role != 'Caregiver')
                  tile(const Key('profile.todayFocus'), HallyIcons.squaresFour, HallyColors.cherry, l10n.focusSettingsTitle,
                      l10n.focusSettingsSubtitle, () => context.push('/today-focus')),
                if (role != 'Caregiver')
                  tile(const Key('profile.calendars'), HallyIcons.calendarDots, HallyColors.lavender, l10n.calSyncTitle, l10n.calSyncProfileSubtitle,
                      () => context.push('/calendar-sync')),
                if (role != 'Caregiver')
                  tile(const Key('profile.calls'), HallyIcons.videoCamera, HallyColors.cherry, l10n.callSettingsEntry, l10n.callSettingsTitle,
                      () => context.push('/call-settings')),
                // Ebeveyn kilidi guards parent-only actions and share links are parents' too: a caregiver has neither.
                if (role != 'Caregiver')
                  tile(const Key('profile.security'), HallyIcons.fingerprint, HallyColors.lavender, l10n.securityTitle, l10n.securitySubtitle,
                      () => context.push('/parent-lock')),
                tile(const Key('profile.tips'), HallyIcons.lightbulb, HallyColors.butter, l10n.tipSettingsTitle, l10n.tipSettingsSubtitle,
                    () => context.push('/tips-settings')),
                tile(const Key('family.language'), HallyIcons.translate, HallyColors.apricot, l10n.languageTitle,
                    languageLabel(l10n, ref.watch(languageProvider)), () => showLanguageSheet(context)),
                tile(const Key('profile.theme'), themeChoiceIcon(ref.watch(themeChoiceProvider)), HallyColors.lavender, l10n.themeTitle,
                    themeChoiceLabel(l10n, ref.watch(themeChoiceProvider)), () => showThemeSheet(context)),
                if (role != 'Caregiver')
                  tile(const Key('family.helperLinks'), HallyIcons.handHeart, HallyColors.mint, l10n.familyHelperLinks, l10n.familyHelperLinksBody,
                      () => context.push('/share-links')),
                tile(const Key('family.privacy'), HallyIcons.shield, HallyColors.sky, l10n.privacyTitle, l10n.familyPrivacyBody,
                    () => context.push('/privacy')),
                const WidgetAddTile(),
                // Home screen widgets sit on a phone anyone can glance at: names can be initials there.
                SwitchListTile(
                  key: const Key('profile.widgetNames'),
                  secondary: const HallyIconBadge(icon: HallyIcons.squaresFour, color: HallyColors.sage, size: 40),
                  title: Text(l10n.widgetHideNames),
                  subtitle: Text(l10n.widgetHideNamesBody),
                  value: ref.watch(widgetHideNamesProvider),
                  onChanged: (v) => ref.read(widgetHideNamesProvider.notifier).set(v),
                ),
              ],
            ),
          ),
          const SizedBox(height: HallySpace.lg),
          Center(
            child: TextButton.icon(
              key: const Key('profile.signOut'),
              icon: const Icon(HallyIcons.signOut),
              label: Text(l10n.signOut),
              onPressed: () async {
                final device = await ref.read(pushControllerProvider)?.unregister();
                await ref.read(authRepositoryProvider).signOut(deviceToken: device);
                ref.invalidate(meProvider);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Current plan with this week's scans; opens the plan screen.
class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.entitlement});

  final Entitlement? entitlement;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final e = entitlement;
    final plus = e?.isPlus ?? false;
    final subtitle = e == null
        ? null
        : plus
            ? (e.state == 'Trialing'
                ? l10n.planTrialShort
                : e.state == 'Gift'
                ? l10n.planGiftShort
                : !e.purchasedByMe && e.purchasedByInFamily && e.purchasedByName != null
                    ? l10n.planFamilyShort(e.purchasedByName!)
                    : l10n.planPlusShort)
            : l10n.planFreeUsage(e.usage.scansThisWeek, e.limits.scansPerWeek);
    final b = Theme.of(context).brightness;
    final fg = HallyColors.readableOn(HallyColors.butter, b);
    final ink = Theme.of(context).colorScheme.onSurface;
    return HallyPressable(
      key: const Key('family.plan'),
      onTap: () => context.push('/plan'),
      child: Container(
        padding: const EdgeInsets.all(HallySpace.md),
        decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.butter, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
        child: Row(
          children: [
            Icon(HallyIcons.crown, color: fg, size: 28),
            const SizedBox(width: HallySpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(plus ? l10n.planPlus : l10n.planFree,
                      style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 16, fontFamily: HallyFonts.display)),
                  if (subtitle != null) Text(subtitle, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            Icon(HallyIcons.caretRight, color: fg),
          ],
        ),
      ),
    );
  }
}
