import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../elder/elder.dart';
import '../elder/elder_screens.dart' show showElderSheet;
import '../expecting/pregnancy.dart';
import '../expecting/pregnancy_screens.dart' show showPregnancySheet, showPregnancyCloseSheet;
import 'children.dart';
import 'family_repository.dart';

/// "Ara ver" / "Geri aç" for a relative (or a child): the profile and all its records stay, only hidden and quiet.
abstract interface class CarePeopleRepository {
  Future<ChildProfile> pause(String familyId, String personId);
  Future<ChildProfile> resume(String familyId, String personId);
}

class ApiCarePeopleRepository implements CarePeopleRepository {
  ApiCarePeopleRepository(this._api);

  final ApiClient _api;

  Future<ChildProfile> _post(String familyId, String personId, String action) async {
    try {
      final res = await _api.dio.post<Map<String, dynamic>>('/api/v1/families/$familyId/children/$personId/$action');
      return ChildProfile.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<ChildProfile> pause(String familyId, String personId) => _post(familyId, personId, 'pause');

  @override
  Future<ChildProfile> resume(String familyId, String personId) => _post(familyId, personId, 'resume');
}

final carePeopleRepositoryProvider = Provider<CarePeopleRepository>((ref) => ApiCarePeopleRepository(ref.watch(apiClientProvider)));

/// `/care-people`: "Kime bakıyoruz?" for the user's primary family.
class CarePeopleRoute extends ConsumerWidget {
  const CarePeopleRoute({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    return CarePeopleScreen(familyId: familyId);
  }
}

/// "Kime bakıyoruz?": who the family looks after now, who is on a break, and one-tap adding. Parents only.
class CarePeopleScreen extends ConsumerWidget {
  const CarePeopleScreen({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final family = ref.watch(familyProvider(familyId)).value;
    if (family == null) return Scaffold(appBar: AppBar(title: Text(l10n.carePeopleTitle)), body: const HallyLoading());
    final mine = ref.watch(myPregnancyProvider(familyId));
    final pregnancies = ref.watch(pregnancyProfilesProvider(familyId));
    final locale = Localizations.localeOf(context).toLanguageTag();

    Widget row({required Key key, required Widget leading, required String title, required String subtitle, Widget? trailing, VoidCallback? onTap}) =>
        ListTile(
          key: key,
          minVerticalPadding: HallySpace.sm,
          leading: leading,
          title: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          trailing: trailing ?? HallyPill(label: l10n.carePeopleOn, color: HallyColors.mint),
          onTap: onTap,
        );

    Widget add(Key key, IconData icon, String label, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(bottom: HallySpace.sm),
          child: OutlinedButton.icon(
            key: key,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), alignment: Alignment.centerLeft),
            onPressed: onTap,
            icon: Icon(icon),
            label: Text(label),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.carePeopleTitle)),
      body: ListView(
        key: const Key('carePeople'),
        padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.xl),
        children: [
          HallyListCard(children: [
            if (family.children.isNotEmpty)
              row(
                key: const Key('carePeople.kids'),
                leading: const HallyIconBadge(icon: HallyIcons.baby, color: HallyModule.kids, size: 40),
                title: l10n.careProfileKids,
                subtitle: family.children.map((c) => c.firstName).join(', '),
                onTap: () => context.go('/kids'),
              ),
            for (final e in family.elders)
              row(
                key: Key('carePeople.elder.${e.id}'),
                leading: ChildBadge(child: e, size: 40),
                title: elderName(l10n, e) == e.firstName ? e.firstName : '${elderName(l10n, e)} · ${e.firstName}',
                subtitle: l10n.carePeopleElderLine,
                onTap: () => _showPersonMenu(context, ref, familyId, e),
              ),
            for (final p in pregnancies)
              row(
                key: Key('carePeople.pregnancy.${p.id}'),
                leading: const HallyIconBadge(icon: HallyIcons.babyCarriage, color: HallyModule.health, size: 40),
                title: pregnancyName(l10n, p),
                subtitle: l10n.pregnancyProfileLine(p.week ?? 0, p.daysLeft < 0 ? 0 : p.daysLeft),
                onTap: p.mine ? () => showPregnancyCloseSheet(context, ref, familyId: familyId, pregnancy: p) : null,
              ),
          ]),
          if (family.paused.isNotEmpty) ...[
            HallySectionHeader(title: l10n.carePeoplePausedSection, count: family.paused.length),
            HallyListCard(children: [
              for (final e in family.paused)
                row(
                  key: Key('carePeople.paused.${e.id}'),
                  leading: ChildBadge(child: e, size: 40),
                  title: e.isElder && elderName(l10n, e) != e.firstName ? '${elderName(l10n, e)} · ${e.firstName}' : e.firstName,
                  subtitle: l10n.carePeoplePausedSince(DateFormat('d MMMM', locale).format(e.pausedAt!)),
                  trailing: OutlinedButton(
                    key: Key('carePeople.resume.${e.id}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: () => _resume(context, ref, familyId, e),
                    child: Text(l10n.carePeopleResume),
                  ),
                  onTap: () => _showPersonMenu(context, ref, familyId, e),
                ),
            ]),
          ],
          HallySectionHeader(title: l10n.carePeopleAddSection),
          add(const Key('carePeople.addChild'), HallyIcons.baby, l10n.carePeopleAddChild,
              () => showChildSheet(context, ref, familyId: familyId, siblings: family.children)),
          if (family.elders.length < 4) add(const Key('carePeople.addElder'), HallyIcons.heart, l10n.elderAdd, () => showElderSheet(context, ref, familyId: familyId)),
          if (mine == null)
            add(const Key('carePeople.addPregnancy'), HallyIcons.babyCarriage, l10n.pregnancyAdd, () => showPregnancySheet(context, ref, familyId: familyId)),
          const SizedBox(height: HallySpace.xs),
          Text(l10n.carePeopleNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

Future<void> _resume(BuildContext context, WidgetRef ref, String familyId, ChildProfile person) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(carePeopleRepositoryProvider).resume(familyId, person.id);
    ref.invalidate(familyProvider(familyId));
    messenger.showSnackBar(SnackBar(content: Text(l10n.carePeopleResumed(person.firstName))));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
  }
}

/// A relative's menu: edit, pause (or turn back on) and delete for good.
Future<void> _showPersonMenu(BuildContext context, WidgetRef ref, String familyId, ChildProfile person) async {
  final l10n = AppLocalizations.of(context);
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (c) {
      final theme = Theme.of(c);
      final warn = HallyColors.accent(HallyColors.error, theme.brightness);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              ChildBadge(child: person, size: 40),
              const SizedBox(width: HallySpace.sm + 4),
              Expanded(
                child: Text(person.isElder ? '${elderName(l10n, person)} · ${person.firstName}' : person.firstName,
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: HallySpace.sm),
            if (person.isElder && !person.paused)
              ListTile(
                  key: const Key('carePeople.menu.edit'),
                  leading: const Icon(HallyIcons.pencilSimple),
                  title: Text(l10n.carePeopleEdit),
                  onTap: () => Navigator.of(c).pop('edit')),
            if (person.paused)
              ListTile(
                  key: const Key('carePeople.menu.resume'),
                  leading: const Icon(HallyIcons.play),
                  title: Text(l10n.carePeopleResume),
                  onTap: () => Navigator.of(c).pop('resume'))
            else
              ListTile(
                  key: const Key('carePeople.menu.pause'),
                  leading: const Icon(HallyIcons.pause),
                  title: Text(l10n.carePeoplePause),
                  subtitle: Text(l10n.carePeoplePauseBody),
                  onTap: () => Navigator.of(c).pop('pause')),
            ListTile(
                key: const Key('carePeople.menu.delete'),
                leading: Icon(HallyIcons.trash, color: warn),
                title: Text(l10n.carePeopleDelete, style: TextStyle(color: warn)),
                subtitle: Text(l10n.carePeopleDeleteBody),
                onTap: () => Navigator.of(c).pop('delete')),
          ]),
        ),
      );
    },
  );
  if (!context.mounted || choice == null) return;
  switch (choice) {
    case 'edit':
      await showElderSheet(context, ref, familyId: familyId, elder: person);
    case 'resume':
      await _resume(context, ref, familyId, person);
    case 'pause':
      await showModalBottomSheet<void>(
          context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _PauseSheet(familyId: familyId, person: person));
    case 'delete':
      await showModalBottomSheet<void>(
          context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _DeleteSheet(familyId: familyId, person: person));
  }
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      );
}

