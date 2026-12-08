import 'measurements_repository.dart';

/// Reads what a person types into a number box: "12", "12,5" or "12.5".
double? parseReading(String text) => double.tryParse(text.trim().replaceAll(',', '.'));

/// In Turkey blood pressure is said and written in cmHg: "12'ye 8" is 120/80 mmHg, "12,5'e 8" is 125/80. No device
/// shows a value under 30 mmHg, so anything below 30 is that short form and is multiplied by ten. The server does the
/// same, so both agree.
double bloodPressureToMmHg(double v) => v < 30 ? v * 10 : v;

/// What a person can physically read on a device (mirrors `Measurement.Bounds` on the server). This only catches
/// typos; it says nothing about what is healthy, which is the family's and their doctor's call.
(double, double) readingBounds(MeasurementKind kind) => switch (kind) {
      MeasurementKind.bloodPressure => (50, 300),
      MeasurementKind.glucose => (10, 1000),
      MeasurementKind.weight => (1, 400),
      MeasurementKind.temperature => (30, 45),
      MeasurementKind.oxygen => (50, 100),
    };

/// Why a reading cannot be saved, so the screen can say exactly that.
enum ReadingProblem { missing, outOfBounds, lowerNotBelow, pulse }

/// A reading ready to send, already in the server's units (mmHg for blood pressure).
class ReadingCheck {
  const ReadingCheck._({this.value, this.value2, this.pulse, this.problem});

  final double? value;
  final double? value2;
  final int? pulse;
  final ReadingProblem? problem;

  bool get ok => problem == null;

  /// "120/80" or "36.5", for "Kaydedilecek: …".
  String get label {
    String f(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
    return value2 == null ? f(value!) : '${f(value!)}/${f(value2!)}';
  }

  static ReadingCheck check(MeasurementKind kind, String value, String value2, String pulse) {
    final bp = kind == MeasurementKind.bloodPressure;
    var v = parseReading(value);
    var v2 = bp ? parseReading(value2) : null;
    if (v == null || (bp && v2 == null)) return const ReadingCheck._(problem: ReadingProblem.missing);
    if (bp) {
      // Whole mmHg, as every device shows: 12,5 → 125.
      v = bloodPressureToMmHg(v).roundToDouble();
      v2 = bloodPressureToMmHg(v2!).roundToDouble();
      if (v < 50 || v > 300 || v2 < 30 || v2 > 200) return const ReadingCheck._(problem: ReadingProblem.outOfBounds);
      if (v2 >= v) return const ReadingCheck._(problem: ReadingProblem.lowerNotBelow);
    } else {
      final (min, max) = readingBounds(kind);
      if (v < min || v > max) return const ReadingCheck._(problem: ReadingProblem.outOfBounds);
    }
    int? p;
    if (pulse.trim().isNotEmpty) {
      p = int.tryParse(pulse.trim());
      if (p == null || p < 20 || p > 250) return const ReadingCheck._(problem: ReadingProblem.pulse);
    }
    return ReadingCheck._(value: v, value2: v2, pulse: p);
  }
}
