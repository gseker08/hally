import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/config/app_config.dart';
import '../../core/design/brand.dart';
import '../../core/design/faces.dart';
import '../../core/design/glow.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/language_sheet.dart';
import 'onboarding_dots.dart';

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // Scrolls only when the screen is too short (small phones, landscape); otherwise fills it.
    return Scaffold(
      body: Stack(
        children: [
          const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 460, blush: true)),
          SafeArea(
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
                          // The language comes first: everything after this screen is read in it.
                          const SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                OnboardingDots(step: 1),
                                Spacer(),
                                LanguagePill(key: Key('welcome.language')),
                              ],
                            ),
                          ),
                          // The family around Hally: drawn people (never photos) floating around the brand line.
                          Expanded(
                            child: Center(
                              child: _FamilyOrbit(
                                key: const Key('welcome.scene'),
                                slogan: l10n.brandSlogan,
                                width: viewport.maxWidth - 2 * HallySpace.lg,
                                // Takes what the text and buttons leave, within a calm range.
                                height: (viewport.maxHeight - 430).clamp(230.0, 360.0),
                              ),
                            ),
                          ),
                          const SizedBox(height: HallySpace.md),
                          Text(
                            l10n.appTagline(AppConfig.appName),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.displaySmall?.copyWith(height: 1.1, fontSize: 30),
                          ),
                          const SizedBox(height: HallySpace.sm + 2),
                          Text(
                            l10n.welcomeBody,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyLarge
                                ?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45),
                          ),
                          const SizedBox(height: HallySpace.lg),
                          // A narrow pill instead of a full-width bar (the "Sıcak ışık" button).
                          Center(
                            child: FilledButton(
                              key: const Key('welcome.start'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(232, 56),
                                padding: const EdgeInsets.symmetric(horizontal: HallySpace.xl),
                              ),
                              onPressed: () {
                                ref.read(analyticsProvider).track(AnalyticsEvent.onboardingStarted);
                                context.push('/trust');
                              },
                              child: Text(l10n.welcomeStart),
                            ),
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
        ],
      ),
    );
  }
}

/// Six drawn family members around a glass pill with the cherry mark and the brand line, plus a few ink icon
/// chips (calendar, task, message) and sparkles. Positions are fractions of the box so it scales with the phone.
class _FamilyOrbit extends StatelessWidget {
  const _FamilyOrbit({super.key, required this.slogan, required this.width, required this.height});

  final String slogan;
  final double width;
  final double height;

  static const _people = [
    // (face, x, y, size) - x/y are the centre as a fraction of the box.
    (HallyFace.mom, 0.20, 0.20, 76.0),
    (HallyFace.dad, 0.80, 0.16, 70.0),
    (HallyFace.grandma, 0.90, 0.56, 58.0),
    (HallyFace.girl, 0.10, 0.60, 60.0),
    (HallyFace.boy, 0.30, 0.90, 62.0),
    (HallyFace.grandpa, 0.74, 0.90, 56.0),
  ];

  static const _chips = [
    (HallyIcons.calendarDots, 0.50, 0.10),
    (HallyIcons.checkCircle, 0.06, 0.36),
    (HallyIcons.chatCircle, 0.96, 0.34),
    (HallyIcons.heart, 0.52, 0.94),
  ];

  static const _sparkles = [(0.36, 0.30, 14.0), (0.66, 0.36, 18.0), (0.42, 0.72, 12.0), (0.62, 0.70, 16.0)];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final w = width;
    final h = height;
    return ExcludeSemantics(
      child: SizedBox(width: w, height: h, child: Builder(builder: (context) {
        final scale = (h / 320).clamp(0.72, 1.0);
        Widget at(double x, double y, double size, Widget child) =>
            Positioned(left: x * w - size / 2, top: y * h - size / 2, width: size, height: size, child: child);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final (x, y, s) in _sparkles) at(x, y, s, HallySparkle(size: s)),
            for (final (icon, x, y) in _chips)
              at(
                x,
                y,
                36 * scale,
                Container(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurface,
                    shape: BoxShape.circle,
                    boxShadow: HallyShadows.lift(b),
                  ),
                  child: Icon(icon, size: 18 * scale, color: theme.colorScheme.surface),
                ),
              ),
            for (final (face, x, y, s) in _people) at(x, y, s * scale, HallyFaceAvatar(face: face, size: s * scale)),
            Center(
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 18, 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(HallyRadius.pill),
                  border: Border.all(color: b == Brightness.dark ? HallyColors.lineDark : HallyColors.lineSoft),
                  boxShadow: HallyShadows.float(b),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HallyMark(
                        size: 30, colors: b == Brightness.dark ? HallyMarkColors.onDark : HallyMarkColors.onLight),
                    const SizedBox(width: HallySpace.xs + 2),
                    // Longer slogans (German, Portuguese) wrap instead of running out of the pill.
                    Flexible(
                      child: Text(slogan, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      })),
    );
  }
}
