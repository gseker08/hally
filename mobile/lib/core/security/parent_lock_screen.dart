import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/gen/app_localizations.dart';
import '../design/tokens.dart';
import 'parent_lock.dart';
import 'package:hally/core/design/icons.dart';

/// Profile → Güvenlik: the Ebeveyn kilidi switch and what it covers.
class ParentLockScreen extends ConsumerStatefulWidget {
  const ParentLockScreen({super.key});

  @override
  ConsumerState<ParentLockScreen> createState() => _ParentLockScreenState();
}

class _ParentLockScreenState extends ConsumerState<ParentLockScreen> {
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final ok = await ref.read(parentLockProvider).setEnabled(on);
    ref.invalidate(parentLockEnabledProvider);
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(l10n.parentLockCancelled)));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final enabled = ref.watch(parentLockEnabledProvider).value;
    final available = ref.watch(parentLockAvailableProvider).value ?? true;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.4);

    Widget area(IconData icon, Color color, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 32, child: Icon(icon, color: color, size: 20)),
            Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ]),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.securityTitle)),
      body: ListView(
        padding: const EdgeInsets.all(HallySpace.md),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile(
              key: const Key('parentLock.toggle'),
              contentPadding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: 4),
              secondary: const Icon(HallyIcons.fingerprint, color: HallyColors.cherry, size: 30),
              title: Text(l10n.parentLockName, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(l10n.parentLockToggleHint),
              value: enabled ?? true,
              onChanged: enabled == null || _busy ? null : _toggle,
            ),
          ),
          const SizedBox(height: HallySpace.md),
          Text(l10n.parentLockIntro, style: muted),
          if (!available) ...[
            const SizedBox(height: HallySpace.md),
            Container(
              key: const Key('parentLock.noScreenLock'),
              padding: const EdgeInsets.all(HallySpace.md),
              decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.peach, theme.brightness), borderRadius: BorderRadius.circular(16)),
              child: Text(l10n.parentLockNoScreenLock, style: theme.textTheme.bodyMedium?.copyWith(color: theme.brightness == Brightness.dark ? HallyColors.peachDark : const Color(0xFF8A5326), height: 1.4)),
            ),
          ],
          const SizedBox(height: HallySpace.lg),
          Text(l10n.parentLockWhen, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.sm),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm),
              child: Column(children: [
                area(HallyIcons.star, HallyColors.cherry, l10n.parentLockAreaCherries),
                area(HallyIcons.timer, HallyColors.lavender, l10n.parentLockAreaScreen),
                area(HallyIcons.deviceMobile, HallyColors.sky, l10n.parentLockAreaChildMode),
                area(HallyIcons.piggyBank, HallyColors.butter, l10n.parentLockAreaMoney),
                area(HallyIcons.users, HallyColors.sage, l10n.parentLockAreaFamily),
              ]),
            ),
          ),
          const SizedBox(height: HallySpace.md),
          Text(l10n.parentLockFootnote, style: muted?.copyWith(fontSize: 13)),
        ],
      ),
    );
  }
}
