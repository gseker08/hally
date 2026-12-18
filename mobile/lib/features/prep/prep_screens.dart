import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../child_mode/child_mode_repository.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../school/school.dart';
import '../school/school_screens.dart' show BagCard;
import 'prep.dart';
import '../../core/design/time_picker.dart';
import 'package:hally/core/design/icons.dart';

String _locale(BuildContext context) => Localizations.localeOf(context).toLanguageTag();

String _childNames(List<String> ids, List<ChildProfile> children) => [
      for (final c in children)
        if (ids.contains(c.id)) c.firstName
    ].join(', ');

/// "Yüzme çantası · Ela".
String prepListLabel(PrepList l, List<ChildProfile> children) {
  final names = _childNames(l.childIds, children);
  return names.isEmpty ? l.title : '${l.title} · $names';
}

Future<void> _guard(BuildContext context, Future<void> Function() fn) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await fn();
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
  }
}

/// "Şablonu sil?" with the template's name. True when the parent confirmed.
Future<bool?> confirmDeletePrepTemplate(BuildContext context, String title) {
  final l10n = AppLocalizations.of(context);
  return showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title.isEmpty ? l10n.prepDelete : l10n.prepDeleteNamed(title)),
      content: Text(l10n.prepDeleteBody),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l10n.cancel)),
        FilledButton(key: const Key('prep.deleteConfirm'), onPressed: () => Navigator.pop(c, true), child: Text(l10n.prepDelete)),
      ],
    ),
  );
}

/// Templates swiped away, hidden at once while the server deletes them (a dismissed row must leave the tree).
final _removedTemplatesProvider = StateProvider.autoDispose<Set<String>>((ref) => const {});

Future<void> _deleteTemplate(BuildContext context, WidgetRef ref, String familyId, String id) async {
  ref.read(_removedTemplatesProvider.notifier).update((s) => {...s, id});
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(prepRepositoryProvider).deleteTemplate(familyId, id);
    messenger.showSnackBar(SnackBar(content: Text(l10n.prepDeleted)));
  } catch (_) {
    // Not deleted: show the row again.
    ref.read(_removedTemplatesProvider.notifier).update((s) => {...s}..remove(id));
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
  }
  ref.invalidate(prepTemplatesProvider(familyId));
  ref.invalidate(prepListsProvider);
}

