import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../family/family_photos.dart';
import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/time_picker.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../home/today_shelf.dart' show shelfSource;
import '../planning/planning_repository.dart';
import 'capture_models.dart';
import 'capture_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

final pendingProposalsProvider =
    FutureProvider.autoDispose.family<List<Proposal>, String>((ref, familyId) => ref.watch(captureRepositoryProvider).pending(familyId));

/// Extraction review: one big card per suggestion, each closed by a single decision. Nothing is written before
/// the parent says yes. Clear suggestions can go together from the bottom bar; one with a missing date or time
/// gets Hally's question ("tomorrow 20:00?") and waits for its own tap. Hally never makes up a time.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key});

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _Edit {
  String? title;
  String? date;
  String? time;
  String? assigneeUserId;
}

/// A decision waiting out its "Geri al" window, then sent.
class _Decision {
  _Decision({required this.approve, required this.title, required this.isEvent, required this.edits});

  final bool approve;
  final String title;
  final bool isEvent;
  final ProposalEdits edits;
  Timer? timer;
  bool sent = false;
}

/// Inline buttons need a finite minimum size: the theme gives buttons full width (Size.fromHeight).
const _buttonSize = Size(0, 48);
const _buttonText = TextStyle(fontFamily: HallyFonts.body, fontWeight: FontWeight.w600, fontSize: 14.5);
final _inline = FilledButton.styleFrom(minimumSize: _buttonSize, padding: const EdgeInsets.symmetric(horizontal: 20), textStyle: _buttonText);
final _inlineOutlined = OutlinedButton.styleFrom(
    minimumSize: _buttonSize, padding: const EdgeInsets.symmetric(horizontal: 12), iconSize: 16, textStyle: _buttonText);
final _inlineText = TextButton.styleFrom(minimumSize: _buttonSize, padding: const EdgeInsets.symmetric(horizontal: 12), textStyle: _buttonText);

