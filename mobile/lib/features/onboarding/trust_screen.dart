import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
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
      (HallyIcons.eye, HallyColors.cherry, l10n.trustPoint1),
      (HallyIcons.lock, HallyColors.mint, l10n.trustPoint2),
      (HallyIcons.broom, HallyColors.apricot, l10n.trustPoint3),
    ];
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Scaffold(
      appBar: AppBar(title: const OnboardingDots(step: 2), centerTitle: true),
      body: HallyPage(
        bottom: FilledButton(
          key: const Key('trust.continue'),
          onPressed: () {
            ref.read(analyticsProvider).track(AnalyticsEvent.trustAccepted);
            context.push('/demo');
          },
          child: Text(l10n.trustContinue),
        ),
        children: [
          Image.asset('assets/illustrations/scene_care.webp', height: 170, fit: BoxFit.contain, excludeFromSemantics: true),
          const SizedBox(height: HallySpace.md),
          Text(l10n.trustTitle, style: theme.textTheme.headlineMedium),
          const SizedBox(height: HallySpace.xs),
          Text(l10n.trustSubtitle, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.sm),
          for (final (i, (icon, color, text)) in points.indexed)
            HallyEntrance(
              index: i + 1,
              child: Padding(
                padding: const EdgeInsets.only(top: HallySpace.md),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
                      child: Icon(icon, size: 22, color: HallyColors.readableOn(color, b)),
                    ),
                    const SizedBox(width: HallySpace.md),
                    Expanded(child: Text(text, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.35))),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
