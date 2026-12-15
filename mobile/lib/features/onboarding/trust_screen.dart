import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/design/faces.dart';
import '../../core/design/glow.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'package:hally/core/design/icons.dart';
import 'onboarding_dots.dart';

/// "Approval-first AI" promise, shown before sign-in.
class TrustScreen extends ConsumerWidget {
  const TrustScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final points = [
      (HallyIcons.eye, l10n.trustPoint1),
      (HallyIcons.lock, l10n.trustPoint2),
      (HallyIcons.broom, l10n.trustPoint3),
    ];
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const OnboardingDots(step: 2),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
      ),
      body: Stack(
        children: [
          const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 420, blush: true)),
          HallyPage(
            bottom: FilledButton(
              key: const Key('trust.continue'),
              onPressed: () {
                ref.read(analyticsProvider).track(AnalyticsEvent.trustAccepted);
                context.push('/demo');
              },
              child: Text(l10n.trustContinue),
            ),
            children: [
              const SizedBox(height: HallySpace.sm),
              const Center(child: HallyMascot(key: Key('trust.mascot'), size: 132)),
              const SizedBox(height: HallySpace.md),
              Text(l10n.trustTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineMedium),
              const SizedBox(height: HallySpace.xs),
              Text(
                l10n.trustSubtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: HallySpace.sm),
              // Each promise on its own floating card, led by a small ink chip (the "Sıcak ışık" card look).
              for (final (i, (icon, text)) in points.indexed)
                HallyEntrance(
                  index: i + 1,
                  child: Container(
                    margin: const EdgeInsets.only(top: HallySpace.sm + 2),
                    padding: const EdgeInsets.all(HallySpace.sm + 4),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                      border: Border.all(color: b == Brightness.dark ? HallyColors.lineDark : HallyColors.lineSoft),
                      boxShadow: HallyShadows.soft(b),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(color: theme.colorScheme.onSurface, shape: BoxShape.circle),
                          child: Icon(icon, size: 21, color: theme.colorScheme.surface),
                        ),
                        const SizedBox(width: HallySpace.md),
                        Expanded(child: Text(text, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.35))),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
