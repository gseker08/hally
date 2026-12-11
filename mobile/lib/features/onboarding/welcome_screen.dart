import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/config/app_config.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'onboarding_dots.dart';

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Scrolls only when the screen is too short (small phones, landscape); otherwise fills it.
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: viewport.maxHeight),
              child: IntrinsicHeight(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.sm, HallySpace.lg, HallySpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 44, child: Center(child: OnboardingDots(step: 1))),
                      // The hand-drawn morning scene: one calm picture instead of product chrome.
                      Expanded(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 160, maxHeight: 300),
                          child: Image.asset(
                            'assets/illustrations/greet_day.webp',
                            key: const Key('welcome.scene'),
                            fit: BoxFit.contain,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ),
                      const SizedBox(height: HallySpace.md),
                      const Align(alignment: Alignment.centerLeft, child: HallyWordmark(height: 28)),
                      const SizedBox(height: HallySpace.md),
                      Text(
                        l10n.appTagline(AppConfig.appName),
                        style: theme.textTheme.displaySmall?.copyWith(height: 1.1, fontSize: 31),
                      ),
                      const SizedBox(height: HallySpace.sm + 2),
                      Text(l10n.welcomeBody, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45)),
                      const SizedBox(height: HallySpace.lg),
                      FilledButton(
                        key: const Key('welcome.start'),
                        onPressed: () {
                          ref.read(analyticsProvider).track(AnalyticsEvent.onboardingStarted);
                          context.push('/trust');
                        },
                        child: Text(l10n.welcomeStart),
                      ),
                      const SizedBox(height: HallySpace.xs),
                      // The other ways in stay one tap away, but quieter than the one main step.
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          TextButton(onPressed: () => context.push('/join'), child: Text(l10n.welcomeHaveInvite)),
                          TextButton(
                            key: const Key('welcome.child'),
                            onPressed: () => context.push('/kid/pair'),
                            child: Text(l10n.welcomeChildPhone),
                          ),
                          TextButton(
                            key: const Key('welcome.easy'),
                            onPressed: () => context.push('/kid/pair?easy=1'),
                            child: Text(l10n.welcomeEasyPhone),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
