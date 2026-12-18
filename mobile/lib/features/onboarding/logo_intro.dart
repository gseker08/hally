import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/design/brand.dart';
import '../../core/design/faces.dart';
import '../../core/design/glow.dart';
import '../../core/design/tokens.dart';

const _introSeenKey = 'hally.logo_intro.seen';

/// Shows the brand animation once on this device, before the welcome screen.
class LogoIntroGate extends StatefulWidget {
  const LogoIntroGate({super.key, required this.child});

  final Widget child;

  @override
  State<LogoIntroGate> createState() => _LogoIntroGateState();
}

class _LogoIntroGateState extends State<LogoIntroGate> {
  static const _storage = FlutterSecureStorage();
  bool? _showIntro;

  @override
  void initState() {
    super.initState();
    _readFlag();
  }

  Future<void> _readFlag() async {
    bool show = true;
    try {
      show = (await _storage.read(key: _introSeenKey)) != 'true';
    } catch (_) {
      // A storage failure must never block the welcome flow.
    }
    if (mounted) setState(() => _showIntro = show);
  }

  Future<void> _finish() async {
    try {
      await _storage.write(key: _introSeenKey, value: 'true');
    } catch (_) {
      // The intro can still finish if secure storage is temporarily unavailable.
    }
    if (mounted) setState(() => _showIntro = false);
  }

  @override
  Widget build(BuildContext context) {
    final show = _showIntro;
    if (show == null) return const Scaffold(body: SizedBox.expand());
    if (!show) return widget.child;
    return LogoIntro(key: const Key('intro.logo'), onFinished: _finish);
  }
}

