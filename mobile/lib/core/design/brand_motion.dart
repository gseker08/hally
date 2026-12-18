import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'faces.dart';
import 'glow.dart';
import 'tokens.dart';

/// The cherry mark in motion (design: /hally/design/logo-animasyonu, v5). The family's faces arrive one by one,
/// the parents turn into the two cherries, the child's sprout opens into the leaf, the cherries swing on their
/// stems, then the app icon and the wordmark appear. Plus two quiet loops built from the same pieces for waiting:
/// [HallyCherrySwing] (short waits) and [HallyCherryFill] (long work such as reading a photo).
///
/// Geometry is the [HallyMark] 100x100 design space; the whole intro is staged in a 320x320 box.

/// Motion curves: Material 3 "emphasized" family, one language for every step.
abstract final class _Ease {
  static const decel = Cubic(0.05, 0.7, 0.1, 1);
  static const standard = Cubic(0.2, 0, 0, 1);
  static const accel = Cubic(0.3, 0, 0.8, 0.15);
  static const fill = Cubic(0.4, 0, 0.2, 1);
}

/// The intro's timeline in milliseconds (same table as the storyboard's anim.js).
abstract final class HallyIntroTiming {
  static const total = 3800;

  /// Where the join moment starts and stops: from the three faces to the cherries settling.
  static const joinFrom = 1000;
  static const joinTo = 2600;

  static const mom = (0, 520);
  static const dad = (160, 680);
  static const kid = (320, 840);
  static const morph = (1000, 1900);
  static const fill = (1100, 1800);
  static const stems = (1300, 1850);
  static const kidIn = (1200, 1700);
  static const leaf = (1500, 2000);
  static const swing = (1850, 2600);
  static const shine = (1900, 2150);
  static const logo = (2450, 3050);
  static const word = 2700;
}

double _seg(double t, (int, int) r) => ((t - r.$1) / (r.$2 - r.$1)).clamp(0.0, 1.0);
double _lerp(double a, double b, double x) => a + (b - a) * x;

final _stemLeft = Path()
  ..moveTo(50, 22)
  ..cubicTo(45, 34, 37, 47, 32, 60);
final _stemRight = Path()
  ..moveTo(50, 22)
  ..cubicTo(55, 34, 63, 47, 68, 60);
final _leafPath = Path()
  ..moveTo(50, 22)
  ..cubicTo(57, 10, 72, 8, 81, 13)
  ..cubicTo(74, 23, 60, 26, 50, 22)
  ..close();

Paint _stemPaint(Color c) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = 5.5
  ..strokeCap = StrokeCap.round;

/// Part of a path from its start, for stems that draw themselves.
Path _partial(Path p, double f) {
  if (f >= 1) return p;
  final out = Path();
  for (final m in p.computeMetrics()) {
    out.addPath(m.extractPath(0, m.length * f), Offset.zero);
  }
  return out;
}

void _shine(Canvas c, Offset centre, double r, double opacity) {
  c.save();
  c.translate(centre.dx - 6 * r / 15, centre.dy - 6 * r / 15);
  c.rotate(0.52);
  c.drawOval(Rect.fromCenter(center: Offset.zero, width: 8.4 * r / 15, height: 12 * r / 15),
      Paint()..color = Colors.white.withValues(alpha: 0.55 * opacity));
  c.restore();
}

/// The child in the intro: a round, emoji-like face with no hair and a little sprout on top (no gender cues).
void _paintKid(Canvas c) {
  c.drawRect(const Rect.fromLTWH(0, 0, 100, 100), Paint()..color = HallyColors.sagePastel);
  c.drawCircle(const Offset(50, 54), 34, Paint()..color = HallyIllustration.moodGood);
  c.drawPath(
      Path()
        ..moveTo(50, 21)
        ..cubicTo(49, 13, 54, 8, 61, 8)
        ..cubicTo(61, 15, 57, 20, 50, 21)
        ..close(),
      Paint()..color = HallyColors.leaf);
  c.drawPath(
      Path()
        ..moveTo(50, 21)
        ..cubicTo(50, 17, 48, 14, 45, 13),
      _stemPaint(HallyColors.sage)..strokeWidth = 2.4);
  final eye = Paint()..color = HallyIllustration.eye;
  c.drawCircle(const Offset(39, 52), 4, eye);
  c.drawCircle(const Offset(61, 52), 4, eye);
  final cheek = Paint()..color = HallyIllustration.cheek.withValues(alpha: 0.4);
  c.drawCircle(const Offset(32, 63), 5.5, cheek);
  c.drawCircle(const Offset(68, 63), 5.5, cheek);
  c.drawPath(
      Path()
        ..moveTo(41, 64)
        ..quadraticBezierTo(50, 73, 59, 64),
      _stemPaint(HallyIllustration.mouth)..strokeWidth = 3.2);
}