/// "Annem için ara verilsin mi?": what stops and what is kept.
class _PauseSheet extends ConsumerStatefulWidget {
  const _PauseSheet({required this.familyId, required this.person});

  final String familyId;
  final ChildProfile person;

  @override
  ConsumerState<_PauseSheet> createState() => _PauseSheetState();
}

class _PauseSheetState extends ConsumerState<_PauseSheet> {
  bool _busy = false;

  Future<void> _pause() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(carePeopleRepositoryProvider).pause(widget.familyId, widget.person.id);
      ref.invalidate(familyProvider(widget.familyId));
      // A paused relative is not the profile Today opens on any more.
      if (ref.read(careProfileProvider).elderId == widget.person.id) ref.read(careProfileProvider.notifier).select(null);
      if (mounted) Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.carePeoplePaused(widget.person.firstName))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = widget.person.isElder ? elderName(l10n, widget.person) : widget.person.firstName;
    final label = theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l10n.carePeoplePauseTitle(name), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.carePeoplePauseStops, style: label),
          _Line(HallyIcons.bell, l10n.carePeoplePauseStop1),
          if (widget.person.isElder) _Line(HallyIcons.siren, l10n.carePeoplePauseStop2),
          _Line(HallyIcons.eye, l10n.carePeoplePauseStop3),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.carePeoplePauseKeeps, style: label),
          _Line(HallyIcons.archive, l10n.carePeoplePauseKeep1),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.carePeoplePauseNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.md),
          FilledButton(key: const Key('carePeople.pause.confirm'), onPressed: _busy ? null : _pause, child: Text(l10n.carePeoplePause)),
        ]),
      ),
    );
  }
}

