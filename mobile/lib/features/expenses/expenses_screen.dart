import 'package:flutter/material.dart';
import '../../core/design/sheet_close.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'expenses_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

const expenseCategories = ['School', 'Health', 'Clothes', 'Activity', 'Food', 'Other'];

/// A relative's care costs: carer, medicines, supplies, doctor/hospital (Health), market (Food), other.
const careCategories = ['CareStaff', 'Medicine', 'CareSupplies', 'Health', 'Food', 'Other'];

String expenseCategoryLabel(AppLocalizations l10n, String c, {bool care = false}) => switch (c) {
      'School' => l10n.expensesCatSchool,
      'Health' => care ? l10n.expensesCatDoctor : l10n.expensesCatHealth,
      'Clothes' => l10n.expensesCatClothes,
      'Activity' => l10n.expensesCatActivity,
      'Food' => care ? l10n.expensesCatMarket : l10n.expensesCatFood,
      'Medicine' => l10n.expensesCatMedicine,
      'CareSupplies' => l10n.expensesCatCareSupplies,
      'CareStaff' => l10n.expensesCatCareStaff,
      _ => l10n.expensesCatOther,
    };

IconData expenseCategoryIcon(String c) => switch (c) {
      'School' => HallyIcons.graduationCap,
      'Health' => HallyIcons.hospital,
      'Clothes' => HallyIcons.tShirt,
      'Activity' => HallyIcons.soccerBall,
      'Food' => HallyIcons.forkKnife,
      'Medicine' => HallyIcons.pill,
      'CareSupplies' => HallyIcons.basket,
      'CareStaff' => HallyIcons.handHeart,
      _ => HallyIcons.receipt,
    };

/// One pastel per category for the bars (module colours, never red).
Color expenseCategoryColor(String c) => switch (c) {
      'CareStaff' => HallyModule.calendar,
      'Medicine' => HallyModule.medications,
      'CareSupplies' => HallyColors.mint,
      'Health' => HallyModule.health,
      'School' => HallyModule.study,
      'Food' => HallyModule.shopping,
      _ => HallyColors.mint,
    };

NumberFormat expenseMoney(BuildContext context) =>
    NumberFormat.currency(locale: Localizations.localeOf(context).toLanguageTag(), symbol: '₺', decimalDigits: 2);

String expenseMonthKey(DateTime m) => '${m.year.toString().padLeft(4, '0')}-${m.month.toString().padLeft(2, '0')}';

/// Shared costs: who paid what this month, each one's share and who owes whom. With a relative ("Yakınım") the chips on
/// top filter to the household or to one relative's care costs, shared between the siblings chosen for them.
class ExpensesScreen extends ConsumerStatefulWidget {
  const ExpensesScreen({super.key, this.person});

  /// "all", "home" or a relative's id to start with; null follows the chosen care profile.
  final String? person;

  @override
  ConsumerState<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends ConsumerState<ExpensesScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  String? _person;

  String _personFor(String familyId) => _person ?? widget.person ?? ref.read(activeElderProvider(familyId))?.id ?? 'all';

