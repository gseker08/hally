import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'measurements_repository.dart';
import 'reading_input.dart';
import 'package:hally/core/design/icons.dart';

String measureKindLabel(AppLocalizations l10n, MeasurementKind k) => switch (k) {
      MeasurementKind.bloodPressure => l10n.measureKindBloodPressure,
      MeasurementKind.glucose => l10n.measureKindGlucose,
      MeasurementKind.weight => l10n.measureKindWeight,
      MeasurementKind.temperature => l10n.measureKindTemperature,
      MeasurementKind.oxygen => l10n.measureKindOxygen,
    };

/// "36,8" in Turkish, "36.8" in English.
String _local(String text, String locale) => NumberFormat.decimalPattern(locale).symbols.DECIMAL_SEP == ',' ? text.replaceAll('.', ',') : text;


/// "128/82 mmHg · nabız 72", "110 mg/dL · Aç".
String measurementLine(AppLocalizations l10n, MeasurementItem m, String locale) => [
      '${_local(m.display, locale)} ${m.kind.unit}',
      if (m.pulse != null) l10n.measurePulseShort(m.pulse!),
      if (m.timing == 'Fasting') l10n.measureFasting,
      if (m.timing == 'AfterMeal') l10n.measureAfterMeal,
    ].join(' · ');

/// A person's readings ("Annem · Ölçümler"): one kind at a time with a 7-day chart, the family's range and the list.
/// Hally keeps what the family writes and never says what a value means; outside the range is orange, never red.
class MeasurementsScreen extends ConsumerStatefulWidget {
  const MeasurementsScreen({super.key, this.personId});

  final String? personId;

  @override
  ConsumerState<MeasurementsScreen> createState() => _MeasurementsScreenState();
}

class _MeasurementsScreenState extends ConsumerState<MeasurementsScreen> {
  MeasurementKind _kind = MeasurementKind.bloodPressure;
  String? _personId;

  ChildProfile? _person(String familyId, List<ChildProfile> people) {
    final byId = {for (final p in people) p.id: p};
    return byId[_personId] ??
        byId[widget.personId] ??
        byId[ref.read(childFilterProvider)] ??
        ref.watch(activeElderProvider(familyId)) ??
        people.where((p) => p.isElder).firstOrNull ??
        people.firstOrNull;
  }