/// How long a decided card can still be taken back before it is sent.
const reviewUndoWindow = Duration(seconds: 5);

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  final _edits = <String, _Edit>{};
  final _decided = <String, _Decision>{};
  bool _oneByOne = false;
  bool _todayRefreshed = false;

  // Kept so decisions still inside their undo window are sent when the screen closes.
  late CaptureRepository _repo;
  late ProviderContainer _container;
  String? _familyId;

  _Edit _edit(String id) => _edits.putIfAbsent(id, _Edit.new);

  String? _date(Proposal p) => _edit(p.id).date ?? p.payload.date;
  String? _time(Proposal p) => _edit(p.id).time ?? p.payload.time;

  /// The date is missing: an event always needs one, a task only when Hally flagged it.
  bool _missingDate(Proposal p) => _date(p) == null && (p.isEvent || p.payload.needsInfo.contains('date'));

  /// The day is known but Hally flagged the time as unclear.
  bool _missingTime(Proposal p) => !_missingDate(p) && p.payload.needsInfo.contains('date') && _time(p) == null;

  bool _clear(Proposal p) => !_missingDate(p) && !_missingTime(p);

  /// Hally's fixed suggestion: the known day at 09:00, otherwise tomorrow at 20:00.
  (String date, String time) _suggestion(Proposal p) {
    final known = DateTime.tryParse(_date(p) ?? '');
    if (known != null) return (_iso(known), '09:00');
    return (_iso(DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 1))), '20:00');
  }

  static String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  ProposalEdits _editsFor(Proposal p) {
    final e = _edit(p.id);
    return ProposalEdits(title: e.title, date: e.date, time: e.time, assigneeUserId: e.assigneeUserId);
  }

  void _decide(String familyId, Proposal p, {required bool approve, ProposalEdits? edits}) {
    _familyId = familyId;
    final d = _Decision(approve: approve, title: _edit(p.id).title ?? p.payload.title, isEvent: p.isEvent, edits: edits ?? _editsFor(p));
    d.timer = Timer(reviewUndoWindow, () => _send(familyId, p.id));
    if (approve) HallyHaptics.done();
    setState(() => _decided[p.id] = d);
  }

  void _undo(String id) {
    final d = _decided[id];
    if (d == null || d.sent) return;
    d.timer?.cancel();
    setState(() => _decided.remove(id));
  }

  Future<void> _send(String familyId, String id) async {
    final d = _decided[id];
    if (d == null || d.sent) return;
    d.timer?.cancel();
    d.sent = true;
    try {
      if (d.approve) {
        await _repo.approve(familyId, id, d.edits);
        ref.read(analyticsProvider).track(AnalyticsEvent.proposalApproved, {'count': 1, 'edited': d.edits.toJson().isNotEmpty});
      } else {
        await _repo.reject(familyId, id);
        ref.read(analyticsProvider).track(AnalyticsEvent.proposalRejected);
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      // The card comes back so nothing is lost; the reason is shown in a snack.
      setState(() => _decided.remove(id));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(AppLocalizations.of(context), e))));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _container = ProviderScope.containerOf(context, listen: false);
    _repo = _container.read(captureRepositoryProvider);
  }

  @override
  void dispose() {
    final familyId = _familyId;
    final left = [
      for (final MapEntry(key: id, value: d) in _decided.entries)
        if (!d.sent) (id, d),
    ];
    if (familyId != null && left.isNotEmpty) {
      for (final (_, d) in left) {
        d.timer?.cancel();
        d.sent = true;
      }
      final repo = _repo;
      final container = _container;
      Future.wait([for (final (id, d) in left) d.approve ? repo.approve(familyId, id, d.edits) : repo.reject(familyId, id)])
          .then((_) => container.invalidate(todayProvider(familyId)), onError: (_) => container.invalidate(todayProvider(familyId)));
    }
    super.dispose();
  }

  Future<void> _pickDate(Proposal p) async {
    final current = DateTime.tryParse(_date(p) ?? '');
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _edit(p.id).date = _iso(picked));
  }

  /// "Saati seçeyim": the day first when it is missing, then the time. The card then turns into a normal one.
  Future<void> _pickTime(Proposal p) async {
    if (_date(p) == null) {
      await _pickDate(p);
      if (_date(p) == null || !mounted) return;
    }
    final (_, suggested) = _suggestion(p);
    final parts = suggested.split(':');
    final picked = await showHallyTimePicker(context: context, initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])));
    if (picked != null) {
      setState(() => _edit(p.id).time = '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
    }
  }

  Future<void> _rename(Proposal p) async {
    final controller = TextEditingController(text: _edit(p.id).title ?? p.payload.title);
    final value = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(AppLocalizations.of(c).reviewEditTitle),
        content: TextField(controller: controller, autofocus: true, maxLength: 200),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(MaterialLocalizations.of(c).cancelButtonLabel)),
          FilledButton(
            style: _inline,
            onPressed: () => Navigator.pop(c, controller.text.trim()),
            child: Text(MaterialLocalizations.of(c).okButtonLabel),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value != null && value.isNotEmpty) setState(() => _edit(p.id).title = value);
  }

  /// Hally never picks who does it: the parent chooses here, or leaves it empty.
  Future<void> _pickAssignee(Proposal p, List<FamilyMember> members) async {
    final l10n = AppLocalizations.of(context);
    final current = _edit(p.id).assigneeUserId ?? p.payload.assigneeUserId;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.sm),
              child: Text(l10n.reviewAssignee, style: Theme.of(c).textTheme.titleLarge),
            ),
            for (final m in members)
              ListTile(
                key: Key('review.assignee.${m.userId}'),
                leading: MemberAvatar(name: m.displayName, photoUrl: m.photoUrl, size: 32),
                title: Text(m.displayName),
                trailing: current == m.userId ? const Icon(HallyIcons.check) : null,
                onTap: () => Navigator.pop(c, m.userId),
              ),
            ListTile(
              key: const Key('review.assignee.none'),
              leading: const Icon(HallyIcons.userPlus),
              title: Text(l10n.reviewUnassigned),
              trailing: current == null ? const Icon(HallyIcons.check) : null,
              onTap: () => Navigator.pop(c, ''),
            ),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _edit(p.id).assigneeUserId = picked.isEmpty ? null : picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());

    final capture = ref.watch(lastCaptureProvider);
    final proposals = ref.watch(pendingProposalsProvider(familyId));
    final family = ref.watch(familyProvider(familyId)).value;
    final members = family?.members ?? const <FamilyMember>[];
    final children = family?.people ?? const <ChildProfile>[];
    final all = proposals.value ?? const <Proposal>[];
    final (sourceIcon, sourceLabel) = shelfSource(l10n, all.firstOrNull?.source);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          HallyIconBadge(icon: all.isEmpty ? HallyIcons.fileText : sourceIcon, color: HallyModule.assistant, size: 36),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l10n.reviewFoundTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (all.isNotEmpty)
                Text('$sourceLabel · ${l10n.reviewFoundCount(all.length)}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
      body: proposals.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(pendingProposalsProvider(familyId))),
        data: (all) {
          final open = all.where((p) => !_decided.containsKey(p.id)).toList();
          if (capture != null && capture.failed) {
            return HallyEmptyState(
              icon: HallyIcons.cloudSlash,
              color: HallyColors.apricot,
              title: l10n.captureFailed,
              body: '',
              action: OutlinedButton(
                onPressed: () async {
                  final retried = await ref.read(captureRepositoryProvider).retry(familyId, capture.id);
                  ref.read(lastCaptureProvider.notifier).state = retried;
                  ref.invalidate(pendingProposalsProvider(familyId));
                },
                child: Text(l10n.retry),
              ),
            );
          }

          if (all.isEmpty) {
            return HallyEmptyState(
              icon: HallyIcons.magnifyingGlass,
              color: HallyColors.apricot,
              title: l10n.captureNothingFound,
              body: capture != null && capture.duplicatesSkipped > 0 ? l10n.captureDuplicates(capture.duplicatesSkipped) : '',
              action: FilledButton(
                onPressed: () {
                  ref.invalidate(todayProvider(familyId));
                  context.go('/today');
                },
                child: Text(l10n.tabToday),
              ),
            );
          }

          final clear = open.where(_clear).toList();
          final allSent = open.isEmpty && _decided.values.every((d) => d.sent);
          if (allSent && !_todayRefreshed) {
            _todayRefreshed = true;
            WidgetsBinding.instance.addPostFrameCallback((_) => ref.invalidate(todayProvider(familyId)));
          }
          final theme = Theme.of(context);
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.md),
                  children: [
                    _TrustBand(text: l10n.reviewSubtitle),
                    if (capture != null && capture.skipped.isNotEmpty)
                      for (final item in capture.skipped) _skippedRow(context, item)
                    else if (capture != null && capture.duplicatesSkipped > 0)
                      Padding(
                        padding: const EdgeInsets.only(bottom: HallySpace.sm),
                        child: Row(
                          children: [
                            Icon(HallyIcons.copy, size: 16, color: theme.colorScheme.onSurfaceVariant),
                            const SizedBox(width: 6),
                            Expanded(child: Text(l10n.captureDuplicates(capture.duplicatesSkipped), style: theme.textTheme.bodySmall)),
                          ],
                        ),
                      ),
                    for (final p in all)
                      if (_decided[p.id] case final d?) _decidedRow(context, p.id, d),
                    for (final (i, p) in open.indexed)
                      HallyEntrance(key: ValueKey(p.id), index: i, child: _card(context, familyId, p, members, children)),
                  ],
                ),
              ),
              if (allSent)
                _AllDoneBar(onGo: () {
                  ref.invalidate(todayProvider(familyId));
                  context.go('/today');
                })
              else if (!_oneByOne && clear.isNotEmpty)
                Material(
                  color: theme.colorScheme.surface,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xs),
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        FilledButton.icon(
                          key: const Key('review.approveAll'),
                          icon: const Icon(HallyIcons.checkCircle),
                          onPressed: () {
                            for (final p in clear) {
                              _decide(familyId, p, approve: true);
                            }
                          },
                          label: Text(l10n.reviewApproveCount(clear.length)),
                        ),
                        TextButton(
                          key: const Key('review.oneByOne'),
                          style: _inlineText,
                          onPressed: () => setState(() => _oneByOne = true),
                          child: Text(l10n.reviewOneByOne, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                        ),
                      ]),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(BuildContext context, String familyId, Proposal p, List<FamilyMember> members, List<ChildProfile> children) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final e = _edit(p.id);
    final date = _date(p);
    final time = _time(p);
    final missingDate = _missingDate(p);
    final missingTime = _missingTime(p);
    final unclear = missingDate || missingTime;
    final kindColor = p.isEvent ? HallyModule.calendar : HallyModule.tasks;
    final assignee = e.assigneeUserId ?? p.payload.assigneeUserId;
    final assigneeName = members.where((m) => m.userId == assignee).firstOrNull?.displayName;

    return Card(
      key: Key('review.card.${p.id}'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md + 2, HallySpace.md, HallySpace.md + 2, HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                    child: _Chip(
                        label: p.isEvent ? l10n.shelfKindEvent : l10n.shelfKindTask,
                        color: kindColor,
                        icon: p.isEvent ? HallyIcons.calendarBlank : HallyIcons.listChecks)),
                const SizedBox(width: HallySpace.sm),
                Flexible(
                    child: unclear
                        ? _Chip(
                            key: Key('review.card.${p.id}.missing'),
                            label: missingDate ? l10n.shelfMissingDate : l10n.reviewMissingTime,
                            color: HallyColors.error,
                            icon: HallyIcons.warningCircle)
                        : p.payload.confidence == 'low'
                            ? _Chip(label: l10n.reviewLowConfidence, color: HallyColors.apricot, icon: HallyIcons.question)
                            : _Chip(
                                label: p.payload.confidence == 'high' ? l10n.reviewSureHigh : l10n.reviewSureMedium,
                                icon: p.payload.confidence == 'high' ? HallyIcons.checkCircle : null)),
              ],
            ),
            const SizedBox(height: 3),
            Semantics(
              button: true,
              hint: l10n.reviewEditTitle,
              child: InkWell(
                borderRadius: BorderRadius.circular(HallyRadius.sm),
                onTap: () => _rename(p),
                // 9pt above and below keep the tap area at 44pt for a one-line title.
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Text(e.title ?? p.payload.title, style: theme.textTheme.headlineSmall?.copyWith(fontSize: 22, height: 1.2)),
                ),
              ),
            ),
            if (p.payload.notes != null) ...[
              const SizedBox(height: 4),
              Text(p.payload.notes!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
            SizedBox(height: p.payload.notes != null ? HallySpace.sm + 2 : 3),
            Wrap(
              spacing: HallySpace.sm,
              runSpacing: HallySpace.sm,
              children: [
                if (date != null)
                  _InfoChip(
                    key: Key('review.card.${p.id}.date'),
                    icon: HallyIcons.calendarBlank,
                    label: _when(context, date, time),
                    onTap: () => _pickDate(p),
                  ),
                if (p.payload.location != null) _InfoChip(icon: HallyIcons.mapPin, label: p.payload.location!),
                for (final c in children.where((c) => p.payload.effectiveChildIds.contains(c.id)))
                  _InfoChip(
                    key: Key('review.child.${p.id}.${c.id}'),
                    leading: ChildInitial(child: c, size: 20),
                    label: c.firstName,
                  ),
                if (p.payload.needsInfo.contains('child')) _InfoChip(icon: HallyIcons.baby, label: l10n.reviewNeedsChild, warn: true),
                if (!p.isEvent && members.isNotEmpty)
                  _InfoChip(
                    key: Key('review.card.${p.id}.assignee'),
                    icon: assigneeName == null ? HallyIcons.userPlus : HallyIcons.user,
                    label: assigneeName ?? l10n.reviewWho,
                    dashed: assigneeName == null,
                    onTap: () => _pickAssignee(p, members),
                  ),
              ],
            ),
            const SizedBox(height: HallySpace.md),
            if (unclear) ...[
              _SuggestionBand(note: missingDate ? l10n.reviewNoDateNote : l10n.reviewNoTimeNote, ask: _ask(context, p)),
              const SizedBox(height: HallySpace.sm + 4),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: Key('review.card.${p.id}.suggest'),
                  style: _inline,
                  icon: const Icon(HallyIcons.bell, size: 20),
                  onPressed: () {
                    final (d, t) = _suggestion(p);
                    _decide(familyId, p, approve: true, edits: ProposalEdits(title: e.title, date: d, time: t, assigneeUserId: e.assigneeUserId));
                  },
                  label: Text(_yes(context, p), maxLines: 2, textAlign: TextAlign.center),
                ),
              ),
              const SizedBox(height: HallySpace.sm),
              Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
                OutlinedButton.icon(
                  key: Key('review.card.${p.id}.pickTime'),
                  style: _inlineOutlined,
                  onPressed: () => _pickTime(p),
                  icon: const Icon(HallyIcons.clock),
                  label: Text(l10n.reviewPickTime),
                ),
                _editButton(context, p),
                _skipButton(context, familyId, p),
              ]),
            ] else
              Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.sm, children: [
                FilledButton(
                  key: Key('review.approve.${p.id}'),
                  style: _inline,
                  onPressed: () => _decide(familyId, p, approve: true),
                  child: Text(l10n.shelfAccept),
                ),
                _editButton(context, p),
                _skipButton(context, familyId, p),
              ]),
          ],
        ),
      ),
    );
  }

  Widget _editButton(BuildContext context, Proposal p) => OutlinedButton.icon(
        key: Key('review.card.${p.id}.edit'),
        style: _inlineOutlined,
        onPressed: () => _rename(p),
        icon: const Icon(HallyIcons.pencilSimple),
        label: Text(AppLocalizations.of(context).shelfEdit),
      );

  Widget _skipButton(BuildContext context, String familyId, Proposal p) => TextButton(
        key: Key('review.card.${p.id}.skip'),
        style: _inlineText,
        onPressed: () => _decide(familyId, p, approve: false),
        child: Text(AppLocalizations.of(context).shelfSkip, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  String _dayName(BuildContext context, String iso) =>
      DateFormat('EEEE', Localizations.localeOf(context).toLanguageTag()).format(DateTime.parse(iso));

  String _ask(BuildContext context, Proposal p) {
    final l10n = AppLocalizations.of(context);
    final (d, t) = _suggestion(p);
    return t == '09:00' ? l10n.reviewAskMorning(_dayName(context, d)) : l10n.reviewAskTomorrow;
  }

  String _yes(BuildContext context, Proposal p) {
    final l10n = AppLocalizations.of(context);
    final (d, t) = _suggestion(p);
    return t == '09:00' ? l10n.reviewYesMorning(_dayName(context, d)) : l10n.reviewYesTomorrow;
  }

  /// A decided card shrinks to one line; "Geri al" stays for a few seconds, until it is sent.
  Widget _decidedRow(BuildContext context, String id, _Decision d) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final text = d.approve ? (d.isEvent ? l10n.reviewAddedCalendar(d.title) : l10n.reviewAddedTasks(d.title)) : l10n.reviewSkippedRow(d.title);
    return AnimatedSize(
      duration: HallyMotion.medium,
      child: Container(
        key: Key('review.done.$id'),
        margin: const EdgeInsets.only(bottom: HallySpace.sm),
        padding: const EdgeInsets.only(left: HallySpace.md),
        constraints: const BoxConstraints(minHeight: 52),
        decoration: BoxDecoration(
          color: d.approve ? HallyColors.softOf(HallyModule.assistant, b) : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(HallyRadius.md),
        ),
        child: Row(children: [
          Icon(d.approve ? HallyIcons.checkCircle : HallyIcons.x,
              size: 20, color: d.approve ? HallyColors.readableOn(HallyModule.assistant, b) : theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: d.approve ? theme.textTheme.titleSmall : theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurface)),
          ),
          if (!d.sent)
            TextButton(
              key: Key('review.undo.$id'),
              style: _inlineText,
              onPressed: () => _undo(id),
              child: Text(l10n.reviewUndo, style: TextStyle(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
            )
          else
            const SizedBox(width: HallySpace.md),
        ]),
      ),
    );
  }

  /// Something the capture found that is already in the calendar or tasks, shown instead of silently dropped.
  Widget _skippedRow(BuildContext context, SkippedItem item) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Container(
      key: Key('review.skipped.${item.title}'),
      margin: const EdgeInsets.only(bottom: HallySpace.xs + 2),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md - 2, vertical: HallySpace.sm + 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(HallyRadius.md),
      ),
      child: Row(
        children: [
          Icon(HallyIcons.arrowCounterClockwise, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [item.title, if (item.date != null) _prettyDate(context, item.date!)].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                Text(l10n.reviewAlreadyThere, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "2026-11-13" → "13 Kas Cum" in the user's language.
  String _prettyDate(BuildContext context, String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return DateFormat.MMMEd(Localizations.localeOf(context).toLanguageTag()).format(d);
  }

  /// "Perşembe 14:00" within the coming week, "15 Aralık" further out; the time only when there is one.
  String _when(BuildContext context, String iso, String? time) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final days = DateUtils.dateOnly(d).difference(DateUtils.dateOnly(DateTime.now())).inDays;
    final day = days >= 0 && days < 7 ? DateFormat('EEEE', locale).format(d) : DateFormat.MMMMd(locale).format(d);
    if (time == null) return day;
    final parts = time.split(':');
    final at = DateTime(d.year, d.month, d.day, int.tryParse(parts[0]) ?? 0, int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 0);
    return '$day ${TimeOfDay.fromDateTime(at).format(context)}';
  }
}

/// Sage band under the header: the promise that nothing is written without the parent.
class _TrustBand extends StatelessWidget {
  const _TrustBand({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyModule.assistant, b);
    return Container(
      key: const Key('review.trust'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 4),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.assistant, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Row(children: [
        Icon(HallyIcons.shieldCheck, size: 20, color: fg),
        const SizedBox(width: HallySpace.sm + 2),
        Expanded(child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: fg))),
      ]),
    );
  }
}

/// Hally's question for a suggestion with a missing date or time.
class _SuggestionBand extends StatelessWidget {
  const _SuggestionBand({required this.note, required this.ask});

  final String note;
  final String ask;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fg = HallyColors.readableOn(HallyModule.assistant, b);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(HallySpace.md - 2),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyModule.assistant, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(HallyIcons.sparkle, size: 18, color: fg)),
        const SizedBox(width: HallySpace.sm + 2),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '$note\n', style: theme.textTheme.bodyMedium?.copyWith(color: fg)),
            TextSpan(text: ask, style: theme.textTheme.bodyMedium?.copyWith(color: fg, fontWeight: FontWeight.w700)),
          ])),
        ),
      ]),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.label, this.color, this.icon});

  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final c = color;
    final fg = c == null
        ? theme.colorScheme.onSurfaceVariant
        : c == HallyColors.error
            ? HallyColors.accent(HallyColors.error, b)
            : HallyColors.readableOn(c, b);
    final bg = c == null ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.7) : HallyColors.softOf(c, b);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(HallyRadius.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 5)],
        Flexible(
            child:
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg))),
      ]),
    );
  }
}

