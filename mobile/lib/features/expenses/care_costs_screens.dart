import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/family_repository.dart';
import 'expenses_repository.dart';
import 'expenses_screen.dart';
import 'package:hally/core/design/icons.dart';

/// "Babam · Aralık özeti": the month's care costs, who paid what against their share, what is left to even out and the
/// last six months. Shared as a PDF built on the phone.
class CareCostSummaryScreen extends ConsumerStatefulWidget {
  const CareCostSummaryScreen({super.key, required this.personId, this.month});

  final String personId;

  /// yyyy-MM; null is this month.
  final String? month;

  @override
  ConsumerState<CareCostSummaryScreen> createState() => _CareCostSummaryScreenState();
}

class _CareCostSummaryScreenState extends ConsumerState<CareCostSummaryScreen> {
  late String _month = widget.month ?? expenseMonthKey(DateTime.now());

  Future<void> _share(String name, CostSummary s) async {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    try {
      final bytes = await buildCareCostPdf(l10n, locale, name, s);
      await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: 'hally-bakim-masraflari-${s.month}.pdf')],
        title: l10n.careCostSummaryTitle(name),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final person = ref.watch(familyProvider(familyId)).value?.elders.where((e) => e.id == widget.personId).firstOrNull;
    final name = person == null ? '' : personName(l10n, person);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final money = expenseMoney(context);
    final monthDate = DateTime.parse('$_month-01');
    final key = (familyId, _month, widget.personId);
    final data = ref.watch(costSummaryProvider(key));
    final ink = theme.colorScheme.onSurface;
    final muted = theme.colorScheme.onSurfaceVariant;
    final now = DateTime.now();
    final isThisMonth = monthDate.year == now.year && monthDate.month == now.month;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.careCostSummaryTitle(name))),
      body: data.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(costSummaryProvider(key))),
        data: (s) {
          final perHead = s.people.isEmpty ? 0.0 : s.people.map((p) => p.share).reduce((a, b) => a > b ? a : b);
          final maxPaid = s.people.isEmpty ? 1.0 : s.people.map((p) => p.paid).fold<double>(1, (a, b) => a > b ? a : b);
          final maxMonth = s.lastMonths.isEmpty ? 1.0 : s.lastMonths.map((m) => m.$2).fold<double>(1, (a, b) => a > b ? a : b);
          return ListView(
            key: const Key('careSummary'),
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xxl),
            children: [
              Row(
                children: [
                  IconButton(
                    key: const Key('careSummary.prev'),
                    onPressed: () => setState(() => _month = expenseMonthKey(DateTime(monthDate.year, monthDate.month - 1))),
                    icon: const Icon(HallyIcons.caretLeft),
                  ),
                  Expanded(child: Text(DateFormat.yMMMM(locale).format(monthDate), textAlign: TextAlign.center, style: theme.textTheme.titleMedium)),
                  IconButton(
                    key: const Key('careSummary.next'),
                    onPressed: isThisMonth ? null : () => setState(() => _month = expenseMonthKey(DateTime(monthDate.year, monthDate.month + 1))),
                    icon: const Icon(HallyIcons.caretRight),
                  ),
                ],
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(HallySpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.careCostMonthTotal, style: theme.textTheme.labelLarge?.copyWith(color: muted)),
                      Text(money.format(s.total),
                          key: const Key('careSummary.total'), style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, color: ink)),
                      Text(l10n.careCostPrevMonth(money.format(s.previousTotal)), style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                      if (s.byCategory.isNotEmpty) ...[
                        const SizedBox(height: HallySpace.sm),
                        CategoryBars(byCategory: s.byCategory, care: true),
                      ],
                    ],
                  ),
                ),
              ),
              if (s.people.isNotEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(HallySpace.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.careCostWhoPaid, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: HallySpace.sm),
                        for (final p in s.people)
                          Padding(
                            key: Key('careSummary.person.${p.userId}'),
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                SizedBox(width: 84, child: Text(p.name.split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: LinearProgressIndicator(
                                      value: p.paid / maxPaid,
                                      minHeight: 12,
                                      color: theme.colorScheme.primary,
                                      backgroundColor: theme.colorScheme.surfaceContainerHighest,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: HallySpace.sm),
                                HallyRowAmount(money.format(p.paid), style: theme.textTheme.labelLarge),
                              ],
                            ),
                          ),
                        const SizedBox(height: HallySpace.xs),
                        Text(l10n.careCostShareEach(money.format(perHead)), style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                        const SizedBox(height: HallySpace.sm),
                        if (s.transfers.isEmpty)
                          Text(l10n.careCostEven, style: theme.textTheme.bodyMedium)
                        else ...[
                          Text(l10n.careCostLeft, style: theme.textTheme.labelLarge?.copyWith(color: muted)),
                          for (final t in s.transfers)
                            Text(l10n.expensesOwes(t.fromName.split(' ').first, t.toName.split(' ').first, money.format(t.amount)),
                                style: theme.textTheme.titleSmall),
                        ],
                      ],
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(HallySpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.careCostLast6, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: HallySpace.sm),
                      SizedBox(
                        height: 110 + 2 * textGrowth(context, 11),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (i, m) in s.lastMonths.indexed)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 4),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      Container(
                                        height: 4 + 80 * (m.$2 / maxMonth),
                                        decoration: BoxDecoration(
                                          color: i == s.lastMonths.length - 1
                                              ? theme.colorScheme.primary
                                              : HallyColors.readableOn(HallyModule.calendar, theme.brightness).withValues(alpha: 0.45),
                                          borderRadius: BorderRadius.circular(HallyRadius.sm),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(DateFormat.MMM(locale).format(DateTime.parse('${m.$1}-01')), style: theme.textTheme.labelSmall),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: HallySpace.sm),
              OutlinedButton.icon(
                key: const Key('careSummary.pdf'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: () => _share(name, s),
                icon: const Icon(HallyIcons.filePdf),
                label: Text(l10n.careCostSharePdf),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The month's summary as a one-page PDF (fonts from the app so Turkish letters print).
Future<Uint8List> buildCareCostPdf(AppLocalizations l10n, String locale, String name, CostSummary s) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Figtree-400.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Figtree-700.ttf'));
  // Figtree has no ₺: the lira-only faces fill it in.
  final lira = [
    pw.Font.ttf(await rootBundle.load('assets/fonts/HallyLira-400.ttf')),
    pw.Font.ttf(await rootBundle.load('assets/fonts/HallyLira-700.ttf')),
  ];
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold, fontFallback: lira));
  final money = NumberFormat.currency(locale: locale, symbol: '₺', decimalDigits: 2);
  final month = DateFormat.yMMMM(locale).format(DateTime.parse('${s.month}-01'));
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(36),
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(l10n.careCostSummaryTitle(name), style: pw.TextStyle(font: bold, fontSize: 20)),
        pw.Text(month, style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
        pw.SizedBox(height: 14),
        pw.Text('${l10n.careCostMonthTotal}: ${money.format(s.total)}', style: pw.TextStyle(font: bold, fontSize: 14)),
        pw.Text(l10n.careCostPrevMonth(money.format(s.previousTotal)), style: const pw.TextStyle(fontSize: 10)),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headerStyle: pw.TextStyle(font: bold, fontSize: 10),
          cellStyle: const pw.TextStyle(fontSize: 10),
          headers: [l10n.careCostCategory, l10n.expensesAmount],
          data: [
            for (final e in s.byCategory.entries) [expenseCategoryLabel(l10n, e.key, care: true), money.format(e.value)]
          ],
        ),
        pw.SizedBox(height: 12),
        pw.TableHelper.fromTextArray(
          headerStyle: pw.TextStyle(font: bold, fontSize: 10),
          cellStyle: const pw.TextStyle(fontSize: 10),
          headers: [l10n.careCostWhoPaid, l10n.careCostPaid, l10n.careCostShare],
          data: [
            for (final p in s.people) [p.name, money.format(p.paid), money.format(p.share)]
          ],
        ),
        pw.SizedBox(height: 12),
        if (s.transfers.isEmpty)
          pw.Text(l10n.careCostEven)
        else ...[
          pw.Text(l10n.careCostLeft, style: pw.TextStyle(font: bold, fontSize: 11)),
          for (final t in s.transfers) pw.Text(l10n.expensesOwes(t.fromName, t.toName, money.format(t.amount))),
        ],
        pw.SizedBox(height: 16),
        pw.Text(l10n.expensesNoMoneyMoves, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
      ],
    ),
  ));
  return doc.save();
}

