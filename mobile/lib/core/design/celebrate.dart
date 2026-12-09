import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'brand.dart';
import 'tokens.dart';

/// Small "done" moments: a soft burst when something is ticked off and cherries that fly into the child's jar.
/// All of it runs in the root overlay so the row underneath can refresh or disappear while it plays, and it is
/// skipped when the phone asks for reduced motion.

bool _reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// Centre of [context]'s render box in global coordinates (null when it is not laid out).
Offset? centerOf(BuildContext? context) {
  final box = context?.findRenderObject();
  if (box is! RenderBox || !box.hasSize || !box.attached) return null;
  return box.localToGlobal(box.size.center(Offset.zero));
}

/// Plays [builder] once in the root overlay; false when nothing could play (reduced motion, no overlay).
bool _play(BuildContext context, Duration duration, Widget Function(Animation<double> t) builder) {
  if (_reduced(context)) return false;
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return false;
  final controller = AnimationController(vsync: overlay, duration: duration);
  late final OverlayEntry entry;
  entry = OverlayEntry(builder: (_) => IgnorePointer(child: builder(controller)));
  overlay.insert(entry);
  controller.forward().whenComplete(() {
    entry.remove();
    controller.dispose();
  });
  return true;
}

/// A ring and a few leaves and dots that spring out of [center] and fade (about 0.7 s).
void showDoneBurst(BuildContext context, {required Offset center, Color? color}) {
  final b = Theme.of(context).brightness;
  final colors = [
    HallyColors.accent(color ?? HallyColors.mint, b),
    HallyColors.accent(HallyColors.cherry, b),
    HallyColors.accent(HallyColors.butter, b),
  ];
  _play(context, const Duration(milliseconds: 700), (t) => _Burst(t: t, center: center, colors: colors));
}

class _Burst extends AnimatedWidget {
  const _Burst({required Animation<double> t, required this.center, required this.colors}) : super(listenable: t);

  final Offset center;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final v = (listenable as Animation<double>).value;
    final out = Curves.easeOutCubic.transform(v);
    final fade = 1 - Curves.easeIn.transform(v);
    return Stack(children: [
      // Ring
      Positioned(
        left: center.dx - 14 - out * 16,
        top: center.dy - 14 - out * 16,
        child: Opacity(
          opacity: fade * 0.7,
          child: Container(
            width: 28 + out * 32,
            height: 28 + out * 32,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: colors[0], width: 2.5 * (1 - v) + 0.5)),
          ),
        ),
      ),
      for (var i = 0; i < 8; i++)
        () {
          final a = i * math.pi / 4 + math.pi / 8;
          final d = 18 + out * (i.isEven ? 30 : 22);
          final p = center + Offset(math.cos(a), math.sin(a)) * d;
          final s = i.isEven ? 7.0 : 5.0;
          return Positioned(
            left: p.dx - s / 2,
            top: p.dy - s / 2,
            child: Opacity(
              opacity: fade,
              child: Transform.rotate(
                angle: a,
                child: Container(
                  width: i % 4 == 0 ? s * 1.6 : s,
                  height: s,
                  decoration: BoxDecoration(color: colors[i % 3], borderRadius: BorderRadius.circular(s)),
                ),
              ),
            ),
          );
        }(),
    ]);
  }
}

