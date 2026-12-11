import 'package:flutter/material.dart';

import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';

/// Thin progress for the three intro steps (Welcome, Trust, Demo): the current step is a short bar.
class OnboardingDots extends StatelessWidget {
  const OnboardingDots({super.key, required this.step});

  /// 1, 2 or 3.
  final int step;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final on = HallyColors.accent(HallyColors.cherry, b);
    final off = b == Brightness.dark ? HallyColors.lineDark : HallyColors.line;
    return Semantics(
      label: AppLocalizations.of(context).onboardingStep(step, 3),
      child: ExcludeSemantics(
        child: Row(
          key: Key('onboarding.dots.$step'),
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 1; i <= 3; i++)
              AnimatedContainer(
                duration: HallyMotion.medium,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == step ? 22 : 7,
                height: 7,
                decoration: BoxDecoration(color: i == step ? on : off, borderRadius: BorderRadius.circular(HallyRadius.pill)),
              ),
          ],
        ),
      ),
    );
  }
}
