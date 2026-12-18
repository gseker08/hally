import 'package:flutter/material.dart';

import 'tokens.dart';

/// Hally's drawn people and the cherry mascot ("Sıcak ışık", 2026-12). Flat, friendly shapes drawn in code (no
/// image assets, no photos of real people), in the palette's pastels. People are drawn in a 100x100 design space;
/// the mascot in 60x60.

/// Illustration-only colours: skin and hair tones and the line colour of the faces. UI colours stay in [HallyColors].
abstract final class HallyIllustration {
  static const skinLight = Color(0xFFF6D3B8);
  static const skinWarm = Color(0xFFF2C7A5);
  static const skinTan = Color(0xFFE5AE88);
  static const skinDeep = Color(0xFFC98B62);

  static const hairDark = Color(0xFF2F2522);
  static const hairBrown = Color(0xFF4A2E25);
  static const hairChestnut = Color(0xFF6B3F2A);
  static const hairHoney = Color(0xFFB9824E);
  static const hairGrey = Color(0xFFC9C3C0);
  static const hairSilver = Color(0xFFD5D0CC);

  static const eye = Color(0xFF2E2725);
  static const mouth = Color(0xFF7A3A3A);
  static const cheek = Color(0xFFE58C8C);
  static const frame = Color(0xFF4A3B36);

  /// The mascot's face lines, its open mouth and cheeks; [cherryLight] is the right-hand cherry.
  static const mascotLine = Color(0xFF5A2230);
  static const mascotMouth = Color(0xFF7A2B3C);
  static const mascotCheek = Color(0xFFF4A7B5);
  static const cherryLight = Color(0xFFC0647B);
  static const stem = Color(0xFF5F7F5A);
  static const leaf = Color(0xFF8FAE86);

  /// Mood faces: sunny, pale and peach.
  static const moodGood = Color(0xFFF4D36F);
  static const moodOkay = Color(0xFFF0E1A2);
  static const moodUnwell = Color(0xFFF2BE98);
}

enum HallyHair { long, bob, bun, pigtails, kid, short, bald }

/// One drawn person.
@immutable
class HallyFace {
  const HallyFace({
    required this.background,
    required this.skin,
    required this.hair,
    required this.shirt,
    required this.style,
    this.beard = false,
    this.glasses = false,
  });

  final Color background;
  final Color skin;
  final Color hair;
  final Color shirt;
  final HallyHair style;
  final bool beard;
  final bool glasses;

  bool get _round => style == HallyHair.kid || style == HallyHair.pigtails;

  // A small cast for the welcome flow and examples. Real family members get their own face in a later step.
  static const mom = HallyFace(
      background: HallyColors.powderPastel,
      skin: HallyIllustration.skinWarm,
      hair: HallyIllustration.hairBrown,
      shirt: HallyColors.cherry,
      style: HallyHair.long);
  static const dad = HallyFace(
      background: HallyColors.mistPastel,
      skin: HallyIllustration.skinTan,
      hair: HallyIllustration.hairDark,
      shirt: HallyColors.mist,
      style: HallyHair.short,
      beard: true);
  static const girl = HallyFace(
      background: HallyColors.peachPastel,
      skin: HallyIllustration.skinLight,
      hair: HallyIllustration.hairChestnut,
      shirt: HallyColors.peach,
      style: HallyHair.pigtails);
  static const boy = HallyFace(
      background: HallyColors.sagePastel,
      skin: HallyIllustration.skinWarm,
      hair: HallyIllustration.hairDark,
      shirt: HallyColors.sage,
      style: HallyHair.kid);
  static const grandma = HallyFace(
      background: HallyColors.lavenderPastel,
      skin: HallyIllustration.skinLight,
      hair: HallyIllustration.hairGrey,
      shirt: HallyColors.lavender,
      style: HallyHair.bun,
      glasses: true);
  static const grandpa = HallyFace(
      background: HallyColors.butterPastel,
      skin: HallyIllustration.skinTan,
      hair: HallyIllustration.hairSilver,
      shirt: HallyColors.butter,
      style: HallyHair.bald,
      glasses: true);
  static const carer = HallyFace(
      background: HallyColors.mistPastel,
      skin: HallyIllustration.skinDeep,
      hair: HallyIllustration.hairDark,
      shirt: HallyColors.inkMuted,
      style: HallyHair.bob);
}