/// A face avatar (ring + clipped portrait) that can fill with cherry colour from the bottom like a liquid.
void _avatar(Canvas c,
    {required void Function(Canvas c) face,
    required Offset centre,
    required double r,
    required double ring,
    required Color ringColor,
    required double fill,
    required Color fillColor}) {
  if (r <= 0.1) return;
  final ri = math.max(0.0, r - ring);
  c.drawCircle(centre, r, Paint()..color = ringColor);
  c.save();
  c.clipPath(Path()..addOval(Rect.fromCircle(center: centre, radius: ri)));
  c.save();
  c.translate(centre.dx - ri, centre.dy - ri + fill * 6); // the face sinks a little as it is covered
  c.scale(2 * ri / 100);
  face(c);
  c.restore();
  if (fill > 0) {
    final lvl = centre.dy + ri - 2.2 * ri * fill;
    final wave = ri * 0.12 * (1 - fill);
    c.drawPath(
      Path()
        ..moveTo(centre.dx - ri - 2, lvl)
        ..quadraticBezierTo(centre.dx - ri / 2, lvl - wave, centre.dx, lvl)
        ..quadraticBezierTo(centre.dx + ri / 2, lvl + wave, centre.dx + ri + 2, lvl)
        ..lineTo(centre.dx + ri + 2, centre.dy + ri + 2)
        ..lineTo(centre.dx - ri - 2, centre.dy + ri + 2)
        ..close(),
      Paint()..color = fillColor,
    );
  }
  c.restore();
}

/// Damped pendulum (degrees) for the cherries once they hang from the joint.
double _swing(double t, int side) {
  final p = _seg(t, HallyIntroTiming.swing);
  if (p <= 0 || p >= 1) return 0;
  final u = p * (HallyIntroTiming.swing.$2 - HallyIntroTiming.swing.$1) / 1000;
  return side * 7 * math.exp(-5.2 * u) * math.sin(2 * math.pi * 2.6 * u);
}

/// Paints the mark at time [t] (ms) in the 100x100 space: faces → cherries and leaf → settled mark.
void _paintFamilyMark(Canvas c, double t, HallyMarkColors k, Color ring) {
  c.save();
  c.translate(0, -2);
  final m = _Ease.standard.transform(_seg(t, HallyIntroTiming.morph));
  final draw = _Ease.decel.transform(_seg(t, HallyIntroTiming.stems));
  final shine = _Ease.decel.transform(_seg(t, HallyIntroTiming.shine));
  final fill = _Ease.fill.transform(_seg(t, HallyIntroTiming.fill));

  for (final (face, side, range, stem) in [
    (HallyFace.mom, -1, HallyIntroTiming.mom, _stemLeft),
    (HallyFace.dadModern, 1, HallyIntroTiming.dad, _stemRight),
  ]) {
    final pin = _seg(t, range);
    if (pin <= 0) continue;
    final e = _Ease.decel.transform(pin);
    final opacity = (pin * 2.2).clamp(0.0, 1.0);
    // Starts higher and wider than the cherry, then travels down on a small arc into place.
    final x = _lerp(50.0 + side * 27, 50.0 + side * 19, m);
    final y = _lerp(56, 72, m) - math.sin(math.pi * m) * 5 + (1 - e) * 8;
    final r = _lerp(21, 15, m) * _lerp(0.4, 1, e);
    c.save();
    if (opacity < 1) c.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: opacity));
    c.translate(50, 22);
    c.rotate(_swing(t, side) * math.pi / 180);
    c.translate(-50, -22);
    if (draw > 0) c.drawPath(_partial(stem, draw), _stemPaint(k.stem));
    if (fill < 1) {
      _avatar(c,
          face: (c) => HallyFacePainter(face).paint(c, const Size.square(100)),
          centre: Offset(x, y),
          r: r,
          ring: _lerp(2.2, 0, (m * 1.4).clamp(0.0, 1.0)),
          ringColor: ring,
          fill: fill,
          fillColor: k.cherry);
    } else {
      c.drawCircle(Offset(x, y), r, Paint()..color = k.cherry);
    }
    if (shine > 0 && k.shine) _shine(c, Offset(x, y), r, shine);
    if (opacity < 1) c.restore();
    c.restore();
  }

  // The child tucks into the joint while its sprout opens into the leaf.
  final pl = _seg(t, HallyIntroTiming.leaf);
  if (pl > 0) {
    c.save();
    c.translate(50, 22);
    c.rotate(_lerp(-40, 0, _Ease.decel.transform(pl)) * math.pi / 180);
    final s = Curves.easeOutBack.transform(pl);
    c.scale(s);
    c.translate(-50, -22);
    c.drawPath(_leafPath, Paint()..color = k.leaf);
    c.restore();
  }
  final pk = _seg(t, HallyIntroTiming.kid);
  if (pk > 0) {
    final e = _Ease.decel.transform(pk);
    final mk = _Ease.accel.transform(_seg(t, HallyIntroTiming.kidIn));
    final r = _lerp(14, 0, mk) * _lerp(0.4, 1, e);
    if (r > 0.3) {
      final opacity = (pk * 2.2).clamp(0.0, 1.0);
      if (opacity < 1) c.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: opacity));
      _avatar(c,
          face: _paintKid,
          centre: Offset(50, _lerp(6, 22, mk) + (1 - e) * 8),
          r: r,
          ring: _lerp(1.6, 0, mk),
          ringColor: ring,
          fill: 0,
          fillColor: k.cherry);
      if (opacity < 1) c.restore();
    }
  }
  c.restore();
}

