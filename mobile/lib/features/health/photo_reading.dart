import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_error_text.dart';
import '../../core/design/icons.dart';
import '../../core/design/sheet_close.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../billing/billing_repository.dart';
import '../capture/document_camera.dart';
import 'health_repository.dart';

// "Fotoğraftan oku" (Plus): vaccine cards and check-up results are read ON THE PHONE (ML Kit on Android,
// Apple Vision on iPhone). The photo never leaves the device and is not kept; only what the person checks and
// saves goes to the server, the same way as typing it by hand.

/// One piece of text the phone found, with its box in image pixels (top-left origin).
class TextLine {
  const TextLine(this.text, {this.left = 0, this.top = 0, this.right = 0, this.bottom = 0});

  factory TextLine.fromMap(Map<Object?, Object?> m) => TextLine(
        (m['text'] as String?) ?? '',
        left: (m['left'] as num?)?.toDouble() ?? 0,
        top: (m['top'] as num?)?.toDouble() ?? 0,
        right: (m['right'] as num?)?.toDouble() ?? 0,
        bottom: (m['bottom'] as num?)?.toDouble() ?? 0,
      );

  final String text;
  final double left, top, right, bottom;

  double get height => bottom - top;
  double get centerY => (top + bottom) / 2;
}

/// The phone could not read text at all (no OCR on this device, or a broken image).
class TextReaderUnavailable implements Exception {
  const TextReaderUnavailable();
}

typedef TextReader = Future<List<TextLine>> Function(String path);

const _channel = MethodChannel('hally/text_reader');

Future<List<TextLine>> _readOnDevice(String path) async {
  try {
    final lines = await _channel.invokeListMethod<Object?>('read', {'path': path}) ?? const [];
    return [
      for (final l in lines)
        if (l is Map) TextLine.fromMap(l)
    ];
  } on PlatformException catch (e) {
    if (e.code == 'unreadable') return const [];
    throw const TextReaderUnavailable();
  } on MissingPluginException {
    throw const TextReaderUnavailable();
  }
}

/// Reads the text of a photo on the device. Tests replace it.
final textReaderProvider = Provider<TextReader>((ref) => _readOnDevice);

/// Picks the photo: camera (Hally's own, with flash) or gallery. Tests replace it.
typedef HealthPhotoPicker = Future<String?> Function(BuildContext context, {required bool camera});

final healthPhotoPickerProvider = Provider<HealthPhotoPicker>((ref) => (context, {required camera}) async {
      final file = camera
          ? await ref.read(documentPhotoTakerProvider)(context)
          : await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2400, maxHeight: 2400);
      return file?.path;
    });

/// Puts the pieces of text into reading-order rows: pieces whose middles sit on the same line join, left to right.
List<String> textRows(List<TextLine> lines) {
  final sorted = [
    for (final l in lines)
      if (l.text.trim().isNotEmpty) l
  ]..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <List<TextLine>>[];
  for (final l in sorted) {
    final row = rows.isEmpty ? null : rows.last;
    if (row != null) {
      final cy = row.map((x) => x.centerY).reduce((a, b) => a + b) / row.length;
      final h = row.map((x) => x.height).reduce((a, b) => a > b ? a : b);
      if ((l.centerY - cy).abs() <= (h > l.height ? h : l.height) * 0.5) {
        row.add(l);
        continue;
      }
    }
    rows.add([l]);
  }
  return [
    for (final r in rows) (r..sort((a, b) => a.left.compareTo(b.left))).map((x) => x.text.trim()).join(' ').replaceAll(RegExp(r'\s+'), ' '),
  ];
}

/// One vaccine the card seems to show; the person checks it before anything is saved.
class VaccineGuess {
  const VaccineGuess(this.name, this.date);

  final String name;
  final DateTime date;

  @override
  String toString() => '$name ${date.toIso8601String().substring(0, 10)}';
}