/// "Profil görünümü": the eight drawings and six backgrounds a person can pick, stored on the server as
/// "drawing:background" (e.g. "womanBob:sage"; the server checks the same names).
abstract final class HallyLooks {
  static const drawings = ['woman', 'womanBob', 'man', 'manShort', 'girl', 'boy', 'grandma', 'grandpa'];
  static const backgrounds = ['powder', 'peach', 'butter', 'sage', 'mist', 'lavender'];

  static const _bg = {
    'powder': HallyColors.powderPastel,
    'peach': HallyColors.peachPastel,
    'butter': HallyColors.butterPastel,
    'sage': HallyColors.sagePastel,
    'mist': HallyColors.mistPastel,
    'lavender': HallyColors.lavenderPastel,
  };

  /// The strong colour of each background, for the shirt and the picker's swatches.
  static const accent = {
    'powder': HallyColors.powder,
    'peach': HallyColors.peach,
    'butter': HallyColors.butter,
    'sage': HallyColors.sage,
    'mist': HallyColors.mist,
    'lavender': HallyColors.lavender,
  };

  static HallyFace _drawing(String d) => switch (d) {
        'woman' => HallyFace.mom,
        'womanBob' => HallyFace.carer,
        'man' => HallyFace.dad,
        'manShort' => const HallyFace(
            background: HallyColors.sagePastel, skin: HallyIllustration.skinWarm, hair: HallyIllustration.hairChestnut, shirt: HallyColors.sage, style: HallyHair.short),
        'girl' => HallyFace.girl,
        'boy' => HallyFace.boy,
        'grandma' => HallyFace.grandma,
        _ => HallyFace.grandpa,
      };

  /// The drawing for a stored look, or null when there is none (or it is from a newer app version).
  static HallyFace? face(String? look) {
    if (look == null) return null;
    final parts = look.split(':');
    if (parts.length != 2 || !drawings.contains(parts[0]) || !_bg.containsKey(parts[1])) return null;
    return of(parts[0], parts[1]);
  }

  static HallyFace of(String drawing, String background) {
    final f = _drawing(drawing);
    return HallyFace(
      background: _bg[background]!,
      skin: f.skin,
      hair: f.hair,
      shirt: accent[background]!,
      style: f.style,
      beard: f.beard,
      glasses: f.glasses,
    );
  }

  static String encode(String drawing, String background) => '$drawing:$background';

  /// Looks known in the signed-in family, by display name (adults) and first name (children, relatives). Lets the many
  /// places that only know a name ([HallyAvatar] in chats, calls, approvals…) draw the person's chosen look. Filled when
  /// the family loads.
  static final byName = ValueNotifier<Map<String, String>>(const {});
}

/// A drawn person in a circle, with a white ring and a soft lift (like the photo avatars).
class HallyFaceAvatar extends StatelessWidget {
  const HallyFaceAvatar({super.key, required this.face, this.size = 48, this.ring = true});

  final HallyFace face;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ringWidth = ring ? (size / 28).clamp(2.0, 4.0) : 0.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.colorScheme.surface,
        boxShadow: ring ? HallyShadows.lift(theme.brightness) : null,
      ),
      padding: EdgeInsets.all(ringWidth),
      child: ClipOval(child: CustomPaint(painter: HallyFacePainter(face), size: Size.square(size))),
    );
  }
}

/// A tall rounded "capsule" portrait (family screens): the person stands at the bottom, pastel sky above.
class HallyFaceCapsule extends StatelessWidget {
  const HallyFaceCapsule({super.key, required this.face, required this.width, required this.height, this.child});

  final HallyFace face;
  final double width;
  final double height;