/// Paints the whole intro at [t] (ms) into a 320x320 stage scaled to the canvas.
class HallyIntroPainter extends CustomPainter {
  HallyIntroPainter({required this.t, required this.brightness, required this.ring, required this.ink, this.opacity = 1, this.swing});

  final double t;

  /// After the intro (see [HallyStartup]): the finished cherries sway on their stems at this loop phase (0..1).
  final double? swing;
  final Brightness brightness;
  final Color ring;
  final Color ink;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    final k = dark ? HallyMarkColors.onDark : HallyMarkColors.onLight;
    canvas.save();
    canvas.scale(size.width / 320);
    if (opacity < 1) canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: opacity));

    final pT = _Ease.standard.transform(_seg(t, HallyIntroTiming.logo));
    final markSize = _lerp(150, 104, pT);
    const cx = 160.0;
    final cy = 150 - 28 * pT;
    const tile = 120.0;
    final reveal = Path()..addOval(Rect.fromCircle(center: Offset(cx, cy - markSize * 0.28), radius: pT * tile * 0.95));

    void mark(HallyMarkColors colors) {
      canvas.save();
      canvas.translate(cx - markSize / 2, cy - markSize / 2);
      canvas.scale(markSize / 100);
      if (swing case final phase?) {
        _LoopPainter(phase: phase, colors: colors).paint(canvas, const Size.square(100));
      } else {
        _paintFamilyMark(canvas, t, colors, ring);
      }
      canvas.restore();
    }

    // The app icon's tile opens as a circle growing from the joint of the stems (a mask, not a fade).
    if (pT > 0) {
      final rect = Rect.fromCenter(center: Offset(cx, cy), width: tile, height: tile);
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(tile * 0.26));
      canvas.save();
      canvas.clipPath(reveal);
      canvas.drawRRect(
        rr.shift(const Offset(0, 9.6)),
        Paint()
          ..color = HallyColors.cherry.withValues(alpha: 0.16 * pT)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
      );
      canvas.drawRRect(
        rr,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment.topCenter,
            radius: 1.1,
            colors: [HallyGlow.blushTop, HallyGlow.blushMid, Colors.white],
            stops: [0, 0.4, 0.85],
          ).createShader(rect),
      );
      canvas.restore();
    }
    mark(k);
    // On the white tile the mark always wears its light colours, as [HallyLogo] does.
    if (dark && pT > 0) {
      canvas.save();
      canvas.clipPath(reveal);
      mark(HallyMarkColors.onLight);
      canvas.restore();
    }

    // "hally": letters rise one by one, 45 ms apart.
    const word = 'hally';
    const fontSize = 44.0;
    TextPainter letters(String s) => TextPainter(
          text: TextSpan(
            text: s,
            style: TextStyle(
                fontFamily: HallyFonts.wordmark, fontWeight: FontWeight.w800, fontSize: fontSize, height: 1, letterSpacing: -fontSize * 0.035, color: ink),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
    if (t > HallyIntroTiming.word) {
      final full = letters(word);
      final left = cx - full.width / 2;
      for (var i = 0; i < word.length; i++) {
        final start = HallyIntroTiming.word + i * 45;
        final p = _Ease.decel.transform(((t - start) / 420).clamp(0.0, 1.0));
        if (p <= 0) continue;
        final x = left + (i == 0 ? 0 : letters(word.substring(0, i)).width);
        final glyph = letters(word[i]);
        final baseline = glyph.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: p));
        glyph.paint(canvas, Offset(x, 262 + (1 - p) * 12 - baseline));
        canvas.restore();
      }
    }
    if (opacity < 1) canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(HallyIntroPainter old) =>
      old.t != t || old.swing != swing || old.brightness != brightness || old.ring != ring || old.ink != ink || old.opacity != opacity;
}

