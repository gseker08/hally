import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';

/// The pins drawn on the family map: a round avatar pin for each person (their initial on their own colour, pointing at
/// where they are) and a small label for each saved place. Painted with a [Canvas] so the same drawing becomes the
/// Google Maps marker bitmap on the phone and a [CustomPaint] in tests and screenshots.
abstract final class MapPins {
  static const personSize = Size(52, 64);
  static const _circle = 48.0;

  static String initialOf(String name) => name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();

  /// A teardrop pin whose tip (bottom centre of [personSize]) is the person's position.
  static void paintPerson(Canvas canvas, {required String name, bool me = false}) {
    final color = HallyAvatar.colorFor(name);
    final w = personSize.width;
    const r = _circle / 2;
    final centre = Offset(w / 2, r + 2);

    final tail = Path()
      ..moveTo(w / 2 - 9, centre.dy + r - 6)
      ..lineTo(w / 2, personSize.height - 1)
      ..lineTo(w / 2 + 9, centre.dy + r - 6)
      ..close();
    canvas.drawShadow(
        Path()
          ..addOval(Rect.fromCircle(center: centre, radius: r))
          ..addPath(tail, Offset.zero),
        Colors.black,
        3,
        false);
    canvas.drawPath(tail, Paint()..color = Colors.white);
    canvas.drawCircle(centre, r, Paint()..color = Colors.white);
    canvas.drawCircle(centre, r - 3.5, Paint()..color = me ? HallyColors.cherry : color);
    if (me) {
      canvas.drawCircle(
          centre,
          r - 3.5,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
    }

    final text = TextPainter(
      text: TextSpan(
        text: initialOf(name),
        style: const TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w700, fontSize: 21, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, centre - Offset(text.width / 2, text.height / 2));
  }

  static TextPainter _placeText(String emoji, String name) => TextPainter(
        text: TextSpan(children: [
          TextSpan(text: '$emoji ', style: const TextStyle(fontSize: 15, fontFamilyFallback: ['NotoColorEmoji'])),
          TextSpan(
            text: name,
            style: const TextStyle(fontFamily: HallyFonts.body, fontWeight: FontWeight.w700, fontSize: 13, color: HallyColors.cherryStrong),
          ),
        ]),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: 180);

  static Size placeSize(String emoji, String name) {
    final t = _placeText(emoji, name);
    return Size(t.width + 20, t.height + 10);
  }

  /// Where a place label hangs from its point: just below it, so a person standing there keeps their pin visible.
  static const placeAnchor = Offset(0.5, -0.35);

  /// A white rounded label ("🏫 Okul") under the place's centre.
  static void paintPlace(Canvas canvas, {required String emoji, required String name}) {
    final t = _placeText(emoji, name);
    final size = Size(t.width + 20, t.height + 10);
    final rect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2));
    canvas.drawShadow(Path()..addRRect(rect), Colors.black, 2, false);
    canvas.drawRRect(rect, Paint()..color = Colors.white);
    canvas.drawRRect(
        rect.deflate(0.75),
        Paint()
          ..color = HallyColors.cherry.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    t.paint(canvas, const Offset(10, 5));
  }

  /// Renders a painter to PNG bytes at [pixelRatio] (for a Google Maps marker icon).
  static Future<Uint8List> png(Size size, double pixelRatio, void Function(Canvas canvas) paint) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    paint(canvas);
    final image = await recorder.endRecording().toImage((size.width * pixelRatio).ceil(), (size.height * pixelRatio).ceil());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return bytes!.buffer.asUint8List();
  }
}

/// A person pin as a widget, for maps drawn in Flutter (tests, screenshots).
class PersonPin extends StatelessWidget {
  const PersonPin({super.key, required this.name, this.me = false});

  final String name;
  final bool me;

  @override
  Widget build(BuildContext context) => CustomPaint(size: MapPins.personSize, painter: _Painter((c) => MapPins.paintPerson(c, name: name, me: me)));
}

/// A place label as a widget, for maps drawn in Flutter (tests, screenshots).
class PlacePin extends StatelessWidget {
  const PlacePin({super.key, required this.emoji, required this.name});

  final String emoji;
  final String name;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: MapPins.placeSize(emoji, name), painter: _Painter((c) => MapPins.paintPlace(c, emoji: emoji, name: name)));
}

class _Painter extends CustomPainter {
  _Painter(this.draw);

  final void Function(Canvas canvas) draw;

  @override
  void paint(Canvas canvas, Size size) => draw(canvas);

  @override
  bool shouldRepaint(covariant _Painter oldDelegate) => true;
}