  /// Drawn over the portrait (labels, status chips).
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(width / 2),
        color: theme.colorScheme.surface,
        boxShadow: HallyShadows.lift(theme.brightness),
      ),
      padding: const EdgeInsets.all(3),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(width / 2),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: HallyFacePainter(face, viewTop: -34, viewHeight: 136)),
            if (child != null) child!,
          ],
        ),
      ),
    );
  }
}

/// Paints a [HallyFace]. The 100-unit design space is scaled to cover the box (like SVG "slice"), anchored at the
/// bottom so the shoulders always touch the edge; [viewTop]/[viewHeight] show more sky above the head.
class HallyFacePainter extends CustomPainter {
  HallyFacePainter(this.face, {this.viewTop = 0, this.viewHeight = 100});

  final HallyFace face;
  final double viewTop;
  final double viewHeight;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = face.background);
    final k = size.width / 100 > size.height / viewHeight ? size.width / 100 : size.height / viewHeight;
    canvas.save();
    // Centre horizontally, anchor the bottom of the view at the bottom of the box.
    canvas.translate((size.width - 100 * k) / 2, size.height - (viewTop + viewHeight) * k);
    canvas.scale(k);
    _draw(canvas);
    canvas.restore();
  }

  void _draw(Canvas c) {
    final f = face;
    final hair = Paint()..color = f.hair;
    final skin = Paint()..color = f.skin;

    // Hair behind the head.
    switch (f.style) {
      case HallyHair.long:
        c.drawPath(
            Path()
              ..moveTo(28, 46)
              ..cubicTo(26, 24, 40, 16, 50, 16)
              ..cubicTo(62, 16, 74, 24, 72, 46)
              ..lineTo(75, 80)
              ..cubicTo(66, 85, 34, 85, 25, 80)
              ..close(),
            hair);
      case HallyHair.bob:
        c.drawPath(
            Path()
              ..moveTo(27, 48)
              ..cubicTo(25, 25, 39, 17, 50, 17)
              ..cubicTo(62, 17, 75, 25, 73, 48)
              ..lineTo(73, 62)
              ..cubicTo(66, 64, 34, 64, 27, 62)
              ..close(),
            hair);
      case HallyHair.bun:
        c.drawCircle(const Offset(50, 15), 9, hair);
      case HallyHair.pigtails:
        c.drawCircle(const Offset(25, 50), 8, hair);
        c.drawCircle(const Offset(75, 50), 8, hair);
      default:
    }

    // Shoulders run down past the box so tall portraits stay filled.
    c.drawPath(
        Path()
          ..moveTo(16, 101)
          ..cubicTo(18, 80, 33, 71, 50, 71)
          ..cubicTo(67, 71, 82, 80, 84, 101)
          ..lineTo(84, 300)
          ..lineTo(16, 300)
          ..close(),
        Paint()..color = f.shirt);
    c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(44, 58, 12, 15), const Radius.circular(5)), skin);
    c.drawOval(
        f._round
            ? Rect.fromCenter(center: const Offset(50, 46), width: 40, height: 40)
            : Rect.fromCenter(center: const Offset(50, 44), width: 39, height: 44),
        skin);

    // Hair in front.
    final front = Path();
    switch (f.style) {
      case HallyHair.long:
        front
          ..moveTo(30, 44)
          ..cubicTo(30, 26, 40, 19, 51, 19)
          ..cubicTo(62, 19, 71, 27, 70, 44)
          ..cubicTo(64, 33, 55, 29, 46, 31)
          ..cubicTo(39, 33, 34, 38, 30, 44);
      case HallyHair.bob:
        front
          ..moveTo(30, 44)
          ..cubicTo(30, 26, 40, 19, 51, 19)
          ..cubicTo(62, 19, 71, 27, 70, 44)
          ..cubicTo(62, 36, 50, 34, 30, 44);
      case HallyHair.bun:
        front
          ..moveTo(30, 43)
          ..cubicTo(29, 25, 40, 20, 50, 20)
          ..cubicTo(61, 20, 71, 25, 70, 43)
          ..cubicTo(66, 33, 58, 29, 50, 29)
          ..cubicTo(42, 29, 34, 33, 30, 43);
      case HallyHair.pigtails:
        front
          ..moveTo(30, 44)
          ..cubicTo(30, 26, 40, 20, 51, 20)
          ..cubicTo(62, 20, 71, 27, 70, 44)
          ..cubicTo(63, 34, 56, 30, 50, 31)
          ..cubicTo(43, 30, 35, 36, 30, 44);
      case HallyHair.kid:
        front
          ..moveTo(30, 42)
          ..cubicTo(29, 25, 40, 19, 51, 19)
          ..cubicTo(63, 19, 71, 26, 70, 42)
          ..cubicTo(67, 35, 62, 32, 57, 33)
          ..cubicTo(52, 29, 44, 30, 38, 35)
          ..cubicTo(35, 36, 32, 39, 30, 42);
      case HallyHair.short:
        front
          ..moveTo(30, 42)
          ..cubicTo(29, 24, 40, 18, 51, 18)
          ..cubicTo(63, 18, 71, 26, 70, 42)
          ..cubicTo(66, 32, 58, 28, 50, 29)
          ..cubicTo(42, 30, 35, 34, 30, 42);
      case HallyHair.bald:
        c.drawOval(Rect.fromCenter(center: const Offset(31, 43), width: 8, height: 16), hair);
        c.drawOval(Rect.fromCenter(center: const Offset(69, 43), width: 8, height: 16), hair);
    }
    front.close();
    c.drawPath(front, hair);

    if (f.beard) {
      c.drawPath(
          Path()
            ..moveTo(31, 47)
            ..cubicTo(32, 63, 42, 69, 50, 69)
            ..cubicTo(58, 69, 68, 63, 69, 47)
            ..cubicTo(65, 56, 59, 59, 50, 59)
            ..cubicTo(41, 59, 35, 56, 31, 47)
            ..close(),
          hair);
    }

    final by = f._round ? 2.0 : 0.0;
    final eye = Paint()..color = HallyIllustration.eye;
    c.drawCircle(Offset(42, 46 + by), 2.3, eye);
    c.drawCircle(Offset(58, 46 + by), 2.3, eye);
    final cheek = Paint()..color = HallyIllustration.cheek.withValues(alpha: 0.38);
    c.drawCircle(Offset(36.5, 53 + by), 3.6, cheek);
    c.drawCircle(Offset(63.5, 53 + by), 3.6, cheek);
    c.drawPath(
        Path()
          ..moveTo(44.5, 54 + by)
          ..quadraticBezierTo(50, 59 + by, 55.5, 54 + by),
        Paint()
          ..color = HallyIllustration.mouth
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round);
    if (f.glasses) {
      final frame = Paint()
        ..color = HallyIllustration.frame
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      c.drawCircle(const Offset(42, 46), 6, frame);
      c.drawCircle(const Offset(58, 46), 6, frame);
      c.drawLine(const Offset(48, 46), const Offset(52, 46), frame);
    }
  }

  @override
  bool shouldRepaint(HallyFacePainter old) =>
      old.face != face || old.viewTop != viewTop || old.viewHeight != viewHeight;
}

