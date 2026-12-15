import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calendar_sync/calendar_sync_screens.dart';
import '../capture/capture_sheet.dart';
import '../../core/auth/auth_repository.dart';
import '../elder/elder.dart';
import '../expecting/pregnancy.dart';
import '../family/family_repository.dart';
import '../location/location_screens.dart';
import '../share/share_listener.dart';
import 'package:hally/core/design/icons.dart';

/// Tabs: Today · Calendar · Add (raised centre action, opens the add sheet) · Kids · Family.
/// The assistant opens from the "Ask Hally" bar on Today; settings open from the avatar on every tab.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // Caregivers get no Add button (planning and AI capture are for parents) and Messages in place of Family.
    final caregiver = ref.watch(isCaregiverProvider);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    final elder = familyId == null ? null : ref.watch(activeElderProvider(familyId));
    final pregnancy = familyId == null ? null : ref.watch(activePregnancyProvider(familyId));
    void go(int branch) {
      HapticFeedback.selectionClick();
      shell.goBranch(branch, initialLocation: branch == shell.currentIndex);
    }

    return Scaffold(
      extendBody: true,
      body: ShareListener(child: CalendarSyncListener(child: LocationReporterScope(child: shell))),
      bottomNavigationBar: HallyNavBar(
        currentIndex: shell.currentIndex,
        items: [
          HallyNavItem(icon: HallyIcons.sun, activeIcon: HallyIcons.sun, label: l10n.tabToday),
          HallyNavItem(icon: HallyIcons.calendarDots, activeIcon: HallyIcons.calendarDots, label: l10n.tabCalendar),
          if (pregnancy != null)
            HallyNavItem(icon: HallyIcons.babyCarriage, activeIcon: HallyIcons.babyCarriage, label: pregnancyName(l10n, pregnancy))
          else if (elder != null)
            HallyNavItem(icon: HallyIcons.heart, activeIcon: HallyIcons.heart, label: elderName(l10n, elder))
          else
            HallyNavItem(icon: HallyIcons.baby, activeIcon: HallyIcons.baby, label: l10n.tabKids),
          if (caregiver)
            HallyNavItem(icon: HallyIcons.chatsCircle, activeIcon: HallyIcons.chatsCircle, label: l10n.chatsTitle)
          else
            HallyNavItem(icon: HallyIcons.house, activeIcon: HallyIcons.house, label: l10n.tabFamily),
        ],
        centerLabel: caregiver ? null : l10n.tabCapture,
        onTap: go,
        onCenterTap: () {
          HapticFeedback.mediumImpact();
          showCaptureSheet(context, ref);
        },
      ),
    );
  }
}

class HallyNavItem {
  const HallyNavItem({required this.icon, required this.activeIcon, required this.label});

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

/// Slim floating bar: thin outline icons, the current tab in ink with a small cherry dot,
/// and the Add action as a round cherry button in line with the tabs (cherry = the main action).
class HallyNavBar extends StatelessWidget {
  const HallyNavBar({
    super.key,
    required this.currentIndex,
    required this.items,
    required this.centerLabel,
    required this.onTap,
    required this.onCenterTap,
  });

  final int currentIndex;
  final List<HallyNavItem> items;
  /// Null hides the Add button (caregivers).
  final String? centerLabel;
  final ValueChanged<int> onTap;
  final VoidCallback onCenterTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return SafeArea(
      minimum: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.sm),
      // "Sıcak ışık": a floating pill over the white canvas.
      child: Container(
        height: 64,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.97),
          borderRadius: BorderRadius.circular(HallyRadius.pill),
          border: Border.all(color: dark ? theme.colorScheme.outlineVariant : HallyColors.lineSoft),
          boxShadow: HallyShadows.float(theme.brightness),
        ),
        child: Row(
          children: [
            for (var i = 0; i < items.length ~/ 2; i++)
              Expanded(child: _Tab(item: items[i], selected: currentIndex == i, onTap: () => onTap(i))),
            if (centerLabel != null)
              Expanded(
                child: Center(
                  child: Semantics(
                    button: true,
                    label: centerLabel,
                    child: Tooltip(
                      message: centerLabel!,
                      child: GestureDetector(
                        key: const Key('tab.capture'),
                        onTap: onCenterTap,
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: HallyColors.accent(HallyColors.cherry, theme.brightness),
                            shape: BoxShape.circle,
                            boxShadow: HallyShadows.button(theme.brightness),
                          ),
                          child: Icon(HallyIcons.plus, color: dark ? HallyColors.canvasDark : Colors.white, size: 26),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            for (var i = items.length ~/ 2; i < items.length; i++)
              Expanded(child: _Tab(item: items[i], selected: currentIndex == i, onTap: () => onTap(i))),
          ],
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.item, required this.selected, required this.onTap});

  final HallyNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.8);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(HallyRadius.md),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(item.icon, color: color, size: 23),
            const SizedBox(height: 2),
            Text(
              item.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: color, fontSize: 11, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
            ),
            const SizedBox(height: 3),
            AnimatedContainer(
              duration: HallyMotion.medium,
              curve: HallyMotion.curve,
              width: selected ? 4 : 0,
              height: 4,
              decoration: BoxDecoration(color: HallyColors.accent(HallyColors.cherry, theme.brightness), shape: BoxShape.circle),
            ),
          ],
        ),
      ),
    );
  }
}
