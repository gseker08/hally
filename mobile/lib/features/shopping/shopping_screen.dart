import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../expenses/expenses_repository.dart';
import '../expenses/expenses_screen.dart' show expenseMoney, parseExpenseAmount, expenseCategoryIcon, expenseCategoryLabel;
import '../family/children.dart';
import '../family/family_repository.dart';
import 'shopping_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// The family's shared shopping list: type to add (several at once with commas or new lines), tick to buy. With a
/// relative ("Yakınım") the chips filter to the household or one relative's needs: "Ben alırım" says who is bringing
/// it, and ticking a relative's need offers to write its cost ("Masrafa ekle").
class ShoppingScreen extends ConsumerStatefulWidget {
  const ShoppingScreen({super.key, this.person});

  /// "all", "home" or a relative's id to start with; null follows the chosen care profile.
  final String? person;

  @override
  ConsumerState<ShoppingScreen> createState() => _ShoppingScreenState();
}

class _ShoppingScreenState extends ConsumerState<ShoppingScreen> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _adding = false;
  bool _showChecked = false;
  String? _person;

  String _filterFor(String familyId) => _person ?? widget.person ?? ref.read(activeElderProvider(familyId))?.id ?? 'all';

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _snack(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _add(String familyId, String? personId) async {
    final l10n = AppLocalizations.of(context);
    final text = _input.text.trim();
    if (text.isEmpty || _adding) return;
    setState(() => _adding = true);
    try {
      final result = await ref.read(shoppingProvider(familyId).notifier).add(text, forPersonId: personId);
      _input.clear();
      if (result.alreadyOnList.isNotEmpty) {
        _snack(l10n.shoppingAlreadyOnList(result.alreadyOnList.map((i) => i.text).join(', ')));
      }
    } catch (e) {
      _snack(apiErrorText(l10n, e));
    } finally {
      if (mounted) setState(() => _adding = false);
      _focus.requestFocus();
    }
  }

  Future<void> _headingOut(String familyId) async {
    final l10n = AppLocalizations.of(context);
    try {
      final sent = await ref.read(shoppingRepositoryProvider).headingOut(familyId);
      _snack(sent ? l10n.shoppingHeadingOutSent : l10n.shoppingHeadingOutAlready);
    } catch (e) {
      _snack(apiErrorText(l10n, e));
    }
  }

  Future<void> _take(String familyId, ShoppingItem item, {bool take = true}) async {
    final l10n = AppLocalizations.of(context);
    if (take) HallyHaptics.done();
    try {
      await ref.read(shoppingProvider(familyId).notifier).take(item.id, take: take);
    } catch (e) {
      _snack(e is ApiException && e.code == 'shopping.already_taken' ? l10n.shoppingAlreadyTaken : apiErrorText(l10n, e));
      ref.read(shoppingProvider(familyId).notifier).refresh();
    }
  }

  /// Ticking a relative's need: bought, and (for a parent) "Bakım masrafına ekleyelim mi?".
  Future<void> _toggle(String familyId, ShoppingItem item, ChildProfile? person) async {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(shoppingProvider(familyId).notifier);
    try {
      await controller.toggle(item);
    } catch (_) {
      _snack(l10n.errorGeneric);
      return;
    }
    if (!item.isChecked && person != null && !ref.read(isCaregiverProvider) && mounted) {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _BoughtSheet(familyId: familyId, item: item, person: person),
      );
      controller.refresh();
    }
  }

  Future<void> _editQuantity(String familyId, ShoppingItem item) async {
    final l10n = AppLocalizations.of(context);
    final value = await showDialog<String>(context: context, builder: (_) => _QuantityDialog(item: item));
    if (value == null) return;
    try {
      await ref.read(shoppingProvider(familyId).notifier).edit(item.id, quantity: value.trim());
    } catch (e) {
      _snack(apiErrorText(l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final me = ref.watch(meProvider).value;
    final familyId = me?.primaryFamily?.id;
    if (me == null || familyId == null) return const Scaffold(body: HallyLoading());
    final list = ref.watch(shoppingProvider(familyId));
    final controller = ref.read(shoppingProvider(familyId).notifier);
    final elders = ref.watch(familyProvider(familyId)).value?.elders ?? const <ChildProfile>[];
    var filter = _filterFor(familyId);
    if (filter != 'all' && filter != 'home' && !elders.any((e) => e.id == filter)) filter = 'all';
    final person = elders.where((e) => e.id == filter).firstOrNull;
    ChildProfile? personOf(ShoppingItem i) => i.forPersonId == null ? null : elders.where((e) => e.id == i.forPersonId).firstOrNull;
    bool shows(ShoppingItem i) => switch (filter) {
          'all' => true,
          'home' => i.forPersonId == null,
          _ => i.forPersonId == filter,
        };

    String subtitleOf(ShoppingItem item) {
      final p = personOf(item);
      final parts = <String>[
        if (filter == 'all' && p != null) l10n.shoppingForPerson(personName(l10n, p)),
        if (item.isChecked) ...[
          if (item.checkedByName != null) l10n.shoppingBoughtBy(item.checkedByName!.split(' ').first),
          if (item.expenseAmount != null) l10n.shoppingCostAdded(expenseMoney(context).format(item.expenseAmount)),
        ] else ...[
          if (item.addedByName != null) l10n.shoppingAddedBy(item.addedByName!.split(' ').first),
          if (item.takenByUserId == me.id) l10n.shoppingTakenByMe else if (item.takenByName != null) l10n.shoppingTakenBy(item.takenByName!.split(' ').first),
        ],
      ];
      return parts.join(' · ');
    }

    Widget? trailingOf(ShoppingItem item) {
      if (item.isChecked) return null;
      if (item.forPersonId == null) {
        return ActionChip(key: Key('shopping.qty.${item.id}'), label: Text(item.quantity ?? '+'), onPressed: () => _editQuantity(familyId, item));
      }
      if (!item.isTaken) {
        return FilledButton(
          key: Key('shopping.take.${item.id}'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: HallySpace.md)),
          onPressed: () => _take(familyId, item),
          child: Text(l10n.shoppingTake),
        );
      }
      if (item.takenByUserId == me.id) {
        return TextButton(
          key: Key('shopping.release.${item.id}'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => _take(familyId, item, take: false),
          child: Text(l10n.shoppingRelease),
        );
      }
      return CircleAvatar(
        radius: 16,
        backgroundColor: HallyColors.softOf(HallyModule.calendar, theme.brightness),
        child: Text((item.takenByName ?? '?').characters.first, style: theme.textTheme.labelLarge),
      );
    }

    Widget tile(ShoppingItem item) => Dismissible(
          key: Key('shopping.item.${item.id}'),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: HallySpace.lg),
            color: theme.colorScheme.surfaceContainerHighest,
            child: const Icon(HallyIcons.trash),
          ),
          onDismissed: (_) => controller.delete(item.id).catchError((_) => _snack(l10n.errorGeneric)),
          child: CheckboxListTile(
            key: Key('shopping.check.${item.id}'),
            value: item.isChecked,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: HallyColors.mint,
            onChanged: (on) {
              if (on == true) HallyHaptics.done();
              if (item.forPersonId != null) {
                _toggle(familyId, item, personOf(item));
              } else {
                controller.toggle(item).catchError((_) => _snack(l10n.errorGeneric));
              }
            },
            title: Text.rich(
              TextSpan(children: [
                TextSpan(text: item.quantity != null && item.forPersonId != null ? '${item.text} · ${item.quantity}' : item.text),
                if (item.neededToday && !item.isChecked)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Container(
                      margin: const EdgeInsets.only(left: HallySpace.sm),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.apricot, theme.brightness), borderRadius: BorderRadius.circular(10)),
                      child: Text(l10n.shoppingToday,
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: HallyColors.readableOn(HallyColors.apricot, theme.brightness), fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]),
              style: item.isChecked
                  ? theme.textTheme.bodyLarge?.copyWith(decoration: TextDecoration.lineThrough, color: theme.colorScheme.onSurfaceVariant)
                  : theme.textTheme.bodyLarge,
            ),
            subtitle: subtitleOf(item).isEmpty ? null : Text(subtitleOf(item)),
            secondary: trailingOf(item),
          ),
        );

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.shoppingTitle),
        actions: [
          IconButton(
            key: const Key('shopping.headingOut'),
            tooltip: l10n.shoppingHeadingOut,
            icon: const Icon(HallyIcons.personSimpleWalk),
            onPressed: () => _headingOut(familyId),
          ),
        ],
      ),
      body: Column(
        children: [
          if (elders.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
              child: Row(
                children: [
                  for (final (k, label) in [('all', l10n.shoppingFilterAll), ('home', l10n.shoppingFilterHome)])
                    Padding(
                      padding: const EdgeInsets.only(right: HallySpace.sm),
                      child:
                          ChoiceChip(key: Key('shopping.filter.$k'), label: Text(label), selected: filter == k, onSelected: (_) => setState(() => _person = k)),
                    ),
                  for (final e in elders)
                    Padding(
                      padding: const EdgeInsets.only(right: HallySpace.sm),
                      child: ChoiceChip(
                        key: Key('shopping.filter.${e.id}'),
                        avatar: ChildBadge(child: e, size: 22),
                        showCheckmark: false,
                        label: Text(personName(l10n, e)),
                        selected: filter == e.id,
                        onSelected: (_) => setState(() => _person = e.id),
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.sm),
            child: TextField(
              key: const Key('shopping.input'),
              controller: _input,
              focusNode: _focus,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.sentences,
              onSubmitted: (_) => _add(familyId, person?.id),
              decoration: InputDecoration(
                hintText: person == null ? l10n.shoppingHint : l10n.shoppingForHint(personName(l10n, person)),
                prefixIcon: const Icon(HallyIcons.shoppingCartSimple),
                suffixIcon: IconButton(
                  key: const Key('shopping.add'),
                  tooltip: l10n.shoppingAdd,
                  onPressed: _adding ? null : () => _add(familyId, person?.id),
                  icon: const Icon(HallyIcons.arrowUp),
                ),
              ),
            ),
          ),
          Expanded(
            child: list.when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(shoppingProvider(familyId))),
              data: (all) {
                final data = ShoppingList(open: all.open.where(shows).toList(), checked: all.checked.where(shows).toList());
                // A relative's list: nobody yet first, then who is bringing what.
                final free = person == null ? const <ShoppingItem>[] : data.open.where((i) => !i.isTaken).toList();
                final taken = person == null ? const <ShoppingItem>[] : data.open.where((i) => i.isTaken).toList();
                return data.open.isEmpty && data.checked.isEmpty
                    ? HallyEmptyState(
                        icon: HallyIcons.basket,
                        title: person == null ? l10n.shoppingEmpty : l10n.shoppingPersonEmpty(personName(l10n, person)),
                        body: person == null ? l10n.shoppingEmptyBody : l10n.shoppingPersonEmptyBody)
                    : RefreshIndicator(
                        onRefresh: controller.refresh,
                        child: ListView(
                          padding: const EdgeInsets.only(bottom: HallySpace.xxl),
                          children: [
                            if (data.open.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(HallySpace.md),
                                child: Text(l10n.shoppingAllDone, style: theme.textTheme.titleMedium?.copyWith(color: HallyColors.accent(HallyColors.mintDeep, theme.brightness))),
                              ),
                            if (person == null)
                              for (final item in data.open) tile(item)
                            else ...[
                              if (free.isNotEmpty) ...[
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
                                  child: HallySectionHeader(
                                      key: const Key('shopping.section.free'), title: l10n.shoppingNoTaker, color: HallyColors.apricot, count: free.length),
                                ),
                                for (final item in free) tile(item),
                              ],
                              if (taken.isNotEmpty) ...[
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
                                  child: HallySectionHeader(
                                      key: const Key('shopping.section.taken'), title: l10n.shoppingToBuy, color: HallyModule.calendar, count: taken.length),
                                ),
                                for (final item in taken) tile(item),
                              ],
                            ],
                            if (data.checked.isNotEmpty) ...[
                              const Divider(),
                              ListTile(
                                key: const Key('shopping.checkedHeader'),
                                title: Text(l10n.shoppingBought(data.checked.length), style: theme.textTheme.labelLarge),
                                leading: Icon(_showChecked ? HallyIcons.caretUp : HallyIcons.caretDown),
                                onTap: () => setState(() => _showChecked = !_showChecked),
                                trailing: TextButton(
                                  key: const Key('shopping.clear'),
                                  onPressed: () => controller.clearChecked().catchError((_) => _snack(l10n.errorGeneric)),
                                  child: Text(l10n.shoppingClear),
                                ),
                              ),
                              if (_showChecked || person != null)
                                for (final item in data.checked) tile(item),
                            ],
                          ],
                        ),
                      );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Owns its text controller, so the controller lives as long as the dialog's closing animation.
class _QuantityDialog extends StatefulWidget {
  const _QuantityDialog({required this.item});

  final ShoppingItem item;

  @override
  State<_QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<_QuantityDialog> {
  late final _controller = TextEditingController(text: widget.item.quantity ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.item.text),
      content: TextField(
        key: const Key('shopping.quantity'),
        controller: _controller,
        autofocus: true,
        maxLength: 20,
        decoration: InputDecoration(labelText: l10n.shoppingQuantity, hintText: l10n.shoppingQuantityHint),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
        TextButton(key: const Key('shopping.quantitySave'), onPressed: () => Navigator.pop(context, _controller.text), child: Text(l10n.eventSave)),
      ],
    );
  }
}

/// "Islak mendil alındı ✓ · Bakım masrafına ekleyelim mi?": the amount (optional) goes to the relative's care costs,
/// split between the siblings in their cost settings.
class _BoughtSheet extends ConsumerStatefulWidget {
  const _BoughtSheet({required this.familyId, required this.item, required this.person});

  final String familyId;
  final ShoppingItem item;
  final ChildProfile person;

  @override
  ConsumerState<_BoughtSheet> createState() => _BoughtSheetState();
}

class _BoughtSheetState extends ConsumerState<_BoughtSheet> {
  final _amount = TextEditingController();
  late String _category = widget.item.health ? 'Medicine' : 'CareSupplies';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final amount = parseExpenseAmount(_amount.text);
    if (amount == null) {
      setState(() => _error = l10n.expensesAmountInvalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(expensesRepositoryProvider)
          .add(widget.familyId, title: widget.item.text, amount: amount, category: _category, childId: widget.person.id, shoppingItemId: widget.item.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(l10n, e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = personName(l10n, widget.person);
    final settings = ref.watch(careCostSettingsProvider((widget.familyId, widget.person.id))).value;
    final sharers = settings == null ? '' : settings.adults.where((a) => settings.sharers.contains(a.userId)).map((a) => a.name.split(' ').first).join(', ');
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          key: const Key('shopping.bought'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.shoppingBoughtTitle(widget.item.text), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: HallySpace.xs),
            Text(l10n.shoppingBoughtNote(name), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            Text(l10n.shoppingAddCostQuestion, style: theme.textTheme.titleSmall),
            const SizedBox(height: HallySpace.xs),
            TextField(
              key: const Key('shopping.costAmount'),
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: l10n.expensesAmount, prefixText: '₺ '),
            ),
            const SizedBox(height: HallySpace.sm),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.xs,
              children: [
                for (final c in const ['CareSupplies', 'Medicine', 'Food'])
                  ChoiceChip(
                    key: Key('shopping.costCat.$c'),
                    avatar: Icon(expenseCategoryIcon(c), size: 18),
                    label: Text(expenseCategoryLabel(l10n, c, care: true)),
                    selected: _category == c,
                    onSelected: (_) => setState(() => _category = c),
                  ),
              ],
            ),
            if (sharers.isNotEmpty) ...[
              const SizedBox(height: HallySpace.sm),
              Text(l10n.shoppingCostSharers(sharers), style: theme.textTheme.bodySmall),
            ],
            if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness))),
            const SizedBox(height: HallySpace.md),
            FilledButton(key: const Key('shopping.costSave'), onPressed: _busy ? null : _save, child: Text(l10n.shoppingAddCost)),
            const SizedBox(height: HallySpace.sm),
            OutlinedButton(
              key: const Key('shopping.costSkip'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.shoppingJustBought),
            ),
          ],
        ),
      ),
    );
  }
}