enum HallyMascotMood { happy, sleepy, joyful }

/// The two cherries with faces: Hally's character for welcome, empty states and celebrations. Never part of the
/// logo, which stays the plain cherry mark.
class HallyMascot extends StatelessWidget {
  const HallyMascot({super.key, this.size = 120, this.mood = HallyMascotMood.happy});

  final double size;
  final HallyMascotMood mood;

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: size, child: CustomPaint(painter: _MascotPainter(mood)));
}

class _MascotPainter extends CustomPainter {
  _MascotPainter(this.mood);

  final HallyMascotMood mood;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 60);
    final stem = Paint()
      ..color = HallyIllustration.stem
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
        Path()
          ..moveTo(31, 6)
          ..cubicTo(28, 18, 21, 26, 18, 35),
        stem);
    canvas.drawPath(
        Path()
          ..moveTo(31, 6)
          ..cubicTo(34, 16, 39, 24, 42, 32),
        stem);
    canvas.drawPath(
        Path()
          ..moveTo(31, 6)
          ..cubicTo(38, 1, 47, 3, 50, 10)
          ..cubicTo(42, 12, 36, 11, 31, 6)
          ..close(),
        Paint()..color = HallyIllustration.leaf);
    canvas.drawCircle(const Offset(18, 42), 12, Paint()..color = HallyColors.cherry);
    canvas.drawCircle(const Offset(42, 39), 11, Paint()..color = HallyIllustration.cherryLight);
    final shine = Paint()..color = Colors.white.withValues(alpha: 0.5);
    canvas.drawCircle(const Offset(13.5, 37), 3, shine);
    canvas.drawCircle(const Offset(38, 34.5), 2.6, shine);
    _face(canvas, 19, 43);
    _face(canvas, 42.5, 40);
    canvas.restore();
  }

  void _face(Canvas c, double x, double y) {
    final line = Paint()
      ..color = HallyIllustration.mascotLine
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    final dot = Paint()..color = HallyIllustration.mascotLine;
    switch (mood) {
      case HallyMascotMood.happy:
        c.drawPath(
            Path()
              ..moveTo(x - 4.6, y - 1)
              ..relativeQuadraticBezierTo(1.6, -1.8, 3.2, 0)
              ..moveTo(x + 1.4, y - 1)
              ..relativeQuadraticBezierTo(1.6, -1.8, 3.2, 0)
              ..moveTo(x - 2, y + 2.6)
              ..relativeQuadraticBezierTo(2, 1.8, 4, 0),
            line);
      case HallyMascotMood.sleepy:
        c.drawLine(Offset(x - 4.6, y - 1), Offset(x - 1.4, y - 1), line);
        c.drawLine(Offset(x + 1.4, y - 1), Offset(x + 4.6, y - 1), line);
        c.drawCircle(Offset(x, y + 3.2), 1.1, dot);
      case HallyMascotMood.joyful:
        c.drawCircle(Offset(x - 3, y - 1), 1.3, dot);
        c.drawCircle(Offset(x + 3, y - 1), 1.3, dot);
        c.drawPath(
            Path()
              ..moveTo(x - 2.6, y + 2)
              ..relativeQuadraticBezierTo(2.6, 3.6, 5.2, 0)
              ..close(),
            Paint()..color = HallyIllustration.mascotMouth);
    }
    final cheek = Paint()..color = HallyIllustration.mascotCheek.withValues(alpha: 0.8);
    c.drawCircle(Offset(x - 5, y + 2), 1.6, cheek);
    c.drawCircle(Offset(x + 5, y + 2), 1.6, cheek);
  }

  @override
  bool shouldRepaint(_MascotPainter old) => old.mood != mood;
}

