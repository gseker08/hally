import 'package:flutter/material.dart';

import 'tokens.dart';

/// The "Sıcak ışık" light at the top of a screen: a soft radial glow that fades into the canvas. Peach in the
/// morning, lavender in the evening ([HallyGlow.isEvening]); [blush] gives the brand's pink light (welcome flow).
/// Only Today and the welcome flow use it, so it stays Today's signature; other pages are plain.
class HallyTopGlow extends StatelessWidget {
  const HallyTopGlow({super.key, this.height = 420, this.blush = false, this.now});

  final double height;
  final bool blush;

  /// For tests and screenshots; defaults to the clock.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final evening = HallyGlow.isEvening(now ?? DateTime.now());
    final (top, mid) = switch ((blush, evening, dark)) {
      (true, _, false) => (HallyGlow.blushTop, HallyGlow.blushMid),
      (true, _, true) => (HallyGlow.blushTopDark, HallyGlow.blushMidDark),
      (false, true, false) => (HallyGlow.eveningTop, HallyGlow.eveningMid),
      (false, true, true) => (HallyGlow.eveningTopDark, HallyGlow.eveningMidDark),
      (false, false, false) => (HallyGlow.morningTop, HallyGlow.morningMid),
      (false, false, true) => (HallyGlow.morningTopDark, HallyGlow.morningMidDark),
    };
    return IgnorePointer(
      child: SizedBox(
        key: Key(evening && !blush ? 'glow.evening' : 'glow.morning'),
        height: height,
        width: double.infinity,
        // The radial light is wider than it is tall; a vertical fade makes sure its lower edge never shows a seam.
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.white, Colors.white, Color(0x00FFFFFF)],
            stops: [0, 0.55, 1],
          ).createShader(rect),
          child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 1.25,
              colors: [top, mid, mid.withValues(alpha: 0)],
              stops: const [0, 0.45, 1],
            ),
          ),
        ),
        ),
      ),
    );
  }
}