  Future<void> _sharePdf(String familyId, ChildProfile person, Measurements data) async {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    try {
      final bytes = await buildMeasurementsPdf(l10n, locale, personName(l10n, person), data);
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: 'hally-olcumler.pdf')],
        title: l10n.measurePdf,
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final people = watchPeople(ref, familyId);
    final person = _person(familyId, people);
    if (person == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.measureTitle)),
        body: HallyEmptyState(icon: HallyIcons.heartbeat, title: l10n.measureTitle, body: l10n.elderEmptyBody),
      );
    }
    final key = (familyId, person.id);
    final data = ref.watch(measurementsProvider(key));
    final caregiver = ref.watch(isCaregiverProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.measureTitleFor(personName(l10n, person))),
        actions: [
          if (data.value case final d? when d.items.isNotEmpty)
            IconButton(
              key: const Key('measure.pdf'),
              tooltip: l10n.measurePdf,
              icon: const Icon(HallyIcons.filePdf),
              onPressed: () => _sharePdf(familyId, person, d),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('measure.add'),
        onPressed: () => showMeasurementSheet(context, ref, familyId: familyId, person: person, kind: _kind),
        icon: const Icon(HallyIcons.plus),
        label: Text(l10n.measureAdd),
      ),
      body: data.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(measurementsProvider(key))),
        data: (d) {
          final items = d.of(_kind);
          final range = d.rangeFor(_kind);
          return RefreshIndicator(
            onRefresh: () => ref.refresh(measurementsProvider(key).future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
              children: [
                if (people.length > 1)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(children: [
                      for (final p in people)
                        Padding(
                          padding: const EdgeInsets.only(right: HallySpace.xs),
                          child: ChoiceChip(
                            key: Key('measure.person.${p.id}'),
                            avatar: ChildBadge(child: p, size: 20),
                            showCheckmark: false,
                            label: Text(personName(l10n, p)),
                            selected: p.id == person.id,
                            onSelected: (_) => setState(() => _personId = p.id),
                          ),
                        ),
                    ]),
                  ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final k in MeasurementKind.values)
                      Padding(
                        padding: const EdgeInsets.only(right: HallySpace.xs),
                        child: ChoiceChip(
                          key: Key('measure.kind.${k.id}'),
                          label: Text(measureKindLabel(l10n, k)),
                          selected: k == _kind,
                          onSelected: (_) => setState(() => _kind = k),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(height: HallySpace.sm),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.sm, HallySpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Text(l10n.measureLast7, style: theme.textTheme.labelLarge),
                          const SizedBox(width: HallySpace.sm),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                            key: const Key('measure.range'),
                            onPressed: caregiver
                                ? null
                                : () => showRangeSheet(context, ref, familyId: familyId, person: person, kind: _kind, range: range),
                            child: Text(range == null ? l10n.measureSetRange : l10n.measureRangeLabel(_local(range.display, locale)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: range == null ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant)),
                              ),
                            ),
                          ),
                        ]),
                        SizedBox(
                          height: 150,
                          child: items.isEmpty
                              ? Center(child: Text(l10n.measureEmpty, style: theme.textTheme.bodySmall))
                              : CustomPaint(
                                  key: const Key('measure.chart'),
                                  painter: _TrendPainter(
                                    items: items,
                                    range: range,
                                    line: theme.colorScheme.primary,
                                    line2: HallyColors.mist,
                                    band: HallyColors.mint.withValues(alpha: 0.16),
                                    alert: HallyColors.apricot,
                                    grid: theme.colorScheme.outlineVariant,
                                    label: theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                    locale: locale,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: HallySpace.sm),
                if (items.isEmpty)
                  HallyEmptyState(icon: HallyIcons.heartbeat, title: l10n.measureEmpty, body: l10n.measureEmptyBody)
                else
                  Card(
                    child: Column(children: [
                      for (final m in items)
                        ListTile(
                          key: Key('measure.item.${m.id}'),
                          title: Text(measurementLine(l10n, m, locale),
                              style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700, color: m.outOfRange ? HallyColors.apricot : null)),
                          subtitle: Text([
                            DateFormat.MMMd(locale).add_Hm().format(m.measuredAt),
                            if (m.recordedByName != null) m.recordedByName!.split(' ').first,
                            if (m.note != null) '"${m.note}"',
                          ].join(' · ')),
                          trailing: m.outOfRange
                              ? Text(l10n.measureOutOfRange,
                                  style: theme.textTheme.labelMedium?.copyWith(color: HallyColors.accent(HallyColors.apricot, theme.brightness), fontWeight: FontWeight.w700))
                              : Icon(HallyIcons.check, color: theme.colorScheme.onSurfaceVariant),
                          onLongPress: () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (c) => AlertDialog(
                                title: Text(l10n.measureDeleteConfirm),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(MaterialLocalizations.of(c).cancelButtonLabel)),
                                  TextButton(key: const Key('measure.delete'), onPressed: () => Navigator.pop(c, true), child: Text(l10n.measureDelete)),
                                ],
                              ),
                            );
                            if (ok != true) return;
                            await ref.read(measurementsRepositoryProvider).delete(familyId, person.id, m.id);
                            ref.invalidate(measurementsProvider(key));
                          },
                        ),
                    ]),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: HallySpace.md),
                  child: Text(l10n.measureFooter, style: theme.textTheme.bodySmall),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Last 7 days: the readings as a line (diastolic as a second one), the family's range as a band, readings outside it
/// as orange dots.
class _TrendPainter extends CustomPainter {
  _TrendPainter({required this.items, required this.range, required this.line, required this.line2, required this.band, required this.alert, required this.grid, required this.label, required this.locale});

  final List<MeasurementItem> items;
  final MeasurementRange? range;
  final Color line, line2, band, alert, grid;
  final TextStyle label;
  final String locale;