enum HallyMoodKind { good, okay, unwell }

/// A drawn mood face (Kolay mod "Bugün nasılsın?"): a warm round face that smiles, stays flat or worries. Replaces
/// emoji, which look different on every phone.
class HallyMoodFace extends StatelessWidget {
  const HallyMoodFace({super.key, required this.kind, this.size = 56});

  final HallyMoodKind kind;
  final double size;

  /// 'Good' / 'Okay' / 'Unwell' (API values) to a face; anything else is "okay".
  static HallyMoodKind of(String mood) => switch (mood) {
        'Good' => HallyMoodKind.good,
        'Unwell' => HallyMoodKind.unwell,
        _ => HallyMoodKind.okay,
      };

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(dimension: size, child: CustomPaint(painter: _MoodPainter(kind)));
}

class _MoodPainter extends CustomPainter {
  _MoodPainter(this.kind);

  final HallyMoodKind kind;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 40);
    final face = switch (kind) {
      HallyMoodKind.good => HallyIllustration.moodGood,
      HallyMoodKind.okay => HallyIllustration.moodOkay,
      HallyMoodKind.unwell => HallyIllustration.moodUnwell,
    };
    canvas.drawCircle(const Offset(20, 20), 19, Paint()..color = face);
    canvas.drawCircle(const Offset(14, 13), 4, Paint()..color = Colors.white.withValues(alpha: 0.35));
    final line = Paint()
      ..color = HallyIllustration.eye
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final dot = Paint()..color = HallyIllustration.eye;
    switch (kind) {
      case HallyMoodKind.good:
        canvas.drawPath(
            Path()
              ..moveTo(11.5, 17.5)
              ..relativeQuadraticBezierTo(2.5, -3, 5, 0)
              ..moveTo(23.5, 17.5)
              ..relativeQuadraticBezierTo(2.5, -3, 5, 0)
              ..moveTo(13, 24)
              ..relativeQuadraticBezierTo(7, 7, 14, 0),
            line);
        final cheek = Paint()..color = HallyIllustration.cheek.withValues(alpha: 0.45);
        canvas.drawCircle(const Offset(10, 23), 2.6, cheek);
        canvas.drawCircle(const Offset(30, 23), 2.6, cheek);
      case HallyMoodKind.okay:
        canvas.drawCircle(const Offset(14, 17), 1.9, dot);
        canvas.drawCircle(const Offset(26, 17), 1.9, dot);
        canvas.drawLine(const Offset(14.5, 26), const Offset(25.5, 26), line);
      case HallyMoodKind.unwell:
        canvas.drawCircle(const Offset(14, 18), 1.9, dot);
        canvas.drawCircle(const Offset(26, 18), 1.9, dot);
        canvas.drawPath(
            Path()
              ..moveTo(11, 13)
              ..lineTo(16, 11.5)
              ..moveTo(29, 13)
              ..lineTo(24, 11.5)
              ..moveTo(14, 28)
              ..relativeQuadraticBezierTo(6, -5.5, 12, 0),
            line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MoodPainter old) => old.kind != kind;
}