/// Plays the intro once and calls [onDone]. A tap skips it. With "reduce motion" on, only the finished logo
/// fades in. Draws no text, so it needs no strings.
class HallyLogoIntro extends StatefulWidget {
  const HallyLogoIntro({super.key, required this.onDone, this.from = 0, this.to = HallyIntroTiming.total, this.background = true});

  final VoidCallback onDone;

  /// The slice of the timeline to play (ms); the join moment plays only the middle.
  final int from;
  final int to;

  /// The welcome screen's blush glow behind the stage.
  final bool background;

  @override
  State<HallyLogoIntro> createState() => _HallyLogoIntroState();
}

class _HallyLogoIntroState extends State<HallyLogoIntro> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _reduced = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this)..addStatusListener((s) {
        if (s == AnimationStatus.completed) _finish();
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.value > 0) return;
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // Reduced motion: the last frame fades in (HallyMotion.medium), rests a moment, then moves on.
    _c.duration = _reduced
        ? HallyMotion.medium + const Duration(milliseconds: 700)
        : Duration(milliseconds: widget.to - widget.from + 300); // a short rest on the last frame
    _c.forward();
  }

  void _finish() {
    if (_done) return;
    _done = true;
    widget.onDone();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.brightness == Brightness.dark ? HallyColors.inkDark : HallyColors.ink;
    return GestureDetector(
      key: const Key('intro.skip'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        _c.stop();
        _finish();
      },
      child: Stack(
        children: [
          if (widget.background) const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 460, blush: true)),
          Center(
            child: LayoutBuilder(builder: (context, box) {
              final size = math.min(340.0, math.min(box.maxWidth, box.maxHeight) - 2 * HallySpace.lg).clamp(160.0, 340.0);
              return Semantics(
                label: 'Hally',
                image: true,
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (_, __) {
                    final ms = _c.duration!.inMilliseconds * _c.value;
                    final (t, opacity) = _reduced
                        ? (widget.to.toDouble(), (ms / HallyMotion.medium.inMilliseconds).clamp(0.0, 1.0))
                        : (math.min(widget.from + ms, widget.to.toDouble()), 1.0);
                    return CustomPaint(
                      key: const Key('intro.logo'),
                      size: Size.square(size),
                      painter: HallyIntroPainter(t: t, brightness: theme.brightness, ring: theme.colorScheme.surface, ink: ink, opacity: opacity),
                    );
                  },
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// "Ailemiz tamam": a second parent joined. The three faces become the cherries and the leaf and swing into
/// place (about 1.6 s), over the screen. Skipped entirely with "reduce motion" on.
Future<void> showFamilyJoinMoment(BuildContext context) async {
  if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
  await Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    transitionDuration: HallyMotion.medium,
    reverseTransitionDuration: HallyMotion.medium,
    pageBuilder: (context, _, __) => Scaffold(
      key: const Key('joinMoment'),
      body: HallyLogoIntro(
        from: HallyIntroTiming.joinFrom,
        to: HallyIntroTiming.joinTo,
        onDone: () => Navigator.of(context).pop(),
      ),
    ),
    transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
  ));
}

/// The waiting mark for short loads: the cherries sway gently on their stems. Static with "reduce motion" on.
class HallyCherrySwing extends StatefulWidget {
  const HallyCherrySwing({super.key, this.size = 44});

  final double size;

  @override
  State<HallyCherrySwing> createState() => _HallyCherrySwingState();
}

class _HallyCherrySwingState extends State<HallyCherrySwing> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => CustomPaint(
        key: const Key('loading.cherries'),
        size: Size.square(widget.size),
        painter: _LoopPainter(phase: _c.value, colors: dark ? HallyMarkColors.onDark : HallyMarkColors.onLight),
      ),
    );
  }
}

/// The waiting mark for longer work: both cherries fill with colour from the bottom, one after the other, then
/// empty and start again. Static (full) with "reduce motion" on.
class HallyCherryFill extends StatefulWidget {
  const HallyCherryFill({super.key, this.size = 96});

  final double size;

  @override
  State<HallyCherryFill> createState() => _HallyCherryFillState();
}

class _HallyCherryFillState extends State<HallyCherryFill> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduced) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => CustomPaint(
        key: const Key('loading.cherryFill'),
        size: Size.square(widget.size),
        painter: _LoopPainter(
          phase: _c.value,
          colors: b == Brightness.dark ? HallyMarkColors.onDark : HallyMarkColors.onLight,
          fill: true,
          empty: HallyColors.softOf(HallyColors.cherry, b),
          still: _reduced,
        ),
      ),
    );
  }
}