/// Common names on Turkish and international vaccine cards, matched loosely (case, dashes, Turkish letters).
const _knownVaccines = <String, List<String>>{
  'Hepatit B': ['hepatit b', 'hep b', 'hepb', 'hbv', 'hepatitis b'],
  'Hepatit A': ['hepatit a', 'hep a', 'hepa', 'hepatitis a'],
  'BCG': ['bcg', 'verem'],
  'DaBT-İPA-Hib': ['dabt ipa hib', 'dabtipahib', 'dabt ipv hib', '5li karma', 'besli karma', 'dtap ipv hib'],
  'DaBT-İPA': ['dabt ipa', 'dabtipa', '4lu karma', 'dortlu karma', 'dtap ipv'],
  'KPA': ['kpa', 'pnomokok', 'konjuge pnomokok', 'pcv', 'pneumococcal'],
  'OPA': ['opa', 'oral polio', 'polio'],
  'KKK': ['kkk', 'kizamik', 'mmr'],
  'Su çiçeği': ['su cicegi', 'sucicegi', 'varisella', 'varicella', 'vzv'],
  'Td': ['td', 'tetanoz difteri', 'tetanus'],
  'Rota': ['rota', 'rotavirus'],
  'HPV': ['hpv'],
  'Grip': ['grip', 'influenza', 'flu'],
  'Meningokok': ['meningokok', 'meningococcal', 'menacwy', 'menb'],
};

String _fold(String s) {
  const from = 'çğıöşüâîûÇĞİIÖŞÜ';
  const to = 'cgiosuaiucgiiosu';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch.toLowerCase());
  }
  return b.toString().replaceAll(RegExp(r"[’']"), '').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

String? _knownIn(String row) {
  final f = ' ${_fold(row)} ';
  String? best;
  var bestLen = 0;
  for (final e in _knownVaccines.entries) {
    for (final alias in e.value) {
      if (f.contains(' $alias ') && alias.length > bestLen) {
        best = e.key;
        bestLen = alias.length;
      }
    }
  }
  return best;
}

final _date = RegExp(r'(?<!\d)(\d{1,2})\s?[./-]\s?(\d{1,2})\s?[./-]\s?(\d{4}|\d{2})(?!\d)');

/// Lines that carry a date but are not a vaccine (birth date, signature, ID).
const _skipWords = [
  'dogum',
  'birth',
  'tarih',
  'date',
  'imza',
  'kase',
  'hekim',
  'doktor',
  'kimlik',
  'tc no',
  'adi soyadi',
  'ad soyad',
  'name',
  'telefon'
];

