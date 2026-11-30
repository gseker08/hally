import 'dart:convert';

import 'package:archive/archive.dart';

/// One message of an exported WhatsApp chat.
class ChatMessage {
  const ChatMessage(this.at, this.sender, this.text);

  final DateTime at;
  final String sender;
  final String text;
}

/// A chat export read from the "Export chat" file (.txt on Android, .zip with `_chat.txt` on iPhone).
class ChatExport {
  const ChatExport({required this.groupName, required this.messages});

  /// Taken from the file name ("WhatsApp Chat with 3-A Veliler.txt"); null when it can't be read.
  final String? groupName;
  final List<ChatMessage> messages;
}

/// What is sent to Hally after the chat was trimmed and scrubbed on the phone.
class ScrubbedChat {
  const ScrubbedChat({required this.text, required this.messageCount, required this.datedCount, required this.numbersRemoved, required this.namesRemoved, this.newest});

  /// "[28.11.2026 09:12] Kişi 1: …" lines, newest last, at most [WhatsAppChat.maxChars] characters.
  final String text;
  final int messageCount;

  /// Messages that look like they mention a day or a time (shown as "dated").
  final int datedCount;
  final int numbersRemoved;
  final int namesRemoved;

  /// Time of the newest message that was kept (remembered, so the next import of the same group only reads newer ones).
  final DateTime? newest;
}

/// Reads and scrubs WhatsApp chat exports entirely on the phone. Nothing here talks to the network.
class WhatsAppChat {
  WhatsAppChat._();

  /// Same limit as the capture API's text field.
  static const maxChars = 19000;

  // "30.11.2026 09:12 - Ayşe: …" (Android), "[30.11.2026 09:12:34] Ayşe: …" (iPhone), "11/30/26, 9:12 AM - Ayşe: …" (US).
  static final _line = RegExp(
    r'^[\u200e\u200f\u202a-\u202e\ufeff]*\[?(\d{1,4})[./-](\d{1,2})[./-](\d{2,4}),?\s+(\d{1,2})[:.](\d{2})(?:[:.]\d{2})?\s*([AaPp]\.?\s?[Mm]\.?)?\]?\s*(?:[-–]\s*)?(.*)$',
  );

  static final _phone = RegExp(r'(?<![\w])\+?\d[\d \-().]{8,}\d(?![\w])');
  static final _mediaOnly = RegExp(
    r'^[\u200e\s]*(<[^>]+>|.*\b(omitted|dahil edilmedi|weggelassen|omitido|ocultad[oa]|tidak disertakan)\b.*|(bu mesaj silindi|this message was deleted|you deleted this message|bu mesajı sildiniz)\.?)\s*$',
    caseSensitive: false,
  );
  static final _dated = RegExp(
    r'\d{1,2}[./]\d{1,2}|\d{1,2}[:.]\d{2}|\d{1,2}\s+\p{L}{3,}|\b(yarın|bugün|haftaya|pazartesi|salı|çarşamba|perşembe|cuma|cumartesi|pazar|tomorrow|today|monday|tuesday|wednesday|thursday|friday|saturday|sunday|morgen|montag|dienstag|mittwoch|donnerstag|freitag|amanhã|segunda|terça|quarta|quinta|sexta|besok|senin|selasa|rabu|kamis|jumat)\b|明日|내일|明天|कल',
    caseSensitive: false,
    unicode: true,
  );

  /// Reads an export file's bytes. [fileName] decides between a plain text file and an iPhone zip.
  static ChatExport? read(List<int> bytes, String fileName) {
    var text = '';
    if (fileName.toLowerCase().endsWith('.zip') || (bytes.length > 3 && bytes[0] == 0x50 && bytes[1] == 0x4b)) {
      try {
        final archive = ZipDecoder().decodeBytes(bytes);
        ArchiveFile? chat;
        for (final f in archive.files) {
          if (!f.isFile) continue;
          final name = f.name.toLowerCase();
          if (name.endsWith('_chat.txt') || (chat == null && name.endsWith('.txt'))) chat = f;
        }
        if (chat == null) return null;
        text = utf8.decode(chat.content, allowMalformed: true);
      } catch (_) {
        return null;
      }
    } else {
      text = utf8.decode(bytes, allowMalformed: true);
    }
    final messages = parse(text);
    if (messages.isEmpty) return null;
    return ChatExport(groupName: groupNameFrom(fileName), messages: messages);
  }