/// "Babam · Masraf ayarları": who shares the relative's costs (equally or by percent) and who else may see them.
class CareCostSettingsScreen extends ConsumerStatefulWidget {
  const CareCostSettingsScreen({super.key, required this.personId});

  final String personId;

  @override
  ConsumerState<CareCostSettingsScreen> createState() => _CareCostSettingsScreenState();
}

class _CareCostSettingsScreenState extends ConsumerState<CareCostSettingsScreen> {
  Set<String>? _sharers;
  Set<String>? _viewers;
  bool? _percent;
  final _weights = <String, TextEditingController>{};
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _weights.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _weight(String id, CareCostSettings s, int count) => _weights.putIfAbsent(id, () {
        final i = s.sharers.indexOf(id);
        final w = s.weights != null && i >= 0 ? s.weights![i] : (100 / count).floor();
        return TextEditingController(text: '$w');
      });

  Future<void> _save(String familyId, CareCostSettings s) async {
    final l10n = AppLocalizations.of(context);
    final sharers = [
      for (final a in s.adults)
        if ((_sharers ?? s.sharers.toSet()).contains(a.userId)) a.userId
    ];
    if (sharers.isEmpty) {
      setState(() => _error = l10n.careCostPickSharer);
      return;
    }
    List<int>? weights;
    if (_percent ?? s.weights != null) {
      weights = [for (final id in sharers) int.tryParse(_weight(id, s, sharers.length).text.trim()) ?? -1];
      if (weights.any((w) => w < 0 || w > 100) || weights.fold<int>(0, (a, b) => a + b) != 100) {
        setState(() => _error = l10n.careCostPercentInvalid);
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(expensesRepositoryProvider).saveSettings(familyId, widget.personId, sharers: sharers, weights: weights, viewers: [
        for (final v in _viewers ?? s.viewers.toSet())
          if (!sharers.contains(v)) v
      ]);
      ref.invalidate(careCostSettingsProvider((familyId, widget.personId)));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.careCostSaved)));
        Navigator.of(context).maybePop();
      }
    } catch (e) {
      if (mounted) setState(() => _error = apiErrorText(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final person = ref.watch(familyProvider(familyId)).value?.elders.where((e) => e.id == widget.personId).firstOrNull;
    final name = person == null ? '' : personName(l10n, person);
    final data = ref.watch(careCostSettingsProvider((familyId, widget.personId)));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.careCostSettingsTitle(name))),
      body: data.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(careCostSettingsProvider((familyId, widget.personId)))),
        data: (s) {
          final sharers = _sharers ?? s.sharers.toSet();
          final viewers = _viewers ?? s.viewers.toSet();
          final percent = _percent ?? s.weights != null;
          final count = sharers.length.clamp(1, 99);
          return ListView(
            key: const Key('careSettings'),
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xxl),
            children: [
              HallySectionHeader(title: l10n.careCostWhoShares, color: HallyModule.calendar),
              Card(
                child: Column(
                  children: [
                    for (final a in s.adults)
                      CheckboxListTile(
                        key: Key('careSettings.sharer.${a.userId}'),
                        value: sharers.contains(a.userId),
                        title: Text(a.name),
                        secondary: percent && sharers.contains(a.userId)
                            ? SizedBox(
                                width: 72,
                                child: TextField(
                                  key: Key('careSettings.weight.${a.userId}'),
                                  controller: _weight(a.userId, s, count),
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                  textAlign: TextAlign.end,
                                  decoration: const InputDecoration(suffixText: '%', isDense: true),
                                ),
                              )
                            : null,
                        onChanged: (on) => setState(() => _sharers = {...sharers}..let((x) => on == true ? x.add(a.userId) : x.remove(a.userId))),
                      ),
                  ],
                ),
              ),
              HallySectionHeader(title: l10n.careCostHowSplit, color: HallyModule.calendar),
              SegmentedButton<bool>(
                key: const Key('careSettings.split'),
                segments: [
                  ButtonSegment(value: false, label: HallySegmentLabel(l10n.careCostEqual)),
                  ButtonSegment(value: true, label: HallySegmentLabel(l10n.careCostPercent)),
                ],
                selected: {percent},
                onSelectionChanged: (v) => setState(() => _percent = v.first),
              ),
              const SizedBox(height: HallySpace.xs),
              Text(percent ? l10n.careCostPercentHint : l10n.careCostEqualHint, style: theme.textTheme.bodySmall),
              HallySectionHeader(title: l10n.careCostWhoSees, color: HallyModule.calendar),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(HallyIcons.check),
                      title: Text(l10n.careCostSharersSee(s.adults.where((a) => sharers.contains(a.userId)).map((a) => a.name.split(' ').first).join(', '))),
                    ),
                    for (final a in s.adults.where((a) => !sharers.contains(a.userId)))
                      SwitchListTile(
                        key: Key('careSettings.viewer.${a.userId}'),
                        value: viewers.contains(a.userId),
                        title: Text(l10n.careCostCanSee(a.name.split(' ').first)),
                        subtitle: Text(l10n.careCostCanSeeHint),
                        onChanged: (on) => setState(() => _viewers = {...viewers}..let((x) => on ? x.add(a.userId) : x.remove(a.userId))),
                      ),
                    ListTile(leading: const Icon(HallyIcons.lock), title: Text(l10n.careCostNeverSee)),
                  ],
                ),
              ),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.expensesNoMoneyMoves, style: theme.textTheme.bodySmall),
              if (_error != null) ...[
                const SizedBox(height: HallySpace.sm),
                Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
              ],
              const SizedBox(height: HallySpace.md),
              FilledButton(key: const Key('careSettings.save'), onPressed: _busy ? null : () => _save(familyId, s), child: Text(l10n.eventSave)),
            ],
          );
        },
      ),
    );
  }
}

extension _Let<T> on T {
  T let(void Function(T) fn) {
    fn(this);
    return this;
  }
}