/// Cherries that hop out of [from] and fly along an arc into [to] (the child's cherry counter), one after another.
/// [onArrive] runs as each one lands, so the counter can bump; at most six fly even for bigger rewards.
void flyCherries(BuildContext context, {required Offset from, required Offset to, int count = 1, VoidCallback? onArrive}) {
  final n = count.clamp(1, 6);
  const each = 0.55; // share of the whole timeline one cherry needs
  final landed = List.filled(n, false);
  final played = _play(context, Duration(milliseconds: 700 + 110 * n), (t) {
    return AnimatedBuilder(
      animation: t,
      builder: (_, __) {
        final start = 1 - each;
        return Stack(children: [
          for (var i = 0; i < n; i++)
            () {
              final delay = n == 1 ? 0.0 : start * i / (n - 1);
              final local = ((t.value - delay) / each).clamp(0.0, 1.0);
              if (local >= 1 && !landed[i]) {
                landed[i] = true;
                WidgetsBinding.instance.addPostFrameCallback((_) => onArrive?.call());
              }
              if (local <= 0 || local >= 1) return const SizedBox.shrink();
              final k = Curves.easeInOutCubic.transform(local);
              // Quadratic arc: up and sideways first, then down into the counter.
              final spread = (i - (n - 1) / 2) * 14;
              final control = Offset((from.dx + to.dx) / 2 + spread, math.min(from.dy, to.dy) - 120);
              final p = Offset(
                (1 - k) * (1 - k) * from.dx + 2 * (1 - k) * k * control.dx + k * k * to.dx,
                (1 - k) * (1 - k) * from.dy + 2 * (1 - k) * k * control.dy + k * k * to.dy,
              );
              final pop = local < 0.2 ? Curves.easeOutBack.transform(local / 0.2) : 1.0;
              final size = 34 * pop * (1 - 0.3 * k);
              return Positioned(
                left: p.dx - size / 2,
                top: p.dy - size / 2,
                child: Transform.rotate(angle: (1 - k) * (i.isEven ? -0.5 : 0.5), child: CherryIcon(size: size)),
              );
            }(),
        ]);
      },
    );
  });
  if (!played) {
    for (var i = 0; i < n; i++) {
      onArrive?.call();
    }
  }
}

/// Wraps a counter so it gives a little bounce whenever [value] grows (cherries landing, a streak day).
class HallyBump extends StatefulWidget {
  const HallyBump({super.key, required this.value, required this.child});

  final int value;
  final Widget child;

  @override
  State<HallyBump> createState() => HallyBumpState();
}

class HallyBumpState extends State<HallyBump> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));

  /// Bounce now (used when a flying cherry lands before the new total arrives).
  void bump() {
    if (!mounted || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) return;
    _c.forward(from: 0);
  }

  @override
  void didUpdateWidget(HallyBump oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value > oldWidget.value) bump();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) => Transform.scale(scale: 1 + 0.22 * math.sin(_c.value * math.pi), child: child),
        child: widget.child,
      );
}

/// Confetti falling over the whole screen once (about 2.4 s): the weekly celebration opened from its notification.
/// Skipped with reduced motion; returns false then.
bool showConfetti(BuildContext context) {
  final b = Theme.of(context).brightness;
  final colors = [
    for (final c in [HallyColors.cherry, HallyColors.sage, HallyColors.butter, HallyColors.lavender, HallyColors.apricot]) HallyColors.accent(c, b),
  ];
  final r = math.Random();
  final pieces = [
    for (var i = 0; i < 48; i++)
      (x: r.nextDouble(), delay: r.nextDouble() * 0.35, spin: (r.nextDouble() - 0.5) * 8, drift: (r.nextDouble() - 0.5) * 0.12, color: colors[i % colors.length], wide: r.nextBool()),
  ];
  return _play(context, const Duration(milliseconds: 2400), (t) => _Confetti(t: t, pieces: pieces));
}

class _Confetti extends AnimatedWidget {
  const _Confetti({required Animation<double> t, required this.pieces}) : super(listenable: t);

  final List<({double x, double delay, double spin, double drift, Color color, bool wide})> pieces;

  @override
  Widget build(BuildContext context) {
    final v = (listenable as Animation<double>).value;
    final size = MediaQuery.sizeOf(context);
    return Stack(children: [
      for (final p in pieces)
        () {
          final local = ((v - p.delay) / (1 - p.delay)).clamp(0.0, 1.0);
          final y = -20 + Curves.easeIn.transform(local) * (size.height + 40);
          final x = (p.x + p.drift * local) * size.width;
          return Positioned(
            left: x,
            top: y,
            child: Opacity(
              opacity: local == 0 ? 0 : (1 - Curves.easeIn.transform(local) * 0.6),
              child: Transform.rotate(
                angle: p.spin * local,
                child: Container(
                  width: p.wide ? 12 : 7,
                  height: p.wide ? 5 : 7,
                  decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ),
          );
        }(),
    ]);
  }
}
