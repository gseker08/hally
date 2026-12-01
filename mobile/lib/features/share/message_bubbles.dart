import 'dart:convert';

/// Splits pasted or shared text into message bubbles for the intake preview. Purely visual; nothing is sent from here.
class MessageBubbles {
  MessageBubbles._();

  /// Copied chat messages ("[09:12, 30.11.2026] Ayşe: …") split into bubbles for the preview; plain text is one bubble.
  static List<({String? sender, String? time, String text})> bubbles(String text) {
    final copied = RegExp(r'^\[(\d{1,2}[:.]\d{2}),?\s*[^\]]*\]\s*([^:]{1,60}):\s?(.*)$');
    final out = <({String? sender, String? time, String text})>[];
    for (final line in const LineSplitter().convert(text.trim())) {
      final m = copied.firstMatch(line) ?? _copiedExport(line);
      if (m != null) {
        out.add((sender: m.group(2)!.trim(), time: m.group(1), text: m.group(3)!.trim()));
      } else if (out.isNotEmpty && out.last.sender != null) {
        final last = out.removeLast();
        out.add((sender: last.sender, time: last.time, text: '${last.text}\n$line'));
      } else if (out.isNotEmpty) {
        final last = out.removeLast();
        out.add((sender: null, time: null, text: '${last.text}\n$line'));
      } else {
        out.add((sender: null, time: null, text: line));
      }
    }
    return out.where((b) => b.text.trim().isNotEmpty).toList();
  }

  static RegExpMatch? _copiedExport(String line) =>
      RegExp(r'^\[?\d{1,2}[./]\d{1,2}[./]\d{2,4},?\s+(\d{1,2}[:.]\d{2})(?::\d{2})?\]?\s*(?:-\s*)?([^:]{1,60}):\s?(.*)$').firstMatch(line);
}