/// Ailem → Hazırlık listeleri: tomorrow's open lists on top, then the templates.
class PrepScreen extends ConsumerWidget {
  const PrepScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final caregiver = ref.watch(isCaregiverProvider);
    final children = watchPeople(ref, familyId);
    final templates = ref.watch(prepTemplatesProvider(familyId));
    final removed = ref.watch(_removedTemplatesProvider);
    final tomorrow = ref.watch(prepListsProvider(prepKey(familyId, prepTomorrow()))).value ?? const <PrepList>[];
    final bags = ref.watch(schoolProvider(familyId)).value?.bags ?? const <Bag>[];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.prepTitle)),
      body: templates.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(prepTemplatesProvider(familyId))),
        data: (all) => ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 80),
          children: [
            if (tomorrow.isNotEmpty || bags.isNotEmpty) ...[
              HallySectionHeader(title: l10n.prepForTomorrow),
              Card(
                child: Column(children: [
                  for (final list in tomorrow)
                    ListTile(
                      key: Key('prep.tomorrow.${list.id}'),
                      leading: Text(list.emoji, style: const TextStyle(fontSize: 24)),
                      title: Text(prepListLabel(list, children)),
                      trailing: _Progress(done: list.doneCount, total: list.items.length),
                      onTap: () => context.push('/prep/tomorrow'),
                    ),
                  for (final bag in bags)
                    ListTile(
                      leading: const Text('🎒', style: TextStyle(fontSize: 24)),
                      title: Text(l10n.bagTitleFor(bag.childName)),
                      trailing: _Progress(done: bag.ready ? bag.items.length : bag.packedCount, total: bag.items.length),
                      onTap: () => context.push('/prep/tomorrow'),
                    ),
                ]),
              ),
            ],
            HallySectionHeader(title: l10n.prepTemplates),
            if (!caregiver && all.any((t) => !removed.contains(t.id)))
              Padding(
                padding: const EdgeInsets.only(bottom: HallySpace.sm),
                child: Text(l10n.prepDeleteHint, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final t in all.where((t) => !removed.contains(t.id)))
                  if (caregiver)
                    ListTile(
                      key: Key('prep.template.${t.id}'),
                      leading: Text(t.emoji, style: const TextStyle(fontSize: 24)),
                      title: Text(t.title),
                      subtitle: Text([l10n.prepItemCount(t.items.length), if (t.attached) l10n.prepLinked].join(' · ')),
                    )
                  else
                    // Swipe left, or the ⋮ menu, removes a template the family does not use.
                    Dismissible(
                      key: Key('prep.dismiss.${t.id}'),
                      direction: DismissDirection.endToStart,
                      confirmDismiss: (_) => confirmDeletePrepTemplate(context, t.title),
                      onDismissed: (_) => _deleteTemplate(context, ref, familyId, t.id),
                      background: Container(
                        color: HallyColors.error,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.symmetric(horizontal: HallySpace.lg),
                        child: const Icon(HallyIcons.trash, color: Colors.white),
                      ),
                      child: ListTile(
                        key: Key('prep.template.${t.id}'),
                        leading: Text(t.emoji, style: const TextStyle(fontSize: 24)),
                        title: Text(t.title),
                        subtitle: Text([l10n.prepItemCount(t.items.length), if (t.attached) l10n.prepLinked].join(' · ')),
                        trailing: PopupMenuButton<String>(
                          key: Key('prep.templateMenu.${t.id}'),
                          icon: const Icon(HallyIcons.dotsThreeVertical),
                          onSelected: (v) async {
                            if (v == 'edit') {
                              context.push('/prep/template?id=${t.id}');
                            } else if (await confirmDeletePrepTemplate(context, t.title) == true && context.mounted) {
                              await _deleteTemplate(context, ref, familyId, t.id);
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'edit', child: Text(l10n.prepEditTemplate)),
                            PopupMenuItem(key: const Key('prep.templateDelete'), value: 'delete', child: Text(l10n.prepDelete)),
                          ],
                        ),
                        onTap: () => context.push('/prep/template?id=${t.id}'),
                      ),
                    ),
                if (!caregiver)
                  ListTile(
                    key: const Key('prep.new'),
                    leading: Icon(HallyIcons.plus, color: HallyColors.accent(HallyColors.cherry, theme.brightness)),
                    title: Text(l10n.prepNew,
                        style: TextStyle(color: HallyColors.accent(HallyColors.cherry, theme.brightness), fontWeight: FontWeight.w700)),
                    onTap: () => context.push('/prep/template'),
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ready = total > 0 && done >= total;
    return HallyPill(label: ready ? l10n.prepReady : '$done/$total', color: ready ? HallyColors.sage : HallyColors.apricot);
  }
}

/// Edits a template (or makes a new one when [templateId] is null): items, the keyword, linked events, the reminder
/// and the child's phone.
class PrepTemplateScreen extends ConsumerStatefulWidget {
  const PrepTemplateScreen({super.key, this.templateId});

  final String? templateId;

  @override
  ConsumerState<PrepTemplateScreen> createState() => _PrepTemplateScreenState();
}

class _PrepTemplateScreenState extends ConsumerState<PrepTemplateScreen> {
  final _title = TextEditingController();
  final _emoji = TextEditingController(text: '📝');
  final _keyword = TextEditingController();
  final _newItem = TextEditingController();
  List<String> _items = [];
  List<PrepEvent> _events = [];
  String? _reminder = '20:00';
  bool _childPhone = true;
  bool _loaded = false;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _emoji.dispose();
    _keyword.dispose();
    _newItem.dispose();
    super.dispose();
  }

  void _load(PrepTemplate t) {
    _loaded = true;
    _title.text = t.title;
    _emoji.text = t.emoji;
    _keyword.text = t.keyword ?? '';
    _items = [...t.items];
    _events = [...t.events];
    _reminder = t.reminderTime;
    _childPhone = t.childPhone;
  }

  void _addItem() {
    final text = _newItem.text.trim();
    if (text.isEmpty || _items.contains(text)) return;
    setState(() => _items = [..._items, text]);
    _newItem.clear();
  }

  Future<void> _save(String familyId) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_title.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await ref.read(prepRepositoryProvider).saveTemplate(familyId, widget.templateId,
          title: _title.text.trim(),
          emoji: _emoji.text.trim(),
          items: _items,
          keyword: _keyword.text.trim().isEmpty ? null : _keyword.text.trim(),
          reminderTime: _reminder,
          childPhone: _childPhone);
      ref.invalidate(prepTemplatesProvider(familyId));
      ref.invalidate(prepListsProvider);
      if (mounted) context.pop();
    } on ApiException {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }

  Future<void> _delete(String familyId) async {
    final ok = await confirmDeletePrepTemplate(context, _title.text.trim());
    if (ok != true || !mounted) return;
    await _guard(context, () async {
      await ref.read(prepRepositoryProvider).deleteTemplate(familyId, widget.templateId!);
      ref.invalidate(prepTemplatesProvider(familyId));
      ref.invalidate(prepListsProvider);
      if (mounted) context.pop();
    });
  }

  Future<void> _openForDay(String familyId, List<ChildProfile> children) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final now = DateTime.now();
    final day = await showDatePicker(
        context: context,
        initialDate: prepTomorrow(),
        firstDate: DateTime(now.year, now.month, now.day),
        lastDate: now.add(const Duration(days: 365)));
    if (day == null || !mounted) return;
    var chosen = <String>{};
    if (children.isNotEmpty) {
      final picked = await showDialog<Set<String>>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, set) => AlertDialog(
            title: Text(l10n.prepOpenForDay),
            content: ChildPicker(children: children, selected: chosen, onChanged: (ids) => set(() => chosen = ids)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: Text(l10n.cancel)),
              FilledButton(key: const Key('prep.openConfirm'), onPressed: () => Navigator.pop(c, chosen), child: Text(l10n.prepSave)),
            ],
          ),
        ),
      );
      if (picked == null) return;
      chosen = picked;
    }
    if (!mounted) return;
    await _guard(context, () async {
      await ref.read(prepRepositoryProvider).createList(familyId, widget.templateId!, day, chosen.toList());
      ref.invalidate(prepListsProvider);
      messenger.showSnackBar(SnackBar(content: Text(l10n.prepOpened)));
    });
  }

  Future<void> _pickReminder() async {
    final current = (_reminder ?? '20:00').split(':');
    final t = await showHallyTimePicker(context: context, initialTime: TimeOfDay(hour: int.parse(current[0]), minute: int.parse(current[1])));
    if (t == null) return;
    setState(() => _reminder = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final children = watchPeople(ref, familyId);
    if (widget.templateId != null && !_loaded) {
      final t = ref.watch(prepTemplatesProvider(familyId)).value?.where((t) => t.id == widget.templateId).firstOrNull;
      if (t == null) return const Scaffold(body: HallyLoading());
      _load(t);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.templateId == null ? l10n.prepNew : _title.text),
        actions: [
          if (widget.templateId != null)
            PopupMenuButton<String>(
              key: const Key('prep.menu'),
              onSelected: (v) => v == 'day' ? _openForDay(familyId, children) : _delete(familyId),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'day', child: Text(l10n.prepOpenForDay)),
                PopupMenuItem(value: 'delete', child: Text(l10n.prepDelete)),
              ],
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: FilledButton(key: const Key('prep.save'), onPressed: _busy ? null : () => _save(familyId), child: Text(l10n.prepSave)),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.lg),
        children: [
          Row(children: [
            SizedBox(
              width: 72,
              child: TextField(
                key: const Key('prep.emoji'),
                controller: _emoji,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24),
                decoration: InputDecoration(labelText: l10n.prepEmoji, labelStyle: const TextStyle(fontSize: 14)), // not the emoji's 24
              ),
            ),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              child: TextField(
                key: const Key('prep.title'),
                controller: _title,
                maxLength: 60,
                decoration: InputDecoration(labelText: l10n.prepListName, counterText: ''),
                onChanged: (_) => setState(() {}),
              ),
            ),
          ]),
          const SizedBox(height: HallySpace.md),
          Card(
            child: Column(children: [
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorder: (from, to) => setState(() {
                  final list = [..._items];
                  final item = list.removeAt(from);
                  list.insert(to > from ? to - 1 : to, item);
                  _items = list;
                }),
                children: [
                  for (var i = 0; i < _items.length; i++)
                    ListTile(
                      key: ValueKey('prep.item.${_items[i]}'),
                      dense: true,
                      leading: ReorderableDragStartListener(index: i, child: const Icon(HallyIcons.dotsSixVertical)),
                      title: Text(_items[i]),
                      trailing: IconButton(
                        icon: const Icon(HallyIcons.x, size: 18),
                        tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                        onPressed: () => setState(() => _items = [..._items]..removeAt(i)),
                      ),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.sm, HallySpace.sm),
                child: TextField(
                  key: const Key('prep.newItem'),
                  controller: _newItem,
                  maxLength: 80,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addItem(),
                  decoration: InputDecoration(
                    hintText: l10n.prepAddItem,
                    counterText: '',
                    prefixIcon: const Icon(HallyIcons.plus),
                    suffixIcon: IconButton(key: const Key('prep.addItem'), icon: const Icon(HallyIcons.check), onPressed: _addItem),
                  ),
                ),
              ),
            ]),
          ),
          HallySectionHeader(title: l10n.prepWhen),
          Card(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
                child: TextField(
                  key: const Key('prep.keyword'),
                  controller: _keyword,
                  maxLength: 40,
                  decoration: InputDecoration(
                      labelText: l10n.prepKeyword, hintText: l10n.prepKeywordHint, counterText: '', prefixIcon: const Icon(HallyIcons.calendarBlank)),
                ),
              ),
              if (_events.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l10n.prepEvents, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 4),
                    Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final e in _events)
                        InputChip(
                          label: Text(e.title),
                          onDeleted: () => _guard(context, () async {
                            final t = await ref.read(prepRepositoryProvider).attach(familyId, widget.templateId!, e.id, attach: false);
                            ref.invalidate(prepListsProvider);
                            if (mounted) setState(() => _events = t.events);
                          }),
                        ),
                    ]),
                  ]),
                ),
              SwitchListTile(
                key: const Key('prep.reminder'),
                secondary: const Icon(HallyIcons.bell),
                title: Text(l10n.prepReminder),
                subtitle: Text(_reminder == null ? l10n.prepReminderOff : l10n.prepReminderAt(_reminder!)),
                value: _reminder != null,
                onChanged: (on) => setState(() => _reminder = on ? '20:00' : null),
              ),
              if (_reminder != null)
                ListTile(
                  key: const Key('prep.reminderTime'),
                  contentPadding: const EdgeInsets.only(left: 72, right: HallySpace.md),
                  title: Text(_reminder!, style: const TextStyle(fontWeight: FontWeight.w700)),
                  trailing: const Icon(HallyIcons.caretRight),
                  onTap: _pickReminder,
                ),
              SwitchListTile(
                key: const Key('prep.childPhone'),
                secondary: const Icon(HallyIcons.deviceMobile),
                title: Text(l10n.prepChildPhone),
                subtitle: Text(l10n.prepChildPhoneBody),
                value: _childPhone,
                onChanged: (on) => setState(() => _childPhone = on),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

/// One list with its checkboxes and who ticked each item.
class PrepListCard extends ConsumerWidget {
  const PrepListCard({super.key, required this.familyId, required this.list, required this.children});

  final String familyId;
  final PrepList list;
  final List<ChildProfile> children;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final caregiver = ref.watch(isCaregiverProvider);
    final repo = ref.read(prepRepositoryProvider);
    void refresh() => ref.invalidate(prepListsProvider(prepKey(familyId, list.day)));

    return Card(
      key: Key('prep.list.${list.id}'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.xs, HallySpace.sm),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(list.emoji, style: const TextStyle(fontSize: 26)),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(prepListLabel(list, children), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                if (list.startsAt != null)
                  Text('${list.eventTitle ?? ''} · ${DateFormat.Hm(_locale(context)).format(list.startsAt!)}', style: theme.textTheme.bodySmall),
              ]),
            ),
            _Progress(done: list.doneCount, total: list.items.length),
            if (!caregiver)
              PopupMenuButton<String>(
                key: Key('prep.list.${list.id}.menu'),
                onSelected: (_) => _guard(context, () async {
                  await repo.dismiss(familyId, list.id);
                  refresh();
                }),
                itemBuilder: (_) => [PopupMenuItem(value: 'remove', child: Text(l10n.prepRemoveList))],
              ),
          ]),
          const SizedBox(height: HallySpace.xs),
          for (final item in list.items)
            CheckboxListTile(
              key: Key('prep.item.${item.id}'),
              dense: true,
              contentPadding: const EdgeInsets.only(right: HallySpace.sm),
              controlAffinity: ListTileControlAffinity.leading,
              value: item.done,
              title: Text(item.text, style: item.done ? TextStyle(color: theme.colorScheme.onSurfaceVariant) : null),
              secondary: item.done && item.doneBy != null
                  ? HallyPill(label: item.doneBy!, color: item.doneByChild ? HallyColors.lavender : HallyColors.sage)
                  : null,
              activeColor: HallyColors.accent(HallyColors.sage, b),
              onChanged: (on) => _guard(context, () async {
                await repo.check(familyId, list.id, item.id, on ?? false);
                HapticFeedback.selectionClick();
                refresh();
              }),
            ),
        ]),
      ),
    );
  }
}