  Future<void> _act(String familyId, Future<void> Function(ExpensesRepository repo) action) async {
    try {
      await action(ref.read(expensesRepositoryProvider));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(AppLocalizations.of(context), e))));
    }
    ref.invalidate(expenseMonthProvider((familyId, expenseMonthKey(_month), _personFor(familyId))));
  }

  Future<void> _settle(String familyId, SettleSuggestion s, String? personId) async {
    final l10n = AppLocalizations.of(context);
    final money = expenseMoney(context);
    final amount = TextEditingController(text: s.amount.toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        // Scrolls instead of overflowing on short screens, with the keyboard open or large text.
        scrollable: true,
        title: Text(l10n.expensesSettleTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.expensesOwes(s.fromName, s.toName, money.format(s.amount))),
            TextField(
              key: const Key('expenses.settleAmount'),
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: l10n.expensesAmount),
            ),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.expensesNoMoneyMoves, style: Theme.of(ctx).textTheme.bodySmall),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel)),
          FilledButton(key: const Key('expenses.settleSave'), onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.expensesSettle)),
        ],
      ),
    );
    final value = parseExpenseAmount(amount.text);
    amount.dispose();
    if (ok == true && value != null) await _act(familyId, (r) => r.settle(familyId, toUserId: s.toUserId, amount: value, personId: personId));
  }

  Future<void> _stopRepeat(String familyId, Expense e) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(e.title),
        content: Text(l10n.expensesStopRepeatBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel)),
          FilledButton(key: const Key('expenses.stopRepeat'), onPressed: () => Navigator.pop(ctx, true), child: Text(l10n.expensesStopRepeat)),
        ],
      ),
    );
    if (ok == true) await _act(familyId, (r) => r.stopRepeat(familyId, e.id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final me = ref.watch(meProvider).value;
    final familyId = me?.primaryFamily?.id;
    if (me == null || familyId == null) return const Scaffold(body: HallyLoading());
    final elders = ref.watch(familyProvider(familyId)).value?.elders ?? const <ChildProfile>[];
    var person = _personFor(familyId);
    if (person != 'all' && person != 'home' && !elders.any((e) => e.id == person)) person = 'all';
    final elder = elders.where((e) => e.id == person).firstOrNull;
    final key = (familyId, expenseMonthKey(_month), person);
    final data = ref.watch(expenseMonthProvider(key));
    final money = expenseMoney(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final now = DateTime.now();
    final isThisMonth = _month.year == now.year && _month.month == now.month;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.expensesTitle),
        actions: [
          if (elder != null)
            IconButton(
              key: const Key('expenses.settings'),
              tooltip: l10n.careCostSettings,
              icon: const Icon(HallyIcons.slidersHorizontal),
              onPressed: () => context.push('/expenses/settings/${elder.id}'),
            ),
        ],
      ),
      // Someone this page is closed to (a caregiver, a relative) gets no add button.
      floatingActionButton: data.error is ApiException && (data.error! as ApiException).status == 403
          ? null
          : FloatingActionButton.extended(
            key: const Key('expenses.add'),
            onPressed: () async {
              final m = data.value;
              final added = await showAddExpenseSheet(context,
                  familyId: familyId,
                  meId: me.id,
                  adults: m?.balances ?? const [],
                  elders: elders,
                  personId: elder?.id,
                  initialDate: isThisMonth ? DateTime(now.year, now.month, now.day) : _month);
              if (added != null && mounted) setState(() => _month = DateTime(added.year, added.month));
              ref.invalidate(expenseMonthProvider((familyId, expenseMonthKey(_month), person)));
            },
            icon: const Icon(HallyIcons.plus),
            label: Text(l10n.expensesAdd),
          ),
      body: Column(
        children: [
          if (elders.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
              child: Row(
                children: [
                  for (final (k, label) in [('all', l10n.expensesFilterAll), ('home', l10n.expensesFilterHome)])
                    Padding(
                      padding: const EdgeInsets.only(right: HallySpace.sm),
                      child:
                          ChoiceChip(key: Key('expenses.filter.$k'), label: Text(label), selected: person == k, onSelected: (_) => setState(() => _person = k)),
                    ),
                  for (final e in elders)
                    Padding(
                      padding: const EdgeInsets.only(right: HallySpace.sm),
                      child: ChoiceChip(
                        key: Key('expenses.filter.${e.id}'),
                        avatar: ChildBadge(child: e, size: 22),
                        showCheckmark: false,
                        label: Text(personName(l10n, e)),
                        selected: person == e.id,
                        onSelected: (_) => setState(() => _person = e.id),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: data.when(
              loading: () => const HallyLoading(),
              error: (e, __) => e is ApiException && e.status == 404
                  ? HallyEmptyState(icon: HallyIcons.lock, title: l10n.expensesPersonHidden, body: l10n.expensesPersonHiddenBody)
                  : HallyErrorState(error: e, onRetry: () => ref.invalidate(expenseMonthProvider(key))),
              data: (m) {
                final suggestions = m.allSuggestions;
                final care = elder != null;
                final ink = theme.colorScheme.onSurface;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 120),
                  children: [
                    Row(
                      children: [
                        IconButton(
                          key: const Key('expenses.prev'),
                          onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
                          icon: const Icon(HallyIcons.caretLeft),
                        ),
                        Expanded(child: Text(DateFormat.yMMMM(locale).format(_month), textAlign: TextAlign.center, style: theme.textTheme.titleMedium)),
                        IconButton(
                          key: const Key('expenses.next'),
                          onPressed: isThisMonth ? null : () => setState(() => _month = DateTime(_month.year, _month.month + 1)),
                          icon: const Icon(HallyIcons.caretRight),
                        ),
                      ],
                    ),
                    Card(
                      color: HallyColors.softOf(HallyColors.mint, theme.brightness),
                      child: Padding(
                        padding: const EdgeInsets.all(HallySpace.lg),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(money.format(m.total),
                                key: const Key('expenses.total'), style: theme.textTheme.headlineSmall?.copyWith(color: ink, fontWeight: FontWeight.w700)),
                            Text(care ? l10n.careCostMonthTotal : l10n.expensesMonthTotal,
                                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                            if (care && m.byCategory.isNotEmpty) ...[
                              const SizedBox(height: HallySpace.sm),
                              CategoryBars(byCategory: m.byCategory, care: true),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: HallySpace.sm),
                    Card(
                      color: HallyColors.softOf(HallyModule.calendar, theme.brightness),
                      child: Padding(
                        padding: const EdgeInsets.all(HallySpace.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (m.balances.length < 2)
                              Text(l10n.expensesSolo, style: theme.textTheme.bodyMedium?.copyWith(color: ink))
                            else if (suggestions.isEmpty)
                              Text(l10n.expensesAllSquare, key: const Key('expenses.square'), style: theme.textTheme.bodyMedium?.copyWith(color: ink))
                            else
                              for (final (i, s) in suggestions.indexed)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: HallySpace.xs),
                                  child: Text(l10n.expensesOwes(s.fromName, s.toName, money.format(s.amount)),
                                      key: Key(i == 0 ? 'expenses.suggestion' : 'expenses.suggestion.$i'),
                                      style: theme.textTheme.titleSmall?.copyWith(color: ink)),
                                ),
                            if (care && m.balances.length > 1)
                              Text(l10n.careCostSplitNote(m.balances.length),
                                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                            if (suggestions.any((s) => s.fromUserId == me.id)) ...[
                              const SizedBox(height: HallySpace.sm),
                              FilledButton.icon(
                                key: const Key('expenses.settle'),
                                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                                onPressed: () => _settle(familyId, suggestions.firstWhere((s) => s.fromUserId == me.id), elder?.id),
                                icon: const Icon(HallyIcons.handshake),
                                label: Text(l10n.expensesSettle),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (care)
                      Padding(
                        padding: const EdgeInsets.only(top: HallySpace.xs),
                        child: OutlinedButton.icon(
                          key: const Key('expenses.summary'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                          onPressed: () => context.push('/expenses/summary/${elder.id}?month=${expenseMonthKey(_month)}'),
                          icon: const Icon(HallyIcons.chartBar),
                          label: Text(l10n.careCostSummary),
                        ),
                      )
                    else if (m.byCategory.isNotEmpty) ...[
                      const SizedBox(height: HallySpace.sm),
                      Wrap(
                        spacing: HallySpace.sm,
                        runSpacing: HallySpace.xs,
                        children: [
                          for (final e in m.byCategory.entries)
                            Chip(
                                avatar: Icon(expenseCategoryIcon(e.key), size: 18),
                                label: Text('${expenseCategoryLabel(l10n, e.key)} ${money.format(e.value)}')),
                        ],
                      ),
                    ],
                    const SizedBox(height: HallySpace.md),
                    if (m.expenses.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: HallySpace.sm), child: Text(l10n.expensesNone)),
                    for (final e in m.expenses)
                      Dismissible(
                        key: Key('expenses.item.${e.id}'),
                        direction: DismissDirection.endToStart,
                        background: _deleteBackground(),
                        onDismissed: (_) => _act(familyId, (r) => r.delete(familyId, e.id)),
                        child: Card(
                          child: ListTile(
                            leading: HallyIconBadge(icon: expenseCategoryIcon(e.category), color: expenseCategoryColor(e.category)),
                            title: Text(e.title),
                            subtitle: Text([
                              DateFormat.MMMd(locale).format(e.date),
                              if (person == 'all' && e.personId != null)
                                if (elders.where((p) => p.id == e.personId).firstOrNull case final p?) personName(l10n, p),
                              l10n.expensesPaidByLine(e.paidByName ?? '?', money.format(e.myShare)),
                              if (e.repeats) l10n.expensesRepeats,
                            ].join(' · ')),
                            trailing: Text(money.format(e.amount), style: theme.textTheme.titleSmall),
                            onTap: e.repeatMonthly || e.repeatOfId != null ? () => _stopRepeat(familyId, e) : null,
                          ),
                        ),
                      ),
                    if (m.settlements.isNotEmpty) ...[
                      const SizedBox(height: HallySpace.md),
                      Text(l10n.expensesPayments, style: theme.textTheme.titleMedium),
                      for (final p in m.settlements)
                        Dismissible(
                          key: Key('expenses.settlement.${p.id}'),
                          direction: DismissDirection.endToStart,
                          background: _deleteBackground(),
                          onDismissed: (_) => _act(familyId, (r) => r.deleteSettlement(familyId, p.id)),
                          child: ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(HallyIcons.handshake, color: HallyColors.accent(HallyColors.mintDeep, Theme.of(context).brightness)),
                            title: Text('${p.fromName ?? '?'} → ${p.toName ?? '?'}'),
                            subtitle: Text(DateFormat.MMMd(locale).format(p.date)),
                            trailing: Text(money.format(p.amount), style: theme.textTheme.titleSmall),
                          ),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _deleteBackground() => Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
        child: Icon(HallyIcons.trash, color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
}

/// Horizontal bars per category, biggest first.
class CategoryBars extends StatelessWidget {
  const CategoryBars({super.key, required this.byCategory, this.care = false});

  final Map<String, double> byCategory;
  final bool care;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final money = expenseMoney(context);
    final entries = byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final max = entries.isEmpty ? 1.0 : entries.first.value;
    return Column(
      children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Icon(expenseCategoryIcon(e.key), size: 18, color: theme.colorScheme.onSurface),
                const SizedBox(width: HallySpace.xs),
                SizedBox(
                    width: 104,
                    child: Text(expenseCategoryLabel(l10n, e.key, care: care),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface))),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: max <= 0 ? 0 : e.value / max,
                      minHeight: 10,
                      color: HallyColors.readableOn(expenseCategoryColor(e.key), theme.brightness),
                      backgroundColor: theme.colorScheme.surface.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                const SizedBox(width: HallySpace.sm),
                HallyRowAmount(money.format(e.value), style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurface)),
              ],
            ),
          ),
      ],
    );
  }
}

/// "12,50", "12.5" or "1.250,00" to a positive amount with at most 2 decimals; null when invalid.
double? parseExpenseAmount(String text) {
  var t = text.trim().replaceAll(' ', '');
  if (t.contains(',')) t = t.replaceAll('.', '').replaceAll(',', '.');
  final v = double.tryParse(t);
  if (v == null || v <= 0 || v > 1000000) return null;
  return (v * 100).roundToDouble() / 100;
}

/// Add an expense. [elders] lets it be for a relative ([personId] picked at first). Returns its date when saved.
Future<DateTime?> showAddExpenseSheet(BuildContext context,
        {required String familyId,
        required String meId,
        required List<ExpenseBalance> adults,
        required DateTime initialDate,
        List<ChildProfile> elders = const [],
        String? personId}) =>
    showModalBottomSheet<DateTime>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => withSheetClose(
          sheetContext, _AddExpenseSheet(familyId: familyId, meId: meId, adults: adults, initialDate: initialDate, elders: elders, personId: personId)),
    );

class _AddExpenseSheet extends ConsumerStatefulWidget {
  const _AddExpenseSheet({required this.familyId, required this.meId, required this.adults, required this.initialDate, this.elders = const [], this.personId});

  final String familyId;
  final String meId;
  final List<ExpenseBalance> adults;
  final DateTime initialDate;
  final List<ChildProfile> elders;
  final String? personId;

  @override
  ConsumerState<_AddExpenseSheet> createState() => _AddExpenseSheetState();
}

class _AddExpenseSheetState extends ConsumerState<_AddExpenseSheet> {
  final _title = TextEditingController();
  final _amount = TextEditingController();
  late String? _personId = widget.personId;
  late String _category = widget.personId == null ? 'Other' : 'CareStaff';
  late String _paidBy = widget.meId;
  late DateTime _date = widget.initialDate;
  bool _repeat = false;

  /// The relative's sharers, changed for this cost only; null = the settings as they are.
  Set<String>? _sharers;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _amount.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save(CareCostSettings? settings) async {
    final l10n = AppLocalizations.of(context);
    final title = _title.text.trim();
    final amount = parseExpenseAmount(_amount.text);
    if (title.isEmpty || amount == null) {
      setState(() => _error = title.isEmpty ? l10n.pointsTitleRequired : l10n.expensesAmountInvalid);
      return;
    }
    if (_sharers != null && _sharers!.isEmpty) {
      setState(() => _error = l10n.careCostPickSharer);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(expensesRepositoryProvider).add(widget.familyId,
          title: title,
          amount: amount,
          category: _category,
          date: _date,
          paidByUserId: _paidBy,
          childId: _personId,
          sharedWith: _sharers == null || settings == null || _sameAs(settings.sharers) ? null : _sharers!.toList(),
          repeatMonthly: _repeat);
      if (mounted) Navigator.pop(context, _date);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(l10n, e);
        });
      }
    }
  }

  bool _sameAs(List<String> sharers) => _sharers!.length == sharers.length && sharers.every(_sharers!.contains);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final money = expenseMoney(context);
    final care = _personId != null;
    final settings = care ? ref.watch(careCostSettingsProvider((widget.familyId, _personId!))).value : null;
    final adults = settings?.adults ?? widget.adults;
    final sharers = _sharers ?? settings?.sharers.toSet() ?? const <String>{};
    final amount = parseExpenseAmount(_amount.text) ?? 0;
    double shareOf(String id) {
      final list = sharers.toList();
      if (!list.contains(id) || list.isEmpty) return 0;
      final w = _sharers == null && settings?.weights != null ? settings!.weights![settings.sharers.indexOf(id)] : null;
      return w != null ? amount * w / 100 : amount / list.length;
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.elders.isNotEmpty) ...[
              Text(l10n.expensesForWhom, style: theme.textTheme.titleSmall),
              const SizedBox(height: HallySpace.xs),
              Wrap(
                spacing: HallySpace.sm,
                runSpacing: HallySpace.xs,
                children: [
                  ChoiceChip(
                    key: const Key('expenses.for.home'),
                    label: Text(l10n.expensesFilterHome),
                    selected: _personId == null,
                    onSelected: (_) => setState(() {
                      _personId = null;
                      _sharers = null;
                      _repeat = false;
                      if (!expenseCategories.contains(_category)) _category = 'Other';
                    }),
                  ),
                  for (final e in widget.elders)
                    ChoiceChip(
                      key: Key('expenses.for.${e.id}'),
                      avatar: ChildBadge(child: e, size: 22),
                      showCheckmark: false,
                      label: Text(personName(l10n, e)),
                      selected: _personId == e.id,
                      onSelected: (_) => setState(() {
                        _personId = e.id;
                        _sharers = null;
                        if (!careCategories.contains(_category)) _category = 'CareStaff';
                      }),
                    ),
                ],
              ),
              const SizedBox(height: HallySpace.sm),
            ],
            TextField(
              key: const Key('expenses.title'),
              controller: _title,
              maxLength: 80,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l10n.expensesWhat),
            ),
            TextField(
              key: const Key('expenses.amount'),
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: InputDecoration(labelText: l10n.expensesAmount),
            ),
            const SizedBox(height: HallySpace.md),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.xs,
              children: [
                for (final c in care ? careCategories : expenseCategories)
                  ChoiceChip(
                    key: Key('expenses.cat.$c'),
                    avatar: Icon(expenseCategoryIcon(c), size: 18),
                    label: Text(expenseCategoryLabel(l10n, c, care: care)),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
              ],
            ),
            if (adults.length > 1) ...[
              const SizedBox(height: HallySpace.md),
              Text(l10n.expensesPaidBy, style: theme.textTheme.titleSmall),
              Wrap(
                spacing: HallySpace.sm,
                children: [
                  for (final a in adults)
                    ChoiceChip(
                      key: Key('expenses.payer.${a.userId}'),
                      label: Text(a.name),
                      selected: _paidBy == a.userId,
                      onSelected: (_) => setState(() => _paidBy = a.userId),
                    ),
                ],
              ),
            ],
            if (care && settings != null && adults.length > 1) ...[
              const SizedBox(height: HallySpace.md),
              Text(l10n.careCostWhoShares, style: theme.textTheme.titleSmall),
              for (final a in adults)
                CheckboxListTile(
                  key: Key('expenses.sharer.${a.userId}'),
                  contentPadding: EdgeInsets.zero,
                  value: sharers.contains(a.userId),
                  title: Text(a.name),
                  subtitle: sharers.contains(a.userId) ? null : Text(l10n.careCostNotSharing),
                  secondary: sharers.contains(a.userId) && amount > 0 ? Text(money.format(shareOf(a.userId)), style: theme.textTheme.bodySmall) : null,
                  onChanged: (on) => setState(() {
                    final next = {...sharers};
                    on == true ? next.add(a.userId) : next.remove(a.userId);
                    _sharers = next;
                  }),
                ),
            ],
            if (care)
              SwitchListTile(
                key: const Key('expenses.repeat'),
                contentPadding: EdgeInsets.zero,
                value: _repeat,
                title: Text(l10n.expensesRepeat),
                subtitle: Text(l10n.expensesRepeatHint),
                onChanged: (v) => setState(() => _repeat = v),
              ),
            ListTile(
              key: const Key('expenses.date'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(HallyIcons.calendarBlank),
              title: Text(DateFormat.yMMMd(locale).format(_date)),
              onTap: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(now.year - 2), lastDate: now);
                if (picked != null) setState(() => _date = picked);
              },
            ),
            if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
            const SizedBox(height: HallySpace.md),
            FilledButton(key: const Key('expenses.save'), onPressed: _busy ? null : () => _save(settings), child: Text(l10n.eventSave)),
          ],
        ),
      ),
    );
  }
}