/// Date, place, child and assignee: a soft pill, tappable where it can be changed (44pt tall then).
class _InfoChip extends StatelessWidget {
  const _InfoChip({super.key, required this.label, this.icon, this.leading, this.onTap, this.dashed = false, this.warn = false});

  final String label;
  final IconData? icon;
  final Widget? leading;
  final VoidCallback? onTap;
  final bool dashed;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final line = b == Brightness.dark ? HallyColors.lineDark : HallyColors.line;
    final fg = warn ? HallyColors.accent(HallyColors.error, b) : (dashed ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.onSurface);
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: dashed
            ? Colors.transparent
            : (warn ? HallyColors.softOf(HallyColors.error, b) : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.7)),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
        border: dashed ? Border.all(color: line, width: 1.2) : null,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: 6)
        ] else if (icon != null) ...[
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 6)
        ],
        Flexible(
            child:
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: fg))),
      ]),
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(HallyRadius.pill),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Align(widthFactor: 1, child: pill)),
      ),
    );
  }
}

/// Every card decided and sent: Today already refreshed, one tap goes there.
class _AllDoneBar extends StatelessWidget {
  const _AllDoneBar({required this.onGo});

  final VoidCallback onGo;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final bg = dark ? theme.colorScheme.surfaceContainerHighest : HallyColors.ink;
    final fg = dark ? theme.colorScheme.onSurface : HallyColors.canvas;
    return SafeArea(
      top: false,
      child: Container(
        key: const Key('review.allDone'),
        margin: const EdgeInsets.all(HallySpace.md),
        padding: const EdgeInsets.only(left: HallySpace.md),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(HallyRadius.md)),
        child: Row(children: [
          Icon(HallyIcons.sun, color: fg, size: 20),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(child: Text(l10n.reviewAllDone, style: theme.textTheme.bodyMedium?.copyWith(color: fg))),
          TextButton(
            key: const Key('review.goToday'),
            style: _inlineText,
            onPressed: onGo,
            child: Text(l10n.reviewGoToday,
                style:
                    TextStyle(fontWeight: FontWeight.w700, color: HallyColors.accent(HallyColors.cherry, dark ? Brightness.dark : Brightness.light))),
          ),
        ]),
      ),
    );
  }
}