  /// Parses export text. Lines that don't start a message continue the previous one; system lines (no "Name:") are dropped.
  static List<ChatMessage> parse(String text) {
    final raw = <(int, int, int, int, int, String?, String)>[];
    final lines = const LineSplitter().convert(text);
    var dayFirst = true;
    var sawDayOver12 = false;
    var sawMonthOver12 = false;
    for (final line in lines) {
      final m = _line.firstMatch(line);
      if (m != null) {
        final a = int.parse(m.group(1)!);
        final b = int.parse(m.group(2)!);
        final c = int.parse(m.group(3)!);
        if (m.group(1)!.length <= 2) {
          if (a > 12) sawDayOver12 = true;
          if (b > 12) sawMonthOver12 = true;
        }
        raw.add((a, b, c, int.parse(m.group(4)!), int.parse(m.group(5)!), m.group(6), m.group(7)!));
      } else if (raw.isNotEmpty) {
        final last = raw.removeLast();
        raw.add((last.$1, last.$2, last.$3, last.$4, last.$5, last.$6, '${last.$7}\n$line'));
      }
    }
    if (sawMonthOver12 && !sawDayOver12) dayFirst = false;

    final out = <ChatMessage>[];
    for (final (a, b, c, h, min, ampm, rest) in raw) {
      int year, month, day;
      if (a > 999) {
        (year, month, day) = (a, b, c);
      } else {
        year = c < 100 ? 2000 + c : c;
        (day, month) = dayFirst ? (a, b) : (b, a);
      }
      var hour = h;
      if (ampm != null) {
        final pm = ampm.toLowerCase().startsWith('p');
        if (pm && hour < 12) hour += 12;
        if (!pm && hour == 12) hour = 0;
      }
      if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || min > 59) continue;
      final sep = rest.indexOf(': ');
      if (sep <= 0) continue; // "Messages are end-to-end encrypted", "X added Y"…
      final sender = rest.substring(0, sep).replaceAll(RegExp(r'[\u200e\u200f\u202a-\u202e~]'), '').trim();
      final body = rest.substring(sep + 2).trim();
      if (sender.isEmpty || body.isEmpty || _mediaOnly.hasMatch(body)) continue;
      out.add(ChatMessage(DateTime(year, month, day, hour, min), sender, body));
    }
    return out;
  }

  /// "WhatsApp Chat with 3-A Veliler.txt", "WhatsApp Chat - 3-A Veliler.zip", "3-A Veliler ile WhatsApp Sohbeti.txt" → "3-A Veliler".
  static String? groupNameFrom(String fileName) {
    var name = fileName.split(RegExp(r'[/\\]')).last;
    name = name.replaceAll(RegExp(r'\.(txt|zip)$', caseSensitive: false), '');
    name = name.replaceAll(RegExp(r'(\s*\(\d+\))+$'), ''); // "… (1)" from a repeated download
    final patterns = [
      RegExp(r'^whatsapp[\s_-]*(chat|sohbeti?|konuşması|-chat|conversa|percakapan|聊天|チャット|채팅)?\s*(with|mit|com|dengan|ile|-|:)?\s*', caseSensitive: false),
      RegExp(r'\s*(ile|with)?\s*whatsapp[\s_-]*(chat|sohbeti?|konuşması)?\s*$', caseSensitive: false),
    ];
    for (final p in patterns) {
      name = name.replaceFirst(p, '');
    }
    name = name.replaceAll('_', ' ').trim();
    if (name.isEmpty || name.toLowerCase() == 'chat' || name.toLowerCase() == '_chat') return null;
    return name.length > 60 ? name.substring(0, 60) : name;
  }

  /// Keeps messages from the last [days] days (and newer than [after]), replaces every sender with "[personLabel] N"
  /// and removes phone numbers. Children's names are never touched, so Hally can still tell whose announcement it is.
  static ScrubbedChat scrub(
    List<ChatMessage> messages, {
    required DateTime now,
    required int days,
    DateTime? after,
    required String personLabel,
    required String numberLabel,
  }) {
    final cutoff = now.subtract(Duration(days: days));
    final kept = messages.where((m) => m.at.isAfter(cutoff) && (after == null || m.at.isAfter(after))).toList();
    final people = <String, String>{};
    var numbers = 0;
    final lines = <String>[];
    var dated = 0;
    for (final m in kept) {
      final alias = people.putIfAbsent(m.sender, () => '$personLabel ${people.length + 1}');
      var body = m.text;
      for (final e in people.entries) {
        if (e.key.length >= 3 && !_phone.hasMatch(e.key)) body = body.replaceAll(e.key, e.value);
      }
      body = body.replaceAllMapped(_phone, (_) {
        numbers++;
        return '[$numberLabel]';
      });
      if (_dated.hasMatch(body)) dated++;
      lines.add('[${_two(m.at.day)}.${_two(m.at.month)}.${m.at.year} ${_two(m.at.hour)}:${_two(m.at.minute)}] $alias: $body');
    }
    numbers += people.keys.where(_phone.hasMatch).length;

    // Newest messages matter most: drop from the oldest end until it fits.
    var start = 0;
    var total = lines.fold<int>(0, (s, l) => s + l.length + 1);
    while (total > maxChars && start < lines.length) {
      total -= lines[start].length + 1;
      start++;
    }
    return ScrubbedChat(
      text: lines.sublist(start).join('\n'),
      messageCount: lines.length - start,
      datedCount: dated,
      numbersRemoved: numbers,
      namesRemoved: people.keys.where((k) => !_phone.hasMatch(k)).length,
      newest: kept.isEmpty ? null : kept.last.at,
    );
  }

  /// Copied WhatsApp messages ("[09:12, 30.11.2026] Ayşe: …") split into bubbles for the preview; plain text is one bubble.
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

  static String _two(int v) => v.toString().padLeft(2, '0');
}