/// "Yarın için hazırla": tomorrow's packing lists and the timetable's school bags together, filtered by child.
class PrepTomorrowScreen extends ConsumerStatefulWidget {
  const PrepTomorrowScreen({super.key});

  @override
  ConsumerState<PrepTomorrowScreen> createState() => _PrepTomorrowScreenState();
}

class _PrepTomorrowScreenState extends ConsumerState<PrepTomorrowScreen> {
  String? _child;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final children = watchPeople(ref, familyId);
    final lists = ref.watch(prepListsProvider(prepKey(familyId, prepTomorrow())));
    final bags = ref.watch(schoolProvider(familyId)).value?.bags ?? const <Bag>[];

    return Scaffold(
      appBar: AppBar(title: Text(l10n.prepTomorrowTitle)),
      body: lists.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(prepListsProvider(prepKey(familyId, prepTomorrow())))),
        data: (all) {
          final shown = all.where((l) => _child == null || l.childIds.contains(_child)).toList();
          final shownBags = bags.where((b) => _child == null || b.childId == _child).toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 80),
            children: [
              if (children.length > 1)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
                  child: Row(children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(l10n.childFilterAll), selected: _child == null, onSelected: (_) => setState(() => _child = null)),
                    ),
                    for (final c in children)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: Key('prep.filter.${c.id}'),
                          label: Text(c.firstName),
                          selected: _child == c.id,
                          onSelected: (_) => setState(() => _child = c.id),
                        ),
                      ),
                  ]),
                ),
              if (shown.isEmpty && shownBags.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: HallySpace.xl),
                  child: HallyEmptyState(icon: HallyIcons.backpack, title: l10n.prepTomorrowTitle, body: l10n.prepNothingTomorrow),
                ),
              for (final list in shown) PrepListCard(familyId: familyId, list: list, children: children),
              for (final bag in shownBags) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 4, left: 4),
                  child: Text(l10n.prepFromTimetable, style: Theme.of(context).textTheme.labelSmall),
                ),
                BagCard(familyId: familyId, bag: bag),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Today: "Yarın için hazırla" with each open list's count; opens the tomorrow screen. Nothing without lists.
