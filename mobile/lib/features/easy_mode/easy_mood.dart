import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/faces.dart' show HallyMoodFace, HallyMoodKind;
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart' show actionsBelow;
import '../../l10n/gen/app_localizations.dart';
import '../calls/calls_repository.dart' show CallContact;
import '../calls/kid_call.dart' show kidCallContactsProvider;
import '../child_mode/child_mode_repository.dart' show UnpairedException, childSessionProvider;
import 'easy_call.dart';
import 'easy_mode.dart';

const _easyText = TextStyle(fontFamily: HallyFonts.body, fontWeight: FontWeight.w800);

/// The three answers a relative gives in Kolay mod, in the order shown.
const easyMoods = ['Good', 'Okay', 'Unwell'];

/// Why "İyi değilim" (optional, any number).
const easyMoodReasons = ['Pain', 'Tired', 'Down', 'Lonely'];

String easyMoodEmoji(String mood) => switch (mood) { 'Good' => '😊', 'Okay' => '😐', 'Unwell' => '😟', _ => '·' };

String easyMoodLabel(AppLocalizations l10n, String mood) => switch (mood) {
      'Good' => l10n.easyMoodGood,
      'Okay' => l10n.easyMoodOkay,
      'Unwell' => l10n.easyMoodUnwell,
      _ => mood,
    };

String easyReasonEmoji(String reason) => switch (reason) { 'Pain' => '🤕', 'Tired' => '😴', 'Down' => '😔', 'Lonely' => '🏠', _ => '' };

String easyReasonLabel(AppLocalizations l10n, String reason) => switch (reason) {
      'Pain' => l10n.easyMoodReasonPain,
      'Tired' => l10n.easyMoodReasonTired,
      'Down' => l10n.easyMoodReasonDown,
      'Lonely' => l10n.easyMoodReasonLonely,
      _ => reason,
    };

/// Background and text colour of an answer: calm sage, butter and peach. Never red: red is "Yardım".
(Color, Color) _faceColors(String mood, Brightness b) => switch (mood) {
      'Good' => (HallyColors.accent(HallyColors.sage, b), b == Brightness.dark ? HallyColors.canvasDark : Colors.white),
      'Okay' => (HallyColors.softOf(HallyColors.butter, b), HallyColors.readableOn(HallyColors.butter, b)),
      _ => (HallyColors.softOf(HallyColors.peach, b), HallyColors.readableOn(HallyColors.peach, b)),
    };

/// The family member "İyi değilim" offers to call: the one the relative is related to ("Kızım Güler"), else the first
/// adult who can be called.
CallContact? easyMoodCallee(List<CallContact> contacts, String? relationOfUserId) {
  final adults = [
    for (final c in contacts)
      if (c.available && c.party.childId == null && c.party.kind != 'Family') c,
  ];
  return adults.where((c) => (c.party.userId ?? c.to) == relationOfUserId).firstOrNull ?? adults.firstOrNull;
}

/// Sends the answer; true when it was saved. Any answer is also today's "İyiyim".
Future<bool> sendEasyMood(BuildContext context, WidgetRef ref, String mood, [List<String> reasons = const []]) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(easyApiProvider).mood(mood, reasons);
    HapticFeedback.mediumImpact();
    ref.invalidate(easyHomeProvider);
    return true;
  } on UnpairedException {
    ref.invalidate(childSessionProvider);
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
  }
  return false;
}

/// Kolay mod home: "Bugün nasılsın?" with three big faces, one tap. Once answered it shrinks to one row with "Değiştir".
class EasyMoodCard extends ConsumerStatefulWidget {
  const EasyMoodCard({super.key, required this.home});

  final EasyHome home;

  @override
  ConsumerState<EasyMoodCard> createState() => _EasyMoodCardState();
}

class _EasyMoodCardState extends ConsumerState<EasyMoodCard> {
  bool _busy = false;
  bool _changing = false;

  Future<void> _answer(String mood) async {
    setState(() => _busy = true);
    final ok = await sendEasyMood(context, ref, mood);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _changing = false;
    });
    if (!ok) return;
    if (mood == 'Unwell') {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EasyUnwellView(home: widget.home)));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).easyFineThanks, style: const TextStyle(fontSize: 18))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final home = widget.home;
    final mood = home.mood;
    final sub = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final title = Text(l10n.easyMoodQuestion, style: _easyText.copyWith(fontSize: 26, color: theme.colorScheme.onSurface));

    if (mood != null && !_changing) {
      final (bg, fg) = _faceColors(mood, b);
      final soft = mood == 'Good' ? HallyColors.softOf(HallyColors.sage, b) : bg;
      final ink = mood == 'Good' ? HallyColors.readableOn(HallyColors.sage, b) : fg;
      final at = home.moodAt == null ? null : TimeOfDay.fromDateTime(home.moodAt!).format(context);
      // Beside the words the button would break "değilim" in two with large text, so there it goes below them.
      final below = actionsBelow(context);
      final change = FilledButton.tonal(
        key: const Key('easy.mood.change'),
        style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.surface, minimumSize: const Size(0, 48)),
        onPressed: () => setState(() => _changing = true),
        child: Text(l10n.easyMoodChange, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        title,
        const SizedBox(height: HallySpace.sm),
        Container(
          key: const Key('easy.mood.done'),
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 4),
          decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(HallyRadius.lg + 4)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            ExcludeSemantics(child: HallyMoodFace(kind: HallyMoodFace.of(mood), size: 52)),
            const SizedBox(width: HallySpace.sm + 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(easyMoodLabel(l10n, mood), style: _easyText.copyWith(fontSize: 24, color: ink)),
                if (at != null) Text(l10n.easyMoodSent(at), style: sub),
              ]),
            ),
            if (!below) change,
          ]),
            if (below) ...[const SizedBox(height: HallySpace.sm), change],
          ]),
        ),
        const SizedBox(height: HallySpace.xs + 2),
        Text(l10n.easyMoodChangeHint, textAlign: TextAlign.center, style: sub),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      title,
      const SizedBox(height: HallySpace.sm),
      Row(children: [
        for (final (i, m) in easyMoods.indexed) ...[
          if (i > 0) const SizedBox(width: HallySpace.sm),
          Expanded(child: _Face(mood: m, selected: m == mood, onTap: _busy ? null : () => _answer(m))),
        ],
      ]),
      const SizedBox(height: HallySpace.xs + 2),
      Text(home.checkInBy == null || home.checkedIn ? l10n.easyMoodHint : l10n.easyMoodHintBy(home.checkInBy!), textAlign: TextAlign.center, style: sub),
    ]);
  }
}