/// Vaccines with their dates from the rows of a vaccine card. Only rows that have both a readable date and a
/// name are kept; a row with several dates (dose columns) gives one entry per dose, "KPA (2)".
List<VaccineGuess> parseVaccineRows(List<String> rows, {DateTime? today}) {
  final now = today ?? DateTime.now();
  final out = <VaccineGuess>[];
  for (final row in rows) {
    final matches = _date.allMatches(row).toList();
    if (matches.isEmpty) continue;
    final dates = <DateTime>[];
    for (final m in matches) {
      final d = int.parse(m.group(1)!), mo = int.parse(m.group(2)!);
      var y = int.parse(m.group(3)!);
      if (y < 100) y += y > (now.year % 100) + 5 ? 1900 : 2000;
      if (mo < 1 || mo > 12 || d < 1 || d > 31 || y < 1990 || y > now.year + 3) continue;
      final date = DateTime(y, mo, d);
      if (date.month != mo) continue; // 31.02
      dates.add(date);
    }
    if (dates.isEmpty) continue;
    final known = _knownIn(row);
    String name;
    if (known != null) {
      name = known;
    } else {
      final folded = _fold(row);
      if (_skipWords.any((w) => ' $folded '.contains(' $w '))) continue;
      name = row
          .replaceAll(_date, ' ')
          .replaceAll(RegExp(r'^\s*\d+\s*[.)-]?\s*'), '')
          .replaceAll(RegExp(r'\b\d+\s*\.?\s*(doz|doses?|dose)\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'[|:;_*•]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      name = name.replaceAll(RegExp(r'^[\s\-.,]+|[\s\-.,]+$'), '');
      if (RegExp(r'[A-Za-zÇĞİÖŞÜçğıöşü]').allMatches(name).length < 2) continue;
      if (name.length > 60) name = name.substring(0, 60).trim();
    }
    for (var i = 0; i < dates.length; i++) {
      out.add(VaccineGuess(dates.length > 1 ? '$name (${i + 1})' : name, dates[i]));
    }
  }
  return out;
}

/// The rows of a results page as plain text for the result field: copied as read, never interpreted.
String resultTextFromRows(List<String> rows, {int maxLength = 500}) {
  final text = rows.where((r) => r.trim().isNotEmpty).join('\n').trim();
  return text.length <= maxLength ? text : text.substring(0, maxLength).trimRight();
}

/// The shared start of both flows: Plus check, camera or gallery, then reading on the device.
/// Null when the person stopped, the plan needs Plus (the paywall opens), or nothing could be read (a note shows).
Future<List<String>?> readHealthPhoto(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  if (!(ref.read(planLimitsProvider)?.healthPhotos ?? true)) {
    await context.push('/paywall?trigger=health_photos');
    return null;
  }
  final camera = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (c) => withSheetClose(
      c,
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l10n.photoReadButton, style: Theme.of(c).textTheme.titleMedium),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.photoReadPrivacy, style: Theme.of(c).textTheme.bodySmall?.copyWith(color: Theme.of(c).colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            FilledButton.icon(
              key: const Key('photoRead.camera'),
              onPressed: () => Navigator.pop(c, true),
              icon: const Icon(HallyIcons.camera, size: 18),
              label: Text(l10n.photoReadCamera),
            ),
            const SizedBox(height: HallySpace.sm),
            OutlinedButton.icon(
              key: const Key('photoRead.gallery'),
              onPressed: () => Navigator.pop(c, false),
              icon: const Icon(HallyIcons.images, size: 18),
              label: Text(l10n.photoReadGallery),
            ),
          ]),
        ),
      ),
    ),
  );
  if (camera == null || !context.mounted) return null;
  final String? path;
  try {
    path = await ref.read(healthPhotoPickerProvider)(context, camera: camera);
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatPhotoPickFailed)));
    return null;
  }
  if (path == null || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(SnackBar(content: Text(l10n.photoReadReading), duration: const Duration(seconds: 2)));
  try {
    final rows = textRows(await ref.read(textReaderProvider)(path));
    messenger.hideCurrentSnackBar();
    if (rows.isEmpty) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.photoReadNothing)));
      return null;
    }
    return rows;
  } on TextReaderUnavailable {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(l10n.photoReadUnavailable)));
    return null;
  }
}

/// Health card → Aşılar → "Fotoğraftan oku": read, then this review sheet; only ticked rows are added.
Future<void> readVaccineCard(BuildContext context, WidgetRef ref, {required String familyId, required String childId}) async {
  final rows = await readHealthPhoto(context, ref);
  if (rows == null || !context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => withSheetClose(c, VaccineReviewSheet(familyId: familyId, childId: childId, guesses: parseVaccineRows(rows))),
  );
}

class VaccineReviewSheet extends ConsumerStatefulWidget {
  const VaccineReviewSheet({super.key, required this.familyId, required this.childId, required this.guesses});

  final String familyId;
  final String childId;
  final List<VaccineGuess> guesses;

  @override
  ConsumerState<VaccineReviewSheet> createState() => _VaccineReviewSheetState();
}

