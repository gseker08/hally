import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'call_controller.dart';
import 'calls_repository.dart';
import 'package:hally/core/design/icons.dart';

final kidCallContactsProvider = FutureProvider.autoDispose<List<CallContact>>((ref) => ref.watch(childCallsApiProvider).contacts());

/// Child mode "Ara": big buttons for the parents. Works on the lock page too: a locked screen never blocks a call home.
class KidCallPage extends ConsumerWidget {
  const KidCallPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final contacts = ref.watch(kidCallContactsProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.lg, HallySpace.md, HallySpace.lg),
      children: [
        Text(l10n.kidTabCall, style: theme.textTheme.headlineSmall),
        const SizedBox(height: HallySpace.xs),
        Text(l10n.kidCallTitle, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: HallySpace.md),
        ...contacts.when(
          loading: () => [const Padding(padding: EdgeInsets.all(HallySpace.xl), child: HallyLoading())],
          error: (e, _) => [HallyErrorState(error: e, onRetry: () => ref.invalidate(kidCallContactsProvider))],
          data: (list) => list.isEmpty
              ? [Text(l10n.callNoOne)]
              : [
                  for (final c in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: HallySpace.sm + 6),
                      child: Material(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(28),
                        child: InkWell(
                          key: Key('kid.call.${c.to}'),
                          borderRadius: BorderRadius.circular(28),
                          onTap: () => ref.read(callControllerProvider.notifier).start(c.to, video: true),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Row(children: [
                              HallyAvatar(name: c.party.name, size: 72),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(c.party.name,
                                    style: const TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 22)),
                              ),
                              Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(color: HallyColors.cherryStrong, borderRadius: BorderRadius.circular(18)),
                                child: const Icon(HallyIcons.videoCamera, color: Colors.white, size: 28),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                ],
        ),
        Container(
          margin: const EdgeInsets.only(top: HallySpace.sm),
          padding: const EdgeInsets.all(HallySpace.md),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, theme.brightness), borderRadius: BorderRadius.circular(22)),
          child: Text(l10n.kidCallNote, style: theme.textTheme.bodyMedium),
        ),
      ],
    );
  }
}

/// "Ailemi ara" on the lock and night pages.
Future<void> showKidCallSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const FractionallySizedBox(heightFactor: 0.8, child: KidCallPage()),
    );