class _Face extends StatelessWidget {
  const _Face({required this.mood, required this.onTap, this.selected = false});

  final String mood;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final dark = b == Brightness.dark;
    final sage = HallyColors.accent(HallyColors.sage, b);
    final radius = BorderRadius.circular(HallyRadius.lg + 4);
    // White (dark: surface) cards with a clear border; the chosen one turns sage. Faces are drawn, not emoji.
    final bg = selected ? HallyColors.softOf(HallyColors.sage, b) : theme.colorScheme.surface;
    final border = selected ? sage : (dark ? HallyColors.lineDark : HallyColors.line);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        borderRadius: radius,
        child: InkWell(
          key: Key('easy.mood.$mood'),
          borderRadius: radius,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 132),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: HallySpace.sm),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: border, width: selected ? 3 : 1.5),
              boxShadow: selected || dark ? null : HallyShadows.soft(b),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              ExcludeSemantics(child: HallyMoodFace(kind: HallyMoodFace.of(mood), size: 58)),
              const SizedBox(height: HallySpace.sm),
              // Three in a row: beyond this size the longest word ("değilim") would lose its last letter.
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.2,
                child: Text(easyMoodLabel(l10n, mood),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: _easyText.copyWith(fontSize: 20, height: 1.1, color: theme.colorScheme.onSurface)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// After "İyi değilim": already sent, so nothing to confirm. An optional reason (one tap each), a big call button for
/// the closest family member, and a reminder that "Yardım" is for emergencies.
class EasyUnwellView extends ConsumerStatefulWidget {
  const EasyUnwellView({super.key, required this.home});

  final EasyHome home;

  @override
  ConsumerState<EasyUnwellView> createState() => _EasyUnwellViewState();
}

class _EasyUnwellViewState extends ConsumerState<EasyUnwellView> {
  late final Set<String> _reasons = {...?widget.home.moodReasons};
  bool _busy = false;

  Future<void> _toggle(String r) async {
    final next = {..._reasons};
    next.contains(r) ? next.remove(r) : next.add(r);
    setState(() {
      _reasons
        ..clear()
        ..addAll(next);
      _busy = true;
    });
    final ok = await sendEasyMood(context, ref, 'Unwell', [
      for (final x in easyMoodReasons)
        if (next.contains(x)) x
    ]);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!ok) next.contains(r) ? _reasons.remove(r) : _reasons.add(r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final contacts = ref.watch(kidCallContactsProvider).value ?? const <CallContact>[];
    final callee = easyMoodCallee(contacts, widget.home.relationOfUserId);
    final peach = HallyColors.accent(HallyColors.peach, b);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          key: const Key('easy.unwell'),
          padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.xl, HallySpace.lg, HallySpace.lg),
          children: [
            const Center(child: HallyMoodFace(kind: HallyMoodKind.unwell, size: 76)),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.easyMoodUnwellTitle,
                textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 28, height: 1.2, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.md),
            Text(l10n.easyMoodWhy, textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.sm + 4),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: HallySpace.sm,
              crossAxisSpacing: HallySpace.sm,
              childAspectRatio: actionsBelow(context) ? 1.8 : 2.3, // two lines of large text need the height
              children: [
                for (final r in easyMoodReasons)
                  Material(
                    color: _reasons.contains(r) ? HallyColors.softOf(HallyColors.peach, b) : theme.colorScheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                      side: BorderSide(color: _reasons.contains(r) ? peach : theme.dividerColor, width: 2),
                    ),
                    child: InkWell(
                      key: Key('easy.reason.$r'),
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                      onTap: _busy ? null : () => _toggle(r),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text('${easyReasonEmoji(r)} ${easyReasonLabel(l10n, r)}',
                              textAlign: TextAlign.center, maxLines: 2, style: _easyText.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: HallySpace.xl),
            if (callee != null) ...[
              SizedBox(
                height: 72,
                child: FilledButton.icon(
                  key: const Key('easy.unwell.call'),
                  onPressed: () => showEasyCallChoice(context, ref, to: callee.to, name: callee.party.name.split(' ').first),
                  icon: const Icon(HallyIcons.phone, size: 26),
                  label: Text(l10n.easyMoodCall(callee.party.name.split(' ').first), style: _easyText.copyWith(fontSize: 22)),
                ),
              ),
              const SizedBox(height: HallySpace.sm + 4),
            ],
            SizedBox(
              height: 64,
              child: OutlinedButton(
                key: const Key('easy.unwell.ok'),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.easyMoodOk, style: _easyText.copyWith(fontSize: 22)),
              ),
            ),
            const SizedBox(height: HallySpace.md),
            Text(l10n.easyMoodSos, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