/// A four-point sparkle, for the light around illustrations.
class HallySparkle extends StatelessWidget {
  const HallySparkle({super.key, this.size = 16, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final c = color ?? (b == Brightness.dark ? HallyColors.powder : HallyColors.powderDark);
    return SizedBox.square(dimension: size, child: CustomPaint(painter: _SparklePainter(c)));
  }
}

class _SparklePainter extends CustomPainter {
  _SparklePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 20;
    canvas.scale(s);
    canvas.drawPath(
        Path()
          ..moveTo(10, 0)
          ..cubicTo(11, 7, 13, 9, 20, 10)
          ..cubicTo(13, 11, 11, 13, 10, 20)
          ..cubicTo(9, 13, 7, 11, 0, 10)
          ..cubicTo(7, 9, 9, 7, 10, 0)
          ..close(),
        Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparklePainter old) => old.color != color;
}

/// The gender-neutral child in the logo intro: a sunny mood face with a small sage sprout.
class HallySproutChild extends StatelessWidget {
  const HallySproutChild({super.key, this.size = 58});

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
    canvas.save();
    canvas.scale(size.width / 60);
    canvas.drawCircle(const Offset(30, 34), 23, Paint()..color = HallyIllustration.moodGood);
    final eye = Paint()..color = HallyIllustration.eye;
    canvas.drawCircle(const Offset(22, 32), 2, eye);
    canvas.drawCircle(const Offset(38, 32), 2, eye);
    final cheek = Paint()..color = HallyIllustration.cheek.withValues(alpha: 0.45);
    canvas.drawCircle(const Offset(17, 39), 3, cheek);
    canvas.drawCircle(const Offset(43, 39), 3, cheek);
    canvas.drawPath(
      Path()..moveTo(24, 41)..quadraticBezierTo(30, 48, 36, 41),
      Paint()
        ..color = HallyIllustration.mouth
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    final stem = Paint()
      ..color = HallyIllustration.stem
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(30, 13), const Offset(30, 5), stem);
    canvas.drawPath(
      Path()
        ..moveTo(30, 7)
        ..cubicTo(18, -1, 11, 3, 12, 11)
        ..cubicTo(20, 13, 27, 11, 30, 7)
        ..close(),
      Paint()..color = HallyIllustration.leaf,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
