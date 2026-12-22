import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import 'calls_repository.dart';

/// "Kim kimi arayabilir": who may call whom in the family, and the two switches parents control.
class CallSettingsScreen extends ConsumerStatefulWidget {
  const CallSettingsScreen({super.key});

  @override
  ConsumerState<CallSettingsScreen> createState() => _CallSettingsScreenState();
}

class _CallSettingsScreenState extends ConsumerState<CallSettingsScreen> {
  bool _saving = false;

  Future<void> _save(String familyId, CallSettings next) async {
    setState(() => _saving = true);
    try {
      await ref.read(familyCallsApiProvider(familyId)).saveSettings(next);
      ref.invalidate(callSettingsProvider(familyId));
    } on ApiException {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).errorGeneric)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final settings = ref.watch(callSettingsProvider(familyId));
    final family = ref.watch(familyProvider(familyId)).value;
    final parents = family?.members.where((m) => m.role != 'Caregiver').toList() ?? const [];
    final caregivers = family?.members.where((m) => m.role == 'Caregiver' && !m.isRelative).toList() ?? const [];
    final relatives = family?.members.where((m) => m.isRelative).toList() ?? const [];
    final kids = family?.children ?? const <ChildProfile>[];

    Widget row(String name, String rule, String badge, Color tint) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
          leading: HallyAvatar(name: name, size: 38),
          title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(rule),
          trailing: HallyPill(label: badge, color: tint),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.callSettingsTitle)),
      body: settings.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(callSettingsProvider(familyId))),
        data: (s) => ListView(
          padding: const EdgeInsets.all(HallySpace.md),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: [
                if (parents.isNotEmpty)
                  row(parents.map((m) => m.displayName.split(' ').first).join(', '), l10n.callSettingsParents, l10n.callRoleParent, HallyColors.cherry),
                for (final c in caregivers)
                  row(c.displayName, s.caregiverCanCallChildren ? l10n.callSettingsParents : l10n.callSettingsCaregiver, l10n.callRoleCaregiver,
                      HallyColors.mist),
                for (final r in relatives) row(r.displayName, l10n.callSettingsRelative, l10n.roleRelative, HallyColors.mist),
                for (final k in kids)
                  row(
                      k.firstName,
                      relatives.isNotEmpty
                          ? l10n.callSettingsChildFamily
                          : s.siblingChat && kids.length > 1
                              ? l10n.callSettingsChildSiblings
                              : l10n.callSettingsChild,
                      l10n.callRoleChild,
                      HallyColors.peach),
              ]),
            ),
            const SizedBox(height: HallySpace.md),
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: [
                SwitchListTile(
                  key: const Key('callSettings.caregiver'),
                  value: s.caregiverCanCallChildren,
                  title: Text(l10n.callSettingsCaregiverKids),
                  onChanged: _saving
                      ? null
                      : (v) => _save(familyId, s.copyWith(caregiverCanCallChildren: v)),
                ),
                SwitchListTile(
                  key: const Key('callSettings.quiet'),
                  value: s.childQuietHours,
                  title: Text(l10n.callSettingsQuiet),
                  onChanged: _saving
                      ? null
                      : (v) => _save(familyId, s.copyWith(childQuietHours: v)),
                ),
                SwitchListTile(
                  key: const Key('callSettings.siblings'),
                  value: s.siblingChat,
                  title: Text(l10n.callSettingsSiblings),
                  subtitle: Text(l10n.callSettingsSiblingsBody),
                  onChanged: _saving ? null : (v) => _save(familyId, s.copyWith(siblingChat: v)),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(HallySpace.sm),
              child: Text(l10n.callSettingsNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          ],
        ),
      ),
    );
  }
}