class PrepTodayCard extends ConsumerWidget {
  const PrepTodayCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final lists = ref.watch(prepListsProvider(prepKey(familyId, prepTomorrow()))).value ?? const <PrepList>[];
    final filter = ref.watch(childFilterProvider);
    final shown = lists.where((l) => l.items.isNotEmpty && (filter == null || l.childIds.contains(filter))).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final children = watchPeople(ref, familyId);
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: HallyPressable(
        onTap: () => context.push('/prep/tomorrow'),
        child: Container(
          key: const Key('prep.todayCard'),
          padding: const EdgeInsets.all(HallySpace.md),
          decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.apricot, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
          child: Row(children: [
            const Text('🎒', style: TextStyle(fontSize: 28)),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l10n.prepTomorrowTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                for (final l in shown)
                  Text(
                    '${l.emoji} ${prepListLabel(l, children)} · ${l.complete ? l10n.prepReady : l10n.prepMissing(l.items.length - l.doneCount)}',
                    style: theme.textTheme.bodySmall,
                  ),
              ]),
            ),
            const Icon(HallyIcons.caretRight),
          ]),
        ),
      ),
    );
  }
}

/// "Hazırlık ekle" on an event: pick a template; every occurrence of the event then gets that list.
Future<void> showPrepPicker(BuildContext context, WidgetRef ref, {required String familyId, required String eventId}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final repo = ref.read(prepRepositoryProvider);
  List<PrepTemplate> templates;
  try {
    templates = await repo.templates(familyId);
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    return;
  }
  if (!context.mounted) return;
  final picked = await showModalBottomSheet<PrepTemplate>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Text(l10n.prepPickTemplate, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ),
        for (final t in templates)
          ListTile(
            key: Key('prep.pick.${t.id}'),
            leading: Text(t.emoji, style: const TextStyle(fontSize: 24)),
            title: Text(t.title),
            subtitle: Text(l10n.prepItemCount(t.items.length)),
            trailing: t.events.any((e) => e.id == eventId) ? const Icon(HallyIcons.check) : null,
            onTap: () => Navigator.pop(c, t),
          ),
      ]),
    ),
  );
  if (picked == null) return;
  try {
    await repo.attach(familyId, picked.id, eventId);
    ref.invalidate(prepTemplatesProvider(familyId));
    ref.invalidate(prepListsProvider);
    messenger.showSnackBar(SnackBar(content: Text(l10n.prepAttachedTo(picked.title))));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
  }
}