class _VaccineReviewSheetState extends ConsumerState<VaccineReviewSheet> {
  late final _names = [for (final g in widget.guesses) TextEditingController(text: g.name)];
  late final _dates = [for (final g in widget.guesses) g.date];
  late final _on = [for (final _ in widget.guesses) true];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _names) {
      c.dispose();
    }
    super.dispose();
  }

  List<int> get _chosen => [
        for (var i = 0; i < _on.length; i++)
          if (_on[i] && _names[i].text.trim().isNotEmpty) i
      ];

  Future<void> _pickDate(int i) async {
    final picked = await showDatePicker(
        context: context, initialDate: _dates[i], firstDate: DateTime(1990), lastDate: DateTime.now().add(const Duration(days: 3 * 365)));
    if (picked != null) setState(() => _dates[i] = picked);
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(healthRepositoryProvider);
    final today = DateUtils.dateOnly(DateTime.now());
    final chosen = _chosen;
    setState(() {
      _busy = true;
      _error = null;
    });
    var added = 0;
    try {
      for (final i in chosen) {
        final d = _dates[i];
        final future = d.isAfter(today);
        await repo.addVaccine(widget.familyId, widget.childId, name: _names[i].text.trim(), dueOn: future ? d : null, givenOn: future ? null : d);
        added++;
      }
    } catch (e) {
      if (mounted) setState(() => _error = apiErrorText(l10n, e));
    }
    ref.invalidate(healthCardProvider((widget.familyId, widget.childId)));
    if (!mounted) return;
    if (_error == null) {
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(l10n.vaccineReadAdded(added))));
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final mute = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final today = DateUtils.dateOnly(DateTime.now());
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          key: const Key('vaccineRead'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.vaccineReadTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: HallySpace.xs),
            if (widget.guesses.isEmpty)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: HallySpace.md), child: Text(l10n.vaccineReadNone, key: const Key('vaccineRead.none')))
            else ...[
              Text(l10n.vaccineReadHint, style: mute),
              const SizedBox(height: HallySpace.sm),
              for (var i = 0; i < widget.guesses.length; i++)
                Container(
                  key: Key('vaccineRead.row.$i'),
                  margin: const EdgeInsets.only(bottom: HallySpace.sm),
                  padding: const EdgeInsets.fromLTRB(4, 4, HallySpace.sm, 4),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(HallyRadius.md),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Row(children: [
                    Checkbox(key: Key('vaccineRead.check.$i'), value: _on[i], onChanged: _busy ? null : (v) => setState(() => _on[i] = v ?? false)),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        TextField(
                          key: Key('vaccineRead.name.$i'),
                          controller: _names[i],
                          enabled: !_busy,
                          maxLength: 60,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            counterText: '',
                            contentPadding: const EdgeInsets.symmetric(vertical: 6),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: theme.colorScheme.primary)),
                            hintText: l10n.vaccineReadNameHint,
                          ),
                          style: theme.textTheme.titleMedium,
                        ),
                        TextButton.icon(
                          key: Key('vaccineRead.date.$i'),
                          style: TextButton.styleFrom(minimumSize: const Size(0, 36), padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
                          onPressed: _busy ? null : () => _pickDate(i),
                          icon: const Icon(HallyIcons.calendarBlank, size: 16),
                          label: Text(DateFormat.yMMMMd(locale).format(_dates[i])),
                        ),
                        if (_dates[i].isAfter(today))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(l10n.vaccineReadFuture, style: mute),
                          ),
                      ]),
                    ),
                  ]),
                ),
            ],
            Text(l10n.photoReadPrivacy, style: mute),
            if (_error != null) ...[
              const SizedBox(height: HallySpace.sm),
              Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
            ],
            const SizedBox(height: HallySpace.md),
            if (widget.guesses.isNotEmpty)
              FilledButton(
                key: const Key('vaccineRead.save'),
                onPressed: _busy || _chosen.isEmpty ? null : _save,
                child: Text(l10n.vaccineReadAdd(_chosen.length)),
              ),
          ],
        ),
      ),
    );
  }
}

/// "Fotoğraftan oku" with a small Plus badge when the family's plan doesn't include it.
class PhotoReadButton extends ConsumerWidget {
  const PhotoReadButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final plus = ref.watch(planLimitsProvider)?.healthPhotos ?? true;
    return TextButton.icon(
      style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: onPressed,
      icon: const Icon(HallyIcons.scan, size: 18),
      label: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: Text(l10n.photoReadButton)),
        if (!plus) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, theme.brightness), borderRadius: BorderRadius.circular(99)),
            child: Text(l10n.planColPlus, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800)),
          ),
        ],
      ]),
    );
  }
}
