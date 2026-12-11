import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/app_theme_mode.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';

String themeChoiceLabel(AppLocalizations l10n, AppThemeChoice choice) => switch (choice) {
      AppThemeChoice.system => l10n.themeSystem,
      AppThemeChoice.light => l10n.themeLight,
      AppThemeChoice.dark => l10n.themeDark,
    };

IconData themeChoiceIcon(AppThemeChoice choice) => switch (choice) {
      AppThemeChoice.system => HallyIcons.deviceMobile,
      AppThemeChoice.light => HallyIcons.sun,
      AppThemeChoice.dark => HallyIcons.moon,
    };

Future<void> showThemeSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (_) => const _ThemeSheet(),
    );

/// Same as phone / Light / Dark. The pick applies at once, so the sheet itself changes look while it is open.
class _ThemeSheet extends ConsumerWidget {
  const _ThemeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final current = ref.watch(themeChoiceProvider);
    Color badge(AppThemeChoice c) => switch (c) {
          AppThemeChoice.system => HallyColors.sky,
          AppThemeChoice.light => HallyColors.butter,
          AppThemeChoice.dark => HallyColors.lavender,
        };
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(l10n.themeTitle, style: theme.textTheme.titleLarge),
          ),
          for (final choice in AppThemeChoice.values)
            ListTile(
              key: Key('theme.${choice.name}'),
              minVerticalPadding: HallySpace.sm,
              leading: HallyIconBadge(icon: themeChoiceIcon(choice), color: badge(choice), size: 40),
              title: Text(themeChoiceLabel(l10n, choice)),
              subtitle: choice == AppThemeChoice.system ? Text(l10n.themeSystemBody) : null,
              trailing: choice == current ? Icon(HallyIcons.check, color: theme.colorScheme.primary) : null,
              selected: choice == current,
              onTap: () {
                ref.read(themeChoiceProvider.notifier).set(choice);
                Navigator.of(context).pop();
              },
            ),
          const SizedBox(height: HallySpace.sm),
        ],
      ),
    );
  }
}

/// One tap on Today's top bar: dark when the screen is light, light when it is dark. "Telefonla aynı" stays
/// in Profile > Görünüm.
class ThemeToggleButton extends ConsumerWidget {
  const ThemeToggleButton({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      key: const Key('today.theme'),
      tooltip: dark ? l10n.themeToggleToLight : l10n.themeToggleToDark,
      onPressed: () => ref.read(themeChoiceProvider.notifier).set(dark ? AppThemeChoice.light : AppThemeChoice.dark),
      icon: AnimatedSwitcher(
        duration: HallyMotion.fast,
        transitionBuilder: (child, anim) => RotationTransition(
            turns: Tween(begin: 0.75, end: 1.0).animate(anim), child: FadeTransition(opacity: anim, child: child)),
        child: Icon(dark ? HallyIcons.sun : HallyIcons.moon, key: ValueKey(dark), color: color),
      ),
    );
  }
}