/// "Kalıcı olarak sil": the name is typed to confirm; pausing stays one tap away.
class _DeleteSheet extends ConsumerStatefulWidget {
  const _DeleteSheet({required this.familyId, required this.person});

  final String familyId;
  final ChildProfile person;

  @override
  ConsumerState<_DeleteSheet> createState() => _DeleteSheetState();
}

class _DeleteSheetState extends ConsumerState<_DeleteSheet> {
  final _name = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _matches => _name.text.trim().toLowerCase() == widget.person.firstName.trim().toLowerCase();

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(familyRepositoryProvider).deleteChild(widget.familyId, widget.person.id);
      ref.invalidate(familyProvider(widget.familyId));
      if (ref.read(careProfileProvider).elderId == widget.person.id) ref.read(careProfileProvider.notifier).select(null);
      if (mounted) Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(l10n.carePeopleDeleted(widget.person.firstName))));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final warn = HallyColors.accent(HallyColors.error, b);
    final name = widget.person.isElder ? elderName(l10n, widget.person) : widget.person.firstName;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md + 4, 0, HallySpace.md + 4, HallySpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l10n.carePeopleDeleteTitle(name), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            Container(
              padding: const EdgeInsets.all(HallySpace.sm + 4),
              decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.error, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(HallyIcons.warning, color: warn, size: 20),
                const SizedBox(width: HallySpace.sm),
                Expanded(child: Text(l10n.carePeopleDeleteWarn, style: theme.textTheme.bodyMedium?.copyWith(color: warn, fontWeight: FontWeight.w600))),
              ]),
            ),
            const SizedBox(height: HallySpace.md),
            TextField(
              key: const Key('carePeople.delete.name'),
              controller: _name,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: l10n.carePeopleDeleteType(widget.person.firstName)),
            ),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('carePeople.delete.confirm'),
              style: FilledButton.styleFrom(backgroundColor: warn, foregroundColor: b == Brightness.dark ? HallyColors.canvasDark : Colors.white),
              onPressed: _busy || !_matches ? null : _delete,
              child: Text(l10n.carePeopleDelete),
            ),
            const SizedBox(height: HallySpace.sm),
            OutlinedButton(
              key: const Key('carePeople.delete.cancel'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(widget.person.paused ? l10n.carePeopleKeepArchived : l10n.cancel),
            ),
          ]),
        ),
      ),
    );
  }
}