  @override
  void paint(Canvas canvas, Size size) {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6));
    final to = DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final points = items.where((m) => m.measuredAt.isAfter(from)).toList()..sort((a, b) => a.measuredAt.compareTo(b.measuredAt));
    if (points.isEmpty) return;
    final values = [
      for (final p in points) ...[p.value, if (p.value2 != null) p.value2!],
      if (range?.min != null) range!.min!,
      if (range?.max != null) range!.max!,
      if (range?.min2 != null) range!.min2!,
      if (range?.max2 != null) range!.max2!,
    ];
    var lo = values.reduce(math.min), hi = values.reduce(math.max);
    final pad = math.max((hi - lo) * 0.15, 1.0);
    lo -= pad;
    hi += pad;
    const left = 4.0, bottom = 18.0;
    final w = size.width - left, h = size.height - bottom;
    double x(DateTime t) => left + w * t.difference(from).inMinutes / to.difference(from).inMinutes;
    double y(double v) => h - h * (v - lo) / (hi - lo);

    // Day lines and labels.
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var d = 0; d <= 7; d++) {
      final t = from.add(Duration(days: d));
      canvas.drawLine(Offset(x(t), 0), Offset(x(t), h), gridPaint..color = grid.withValues(alpha: 0.4));
      if (d < 7) {
        final tp = TextPainter(
          text: TextSpan(text: DateFormat.E(locale).format(t), style: label),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x(t.add(const Duration(hours: 12))) - tp.width / 2, h + 4));
      }
    }

    void bandFor(double? a, double? b) {
      if (a == null && b == null) return;
      canvas.drawRect(Rect.fromLTRB(left, y(b ?? hi), size.width, y(a ?? lo)), Paint()..color = band);
    }

    bandFor(range?.min, range?.max);
    bandFor(range?.min2, range?.max2);

    void draw(List<(DateTime, double)> pts, Color c) {
      if (pts.isEmpty) return;
      final path = Path()..moveTo(x(pts.first.$1), y(pts.first.$2));
      for (final p in pts.skip(1)) {
        path.lineTo(x(p.$1), y(p.$2));
      }
      canvas.drawPath(path, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round);
    }

    draw([for (final p in points) (p.measuredAt, p.value)], line);
    draw([for (final p in points) if (p.value2 != null) (p.measuredAt, p.value2!)], line2);
    for (final p in points) {
      canvas.drawCircle(Offset(x(p.measuredAt), y(p.value)), p.outOfRange ? 5 : 3.5, Paint()..color = p.outOfRange ? alert : line);
      if (p.value2 != null) canvas.drawCircle(Offset(x(p.measuredAt), y(p.value2!)), 3, Paint()..color = line2);
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) => old.items != items || old.range != range;
}

/// "Ölçüm yaz". Fields follow the kind: blood pressure asks for both values and the pulse, blood sugar for aç/tok.
Future<void> showMeasurementSheet(BuildContext context, WidgetRef ref,
    {required String familyId, required ChildProfile person, required MeasurementKind kind}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final saved = await showModalBottomSheet<MeasurementItem>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _MeasurementSheet(familyId: familyId, person: person, kind: kind),
  );
  if (saved == null) return;
  container.invalidate(measurementsProvider((familyId, person.id)));
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(saved.outOfRange ? l10n.measureSavedOut : l10n.measureSaved)));
}

class _MeasurementSheet extends ConsumerStatefulWidget {
  const _MeasurementSheet({required this.familyId, required this.person, required this.kind});

  final String familyId;
  final ChildProfile person;
  final MeasurementKind kind;

  @override
  ConsumerState<_MeasurementSheet> createState() => _MeasurementSheetState();
}

