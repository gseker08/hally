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
import '../family/family_repository.dart';
import '../location/location_screens.dart';
import '../share/share_listener.dart';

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
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    final elder = familyId == null ? null : ref.watch(activeElderProvider(familyId));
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
          HallyNavItem(icon: Icons.wb_sunny_outlined, activeIcon: Icons.wb_sunny_rounded, label: l10n.tabToday),
          HallyNavItem(icon: Icons.calendar_month_outlined, activeIcon: Icons.calendar_month_rounded, label: l10n.tabCalendar),
          if (elder != null)
            HallyNavItem(icon: Icons.favorite_outline_rounded, activeIcon: Icons.favorite_rounded, label: elderName(l10n, elder))
          else
            HallyNavItem(icon: Icons.child_care_outlined, activeIcon: Icons.child_care_rounded, label: l10n.tabKids),
          if (caregiver)
            HallyNavItem(icon: Icons.forum_outlined, activeIcon: Icons.forum_rounded, label: l10n.chatsTitle)
          else
            HallyNavItem(icon: Icons.home_outlined, activeIcon: Icons.home_rounded, label: l10n.tabFamily),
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
/// and the Add action as a flat cherry button in line with the tabs (cherry = the main action).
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
      child: Container(
        height: 60,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.98),
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          border: Border.all(color: theme.colorScheme.outlineVariant),
          boxShadow: HallyShadows.soft(theme.brightness),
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
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(Icons.add_rounded, color: dark ? HallyColors.canvasDark : Colors.white, size: 26),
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