class _LoopPainter extends CustomPainter {
  _LoopPainter({required this.phase, required this.colors, this.fill = false, this.empty, this.still = false});

  final double phase;
  final HallyMarkColors colors;
  final bool fill;
  final Color? empty;
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100);
    canvas.translate(0, -2);
    final theta = 2 * math.pi * phase;
    for (final (side, stem) in [(-1, _stemLeft), (1, _stemRight)]) {
      final centre = Offset(50.0 + side * 19, 72);
      canvas.save();
      if (!fill) {
        // The right cherry follows the left one a beat later, like two cherries on a real stem.
        final angle = 6 * math.sin(theta - (side > 0 ? 0.7 : 0));
        canvas.translate(50, 22);
        canvas.rotate(angle * math.pi / 180);
        canvas.translate(-50, -22);
      }
      canvas.drawPath(stem, _stemPaint(colors.stem));
      if (fill) {
        // Rise over 60% of the loop (the right one 12% later), hold, then drain quickly.
        final p = still ? 1.0 : (phase - (side > 0 ? 0.12 : 0)).clamp(0.0, 1.0);
        final level = still ? 1.0 : (p < 0.6 ? _Ease.fill.transform(p / 0.6) : (p < 0.82 ? 1.0 : 1 - Curves.easeIn.transform((p - 0.82) / 0.18)));
        canvas.drawCircle(centre, 15, Paint()..color = empty!);
        canvas.save();
        canvas.clipPath(Path()..addOval(Rect.fromCircle(center: centre, radius: 15)));
        final lvl = centre.dy + 15 - 31 * level;
        final wave = 2.2 * math.sin(theta * 2 + side);
        canvas.drawPath(
          Path()
            ..moveTo(centre.dx - 17, lvl)
            ..quadraticBezierTo(centre.dx - 7.5, lvl - wave, centre.dx, lvl)
            ..quadraticBezierTo(centre.dx + 7.5, lvl + wave, centre.dx + 17, lvl)
            ..lineTo(centre.dx + 17, centre.dy + 17)
            ..lineTo(centre.dx - 17, centre.dy + 17)
            ..close(),
          Paint()..color = colors.cherry,
        );
        canvas.restore();
      } else {
        canvas.drawCircle(centre, 15, Paint()..color = colors.cherry);
      }
      if (colors.shine) _shine(canvas, centre, 15, 1);
      canvas.restore();
    }
    canvas.drawPath(_leafPath, Paint()..color = colors.leaf);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LoopPainter old) => old.phase != phase || old.colors != colors || old.still != still;
}

/// The opening screen after the logo intro while the session is still loading: the intro's last frame (app tile and
/// wordmark over the blush glow), its cherries now swaying on their stems. Static with "reduce motion" on.
class HallyStartup extends StatefulWidget {
  const HallyStartup({super.key});

  @override
  State<HallyStartup> createState() => _HallyStartupState();
}

class _HallyStartupState extends State<HallyStartup> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = theme.brightness == Brightness.dark ? HallyColors.inkDark : HallyColors.ink;
    // Same stage, glow and size as [HallyLogoIntro], so its last frame hands over without a jump.
    return Stack(
      children: [
        const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 460, blush: true)),
        Center(
          child: LayoutBuilder(builder: (context, box) {
            final size = math.min(340.0, math.min(box.maxWidth, box.maxHeight) - 2 * HallySpace.lg).clamp(160.0, 340.0);
            return Semantics(
              label: 'Hally',
              image: true,
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, __) => CustomPaint(
                  key: const Key('startup.logo'),
                  size: Size.square(size),
                  painter: HallyIntroPainter(
                    t: HallyIntroTiming.total.toDouble(),
                    swing: _c.value,
                    brightness: theme.brightness,
                    ring: theme.colorScheme.surface,
                    ink: ink,
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}