class _MeasurementSheetState extends ConsumerState<_MeasurementSheet> {
  late MeasurementKind _kind = widget.kind;
  final _value = TextEditingController();
  final _value2 = TextEditingController();
  final _pulse = TextEditingController();
  final _note = TextEditingController();
  String? _timing;
  TimeOfDay? _time;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_value, _value2, _pulse, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final check = ReadingCheck.check(_kind, _value.text, _value2.text, _pulse.text);
    if (!check.ok) {
      setState(() => _error = switch (check.problem!) {
            ReadingProblem.missing => l10n.measureMissing,
            ReadingProblem.outOfBounds => l10n.measureOutOfBounds,
            ReadingProblem.lowerNotBelow => l10n.measureBpOrder,
            ReadingProblem.pulse => l10n.measurePulseInvalid,
          });
      return;
    }
    final bp = _kind == MeasurementKind.bloodPressure;
    final now = DateTime.now();
    final at = _time == null ? null : DateTime(now.year, now.month, now.day, _time!.hour, _time!.minute);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final item = await ref.read(measurementsRepositoryProvider).add(widget.familyId, widget.person.id,
          kind: _kind,
          value: check.value!,
          value2: bp ? check.value2 : null,
          pulse: check.pulse,
          timing: _kind == MeasurementKind.glucose ? _timing : null,
          measuredAt: at,
          note: _note.text.trim().isEmpty ? null : _note.text.trim());
      if (mounted) Navigator.pop(context, item);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is ApiException && e.code == 'measurement.value_invalid' ? l10n.measureOutOfBounds : apiErrorText(l10n, e);
        });
      }
    }
  }

  Widget _field(Key key, TextEditingController c, String label, {String? suffix}) => Expanded(
        child: TextField(
          key: key,
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
          decoration: InputDecoration(labelText: label, suffixText: suffix),
          onChanged: (_) => setState(() => _error = null),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final bp = _kind == MeasurementKind.bloodPressure;
    final withPulse = bp || _kind == MeasurementKind.oxygen;
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom + HallySpace.lg),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.measureAddTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: HallySpace.sm),
            Wrap(spacing: HallySpace.xs, runSpacing: HallySpace.xs, children: [
              for (final k in MeasurementKind.values)
                ChoiceChip(
                  key: Key('measure.sheetKind.${k.id}'),
                  label: Text(measureKindLabel(l10n, k)),
                  selected: k == _kind,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ]),
            const SizedBox(height: HallySpace.sm),
            Row(children: [
              _field(const Key('measure.value'), _value, bp ? l10n.measureSystolic : l10n.measureValue, suffix: bp ? null : _kind.unit),
              if (bp) ...[
                const SizedBox(width: HallySpace.sm),
                _field(const Key('measure.value2'), _value2, l10n.measureDiastolic),
              ],
              if (withPulse) ...[
                const SizedBox(width: HallySpace.sm),
                _field(const Key('measure.pulse'), _pulse, l10n.measurePulse),
              ],
            ]),
            if (bp) ...[
              const SizedBox(height: HallySpace.xs),
              Builder(builder: (_) {
                final check = ReadingCheck.check(_kind, _value.text, _value2.text, _pulse.text);
                return Text(check.ok ? '${l10n.measureWillSave(check.label)} (mmHg)' : l10n.measureBpHint,
                    key: const Key('measure.bpHelper'), style: theme.textTheme.bodySmall);
              }),
            ],
            if (_kind == MeasurementKind.glucose) ...[
              const SizedBox(height: HallySpace.sm),
              Wrap(spacing: HallySpace.xs, children: [
                for (final (id, label) in [('Fasting', l10n.measureFasting), ('AfterMeal', l10n.measureAfterMeal)])
                  ChoiceChip(
                    key: Key('measure.timing.$id'),
                    label: Text(label),
                    selected: _timing == id,
                    onSelected: (v) => setState(() => _timing = v ? id : null),
                  ),
              ]),
            ],
            ListTile(
              key: const Key('measure.time'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(HallyIcons.clock),
              title: Text(l10n.measureTime),
              trailing: Text(_time?.format(context) ?? l10n.measureNow, style: theme.textTheme.labelLarge),
              onTap: () async {
                final t = await showHallyTimePicker(context: context, initialTime: _time ?? TimeOfDay.now(), minuteStep: 1);
                if (t != null) setState(() => _time = t);
              },
            ),
            TextField(
              key: const Key('measure.note'),
              controller: _note,
              maxLength: 200,
              decoration: InputDecoration(labelText: l10n.measureNote),
            ),
            if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
            const SizedBox(height: HallySpace.sm),
            FilledButton(key: const Key('measure.save'), onPressed: _busy ? null : _save, child: Text(l10n.elderSave)),
          ],
        ),
      ),
    );
  }
}

/// "Doktorun aralığı": the family types what their doctor said. Hally never fills in a range.
Future<void> showRangeSheet(BuildContext context, WidgetRef ref,
    {required String familyId, required ChildProfile person, required MeasurementKind kind, MeasurementRange? range}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final saved = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RangeSheet(familyId: familyId, person: person, kind: kind, range: range),
  );
  if (saved == true) container.invalidate(measurementsProvider((familyId, person.id)));
}

class _RangeSheet extends ConsumerStatefulWidget {
  const _RangeSheet({required this.familyId, required this.person, required this.kind, this.range});

  final String familyId;
  final ChildProfile person;
  final MeasurementKind kind;
  final MeasurementRange? range;

  @override
  ConsumerState<_RangeSheet> createState() => _RangeSheetState();
}

class _RangeSheetState extends ConsumerState<_RangeSheet> {
  static String _t(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());
  late final _min = TextEditingController(text: _t(widget.range?.min));
  late final _max = TextEditingController(text: _t(widget.range?.max));
  late final _min2 = TextEditingController(text: _t(widget.range?.min2));
  late final _max2 = TextEditingController(text: _t(widget.range?.max2));
  String? _error;

  @override
  void dispose() {
    for (final c in [_min, _max, _min2, _max2]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function(MeasurementsRepository r) fn) async {
    try {
      await fn(ref.read(measurementsRepositoryProvider));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = apiErrorText(AppLocalizations.of(context), e));
    }
  }