/// Child mode: "Yarın için çantam" with big checkboxes and who drives. Finishing tells the parents; no cherries.
class KidPrepCards extends ConsumerWidget {
  const KidPrepCards({super.key, required this.lists});

  final List<PrepList> lists;

  Future<void> _tick(BuildContext context, WidgetRef ref, PrepList list, PrepItem item, bool done) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(childApiProvider).checkPrep(list.id, item.id, done);
      HapticFeedback.selectionClick();
      ref.invalidate(childHomeProvider);
    } on UnpairedException {
      ref.invalidate(childSessionProvider);
    } on ApiException {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final list in lists)
        Card(
          key: Key('kid.prep.${list.id}'),
          margin: const EdgeInsets.only(bottom: HallySpace.md),
          child: Padding(
            padding: const EdgeInsets.all(HallySpace.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(list.day == today ? l10n.kidPrepToday : l10n.kidPrepTitle, style: theme.textTheme.labelLarge),
              const SizedBox(height: HallySpace.xs),
              Container(
                padding: const EdgeInsets.all(HallySpace.sm),
                decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.mist, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
                child: Row(children: [
                  Text(list.emoji, style: const TextStyle(fontSize: 36)),
                  const SizedBox(width: HallySpace.sm),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(list.eventTitle ?? list.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      if (list.dropOff != null) Text(l10n.kidPrepDropOff(list.dropOff!), style: theme.textTheme.bodySmall),
                      if (list.pickUp != null) Text(l10n.kidPrepPickUp(list.pickUp!), style: theme.textTheme.bodySmall),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: HallySpace.sm),
              Text(list.complete ? l10n.kidPrepReady : l10n.kidPrepProgress(list.doneCount, list.items.length),
                  key: Key('kid.prep.${list.id}.progress'), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(HallyRadius.pill),
                child: LinearProgressIndicator(
                  minHeight: 8,
                  value: list.items.isEmpty ? 0 : list.doneCount / list.items.length,
                  color: HallyColors.accent(HallyColors.sage, b),
                  backgroundColor: HallyColors.softOf(HallyColors.sage, b),
                ),
              ),
              const SizedBox(height: HallySpace.xs),
              for (final item in list.items)
                InkWell(
                  key: Key('kid.prep.item.${item.id}'),
                  borderRadius: BorderRadius.circular(HallyRadius.md),
                  onTap: () => _tick(context, ref, list, item, !item.done),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: item.done ? HallyColors.accent(HallyColors.sage, b) : null,
                          border: Border.all(color: HallyColors.accent(HallyColors.sage, b), width: 2.5),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: item.done ? const Icon(HallyIcons.check, color: Colors.white, size: 24) : null,
                      ),
                      const SizedBox(width: HallySpace.sm),
                      Expanded(
                        child: Text(item.text,
                            style: theme.textTheme.titleMedium?.copyWith(
                                decoration: item.done ? TextDecoration.lineThrough : null,
                                color: item.done ? theme.colorScheme.onSurfaceVariant : null)),
                      ),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
    ]);
  }
}