/// A 3.5-second, fully native Flutter logo reveal. Tapping anywhere skips it.
class LogoIntro extends StatefulWidget {
  const LogoIntro({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<LogoIntro> createState() => _LogoIntroState();
}

class _LogoIntroState extends State<LogoIntro> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3500),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && !_finished) _finish();
    });
  bool _finished = false;

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinished();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 0.72;
        _finishReducedMotion();
      } else {
        _controller.forward();
      }
    });
  }

  Future<void> _finishReducedMotion() async {
    await Future<void>.delayed(HallyMotion.medium);
    if (mounted) _finish();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final textColor = dark ? HallyColors.inkDark : HallyColors.ink;
    return GestureDetector(
      key: const Key('intro.skip'),
      behavior: HitTestBehavior.opaque,
      onTap: _finish,
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 460, blush: true)),
            Center(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  final t = _controller.value;
                  final reduced = MediaQuery.disableAnimationsOf(context);
                  final familyOpacity = reduced ? 0.0 : _fade(t, 0.0, 0.68);
                  final markOpacity = reduced ? 1.0 : _fade(t, 0.43, 0.64);
                  final tileProgress = reduced ? 1.0 : _curve(t, 0.67, 0.84);
                  final wordProgress = reduced ? 1.0 : _curve(t, 0.74, 0.89);
                  final markSize = reduced ? 94.0 : 94 + 0.0 * tileProgress;
                  return SizedBox(
                    width: 280,
                    height: 300,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        if (!reduced) ...[
                          Positioned(
                            left: 22,
                            top: 76,
                            child: Opacity(
                              opacity: familyOpacity,
                              child: Transform.translate(
                                offset: Offset(lerpDouble(0, 52, _curve(t, 0.37, 0.59)), 0),
                                child: Transform.scale(
                                  scale: _pop(t, 0.0, 0.16) * (1 - _curve(t, 0.38, 0.61) * 0.82),
                                  child: const HallyFaceAvatar(face: HallyFace.mom, size: 78),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 22,
                            top: 76,
                            child: Opacity(
                              opacity: _fade(t, 0.10, 0.72),
                              child: Transform.translate(
                                offset: Offset(lerpDouble(0, -52, _curve(t, 0.38, 0.60)), 0),
                                child: Transform.scale(
                                  scale: _pop(t, 0.10, 0.26) * (1 - _curve(t, 0.39, 0.62) * 0.82),
                                  child: const HallyFaceAvatar(face: HallyFace.dad, size: 78),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 4,
                            child: Opacity(
                              opacity: _fade(t, 0.20, 0.72),
                              child: Transform.scale(
                                scale: _pop(t, 0.20, 0.34) * (1 - _curve(t, 0.42, 0.63) * 0.82),
                                child: const _SproutChild(size: 58),
                              ),
                            ),
                          ),
                          // The stems draw down from the shared roof point as the family moves into the mark.
                          Positioned(
                            top: 34,
                            child: Opacity(
                              key: const Key('intro.transformation'),
                              opacity: _fade(t, 0.38, 0.62),
                              child: SizedBox(
                                width: 176,
                                height: 130,
                                child: CustomPaint(painter: _StemRevealPainter(_curve(t, 0.38, 0.62))),
                              ),
                            ),
                          ),
                        ],
                        Positioned(
                          top: lerpDouble(98, 42, tileProgress),
                          child: Opacity(
                            opacity: markOpacity,
                            child: Transform.scale(
                              scale: reduced ? 1 : lerpDouble(0.68, 0.84, tileProgress),
                              child: Container(
                                width: markSize,
                                height: markSize,
                                decoration: BoxDecoration(
                                  gradient: const RadialGradient(
                                    center: Alignment.topCenter,
                                    radius: 1.1,
                                    colors: [HallyGlow.blushTop, HallyGlow.blushMid, Colors.white],
                                    stops: [0, 0.4, 0.85],
                                  ),
                                  borderRadius: BorderRadius.circular(markSize * 0.26),
                                  boxShadow: [BoxShadow(color: HallyColors.cherry.withValues(alpha: 0.16), blurRadius: 28, offset: const Offset(0, 8))],
                                ),
                                child: Center(
                                  child: HallyMark(
                                    size: markSize * 0.86,
                                    colors: HallyMarkColors.onLight,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 160,
                          child: Opacity(
                            opacity: wordProgress,
                            child: Transform.translate(
                              offset: Offset(0, lerpDouble(14, 0, wordProgress)),
                              child: Text(
                                'hally',
                                style: TextStyle(
                                  fontFamily: HallyFonts.wordmark,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 48,
                                  height: 1,
                                  letterSpacing: -1.7,
                                  color: textColor,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

double _curve(double t, double begin, double end) =>
    Curves.easeOutCubic.transform(((t - begin) / (end - begin)).clamp(0.0, 1.0));

double _fade(double t, double begin, double end) =>
    Curves.easeInOut.transform(((t - begin) / (end - begin)).clamp(0.0, 1.0)) *
    (1 - Curves.easeInOut.transform(((t - end) / (1 - end)).clamp(0.0, 1.0)));

double _pop(double t, double begin, double end) {
  final p = ((t - begin) / (end - begin)).clamp(0.0, 1.0);
  return Curves.elasticOut.transform(p).clamp(0.0, 1.12);
}

double lerpDouble(num a, num b, double t) => a + (b - a) * t;

class _SproutChild extends StatelessWidget {
  const _SproutChild({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _SproutChildPainter()),
      );
}

class _SproutChildPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 60;
    canvas.save();
    canvas.scale(s);
    canvas.drawCircle(const Offset(30, 34), 23, Paint()..color = HallyIllustration.moodGood);
    final eye = Paint()..color = HallyIllustration.eye;
    canvas.drawCircle(const Offset(22, 32), 2, eye);
    canvas.drawCircle(const Offset(38, 32), 2, eye);
    final cheek = Paint()..color = HallyIllustration.cheek.withValues(alpha: 0.45);
    canvas.drawCircle(const Offset(17, 39), 3, cheek);
    canvas.drawCircle(const Offset(43, 39), 3, cheek);
    canvas.drawPath(
      Path()..moveTo(24, 41)..quadraticBezierTo(30, 48, 36, 41),
      Paint()..color = HallyIllustration.mouth..style = PaintingStyle.stroke..strokeWidth = 2..strokeCap = StrokeCap.round,
    );
    final stem = Paint()..color = HallyIllustration.stem..style = PaintingStyle.stroke..strokeWidth = 2.6..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(30, 13), const Offset(30, 5), stem);
    canvas.drawPath(
      Path()..moveTo(30, 7)..cubicTo(18, -1, 11, 3, 12, 11)..cubicTo(20, 13, 27, 11, 30, 7)..close(),
      Paint()..color = HallyIllustration.leaf,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _StemRevealPainter extends CustomPainter {
  _StemRevealPainter(this.progress);
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = HallyColors.cherryStem
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.5
      ..strokeCap = StrokeCap.round;
    final left = Path()..moveTo(size.width / 2, 0)..cubicTo(size.width * .43, size.height * .28, size.width * .30, size.height * .58, size.width * .25, size.height * progress);
    final right = Path()..moveTo(size.width / 2, 0)..cubicTo(size.width * .57, size.height * .28, size.width * .70, size.height * .58, size.width * .75, size.height * progress);
    canvas.drawPath(left, paint);
    canvas.drawPath(right, paint);
  }

  @override
  bool shouldRepaint(_StemRevealPainter old) => old.progress != progress;
}