  Widget _f(Key key, TextEditingController c, String label) => Expanded(
        child: TextField(
          key: key,
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label, suffixText: widget.kind.unit),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final bp = widget.kind == MeasurementKind.bloodPressure;
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom + HallySpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${measureKindLabel(l10n, widget.kind)} · ${l10n.measureSetRange}', style: theme.textTheme.titleLarge),
          const SizedBox(height: HallySpace.xs),
          Text(l10n.measureRangeHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: HallySpace.sm),
          if (bp) Text(l10n.measureSystolic, style: theme.textTheme.labelLarge),
          Row(children: [
            _f(const Key('measure.min'), _min, l10n.measureMin),
            const SizedBox(width: HallySpace.sm),
            _f(const Key('measure.max'), _max, l10n.measureMax),
          ]),
          if (bp) ...[
            const SizedBox(height: HallySpace.sm),
            Text(l10n.measureDiastolic, style: theme.textTheme.labelLarge),
            Row(children: [
              _f(const Key('measure.min2'), _min2, l10n.measureMin),
              const SizedBox(width: HallySpace.sm),
              _f(const Key('measure.max2'), _max2, l10n.measureMax),
            ]),
          ],
          if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
          const SizedBox(height: HallySpace.md),
          FilledButton(
            key: const Key('measure.rangeSave'),
            onPressed: () {
              // "12-14" for blood pressure means 120-140 mmHg, as with readings.
              double? f(TextEditingController c) {
                final v = parseReading(c.text);
                return v != null && bp ? bloodPressureToMmHg(v) : v;
              }

              _run((r) => r.setRange(widget.familyId, widget.person.id, widget.kind,
                  min: f(_min), max: f(_max), min2: bp ? f(_min2) : null, max2: bp ? f(_max2) : null));
            },
            child: Text(l10n.elderSave),
          ),
          if (widget.range != null)
            TextButton(
              key: const Key('measure.rangeClear'),
              onPressed: () => _run((r) => r.clearRange(widget.familyId, widget.person.id, widget.kind)),
              child: Text(l10n.measureRangeClear),
            ),
        ],
      ),
    );
  }
}

/// "Doktor için PDF": every reading of the last 30 days, grouped by kind, with the family's ranges. Fonts come from
/// the app so Turkish letters print.
Future<Uint8List> buildMeasurementsPdf(AppLocalizations l10n, String locale, String name, Measurements data) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Figtree-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Figtree-700.ttf'));
  // Figtree has no ₺: the lira-only faces fill it in.
  final lira = [
    pw.Font.ttf(await rootBundle.load('assets/fonts/HallyLira-400.ttf')),
    pw.Font.ttf(await rootBundle.load('assets/fonts/HallyLira-700.ttf')),
  ];
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold, fontFallback: lira));
  final dates = data.items.map((i) => i.measuredAt).toList()..sort();
  final fmt = DateFormat.yMMMd(locale);
  final period = dates.isEmpty ? '' : l10n.measurePdfPeriod(fmt.format(dates.first), fmt.format(dates.last));
  const orange = PdfColor.fromInt(0xFFC97B47);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(36),
    build: (_) => [
      pw.Text(l10n.measurePdfTitle(name), style: pw.TextStyle(font: bold, fontSize: 20)),
      pw.Text(period, style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
      pw.SizedBox(height: 12),
      for (final k in MeasurementKind.values)
        if (data.of(k) case final list when list.isNotEmpty) ...[
          pw.SizedBox(height: 10),
          pw.Text(
            [measureKindLabel(l10n, k), if (data.rangeFor(k) case final r?) l10n.measureRangeLabel(_local(r.display, locale))].join(' · '),
            style: pw.TextStyle(font: bold, fontSize: 13),
          ),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(font: bold, fontSize: 9),
            cellStyle: const pw.TextStyle(fontSize: 9),
            headers: [l10n.measureTime, l10n.measureValue, l10n.measureNote, ''],
            data: [
              for (final m in list)
                [
                  DateFormat.yMd(locale).add_Hm().format(m.measuredAt),
                  measurementLine(l10n, m, locale),
                  m.note ?? '',
                  m.outOfRange ? l10n.measureOutOfRange : '',
                ],
            ],
            cellDecoration: (index, data, rowNum) =>
                index == 3 && data is String && data.isNotEmpty ? const pw.BoxDecoration(color: PdfColor(0.98, 0.93, 0.89)) : const pw.BoxDecoration(),
            columnWidths: {0: const pw.FlexColumnWidth(2), 1: const pw.FlexColumnWidth(3), 2: const pw.FlexColumnWidth(3), 3: const pw.FlexColumnWidth(1.4)},
          ),
        ],
      pw.SizedBox(height: 16),
      pw.Text(l10n.measurePdfNote, style: const pw.TextStyle(fontSize: 9, color: orange)),
    ],
  ));
  return doc.save();
}
