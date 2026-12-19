import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart' show ApiException;
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../assistant/voice_input.dart';
import '../bedtime/bedtime.dart' show storySpeakerProvider;
import 'easy_mode.dart';
import 'easy_voice_parser.dart';

const _easyText = TextStyle(fontFamily: HallyFonts.body, fontWeight: FontWeight.w800);

/// The pictures on the tiles are emoji: the phone's own emoji font draws them.
const _emoji = TextStyle(fontFamilyFallback: ['Noto Color Emoji', 'Apple Color Emoji']);

/// The tile picture for a need that matches a tile ("Bez" → 🧻), else null.
String? easyNeedEmoji(AppLocalizations l10n, String text) {
  final t = text.trim().toLowerCase();
  return easyNeedTiles(l10n, health: true).where((x) => x.$4.toLowerCase() == t || x.$3.toLowerCase() == t).firstOrNull?.$2;
}

/// One thing the relative asked the family for ("Bez · Mert getiriyor"). No price or cost ever reaches this phone.
class EasyNeed {
  const EasyNeed({required this.id, required this.text, this.neededToday = false, this.health = false, this.state = 'Open', this.by, this.at});

  factory EasyNeed.fromJson(Map<String, dynamic> j) => EasyNeed(
        id: j['id'] as String,
        text: j['text'] as String,
        neededToday: j['neededToday'] as bool? ?? false,
        health: j['health'] as bool? ?? false,
        state: j['state'] as String? ?? 'Open',
        by: j['by'] as String?,
        at: j['at'] is String ? DateTime.parse(j['at'] as String).toLocal() : null,
      );

  final String id;
  final String text;
  final bool neededToday;
  final bool health;

  /// Open, Taken or Bought.
  final String state;

  /// Who is bringing it, or who bought it (first name).
  final String? by;
  final DateTime? at;

  bool get bought => state == 'Bought';
}

/// "Henüz alan yok", "Mert getiriyor · bugün", "Selin aldı ✓".
String easyNeedStatus(AppLocalizations l10n, EasyNeed n) {
  final status = switch (n.state) {
    'Bought' => n.by == null ? l10n.easyNeedBoughtNoName : l10n.easyNeedBought(n.by!),
    'Taken' => l10n.easyNeedTaken(n.by ?? ''),
    _ => l10n.easyNeedOpen,
  };
  return n.neededToday && !n.bought ? '$status · ${l10n.easyNeedTodayTag}' : status;
}

final easyNeedsProvider = FutureProvider.autoDispose<List<EasyNeed>>((ref) => ref.watch(easyApiProvider).needs());

/// The quick picks on "Neye ihtiyacın var?": (key, emoji, label, text sent, health).
List<(String, String, String, String, bool)> easyNeedTiles(AppLocalizations l10n, {required bool health}) => [
      ('diaper', '🧻', l10n.easyNeedDiaper, l10n.easyNeedDiaper, false),
      ('bread', '🍞', l10n.easyNeedBread, l10n.easyNeedBread, false),
      ('milk', '🥛', l10n.easyNeedMilk, l10n.easyNeedMilk, false),
      ('fruit', '🍎', l10n.easyNeedFruit, l10n.easyNeedFruit, false),
      if (health) ('medicine', '💊', l10n.easyNeedMedicine, l10n.easyNeedMedicineItem, true),
      ('cleaning', '🧴', l10n.easyNeedCleaning, l10n.easyNeedCleaning, false),
    ];

/// Opens "İhtiyaçlarım" when something is on the list, otherwise straight to "Neye ihtiyacın var?".
Future<void> openEasyNeeds(BuildContext context, WidgetRef ref, EasyHome home) async {
  final list = ref.read(easyNeedsProvider).value ?? const <EasyNeed>[];
  final nav = Navigator.of(context);
  if (list.isEmpty) {
    await nav.push(MaterialPageRoute<void>(builder: (_) => EasyNeedAddScreen(home: home)));
  } else {
    await nav.push(MaterialPageRoute<void>(builder: (_) => EasyNeedsScreen(home: home)));
  }
  ref.invalidate(easyNeedsProvider);
}

/// Kolay mod home: one "İhtiyacım var" row like "Tansiyon yaz", with the last two needs and who brings them.
class EasyNeedsRow extends ConsumerWidget {
  const EasyNeedsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final home = ref.watch(easyHomeProvider).value;
    final needs = [
      for (final n in ref.watch(easyNeedsProvider).value ?? const <EasyNeed>[])
        if (!n.bought) n,
    ];
    final lines = [for (final n in needs.take(2)) '${n.text} · ${easyNeedStatus(l10n, n)}'];
    return DecoratedBox(
      decoration: easyCardDecoration(theme),
      child: Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(HallyRadius.lg),
      child: InkWell(
        key: const Key('easy.needs'),
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: home == null ? null : () => openEasyNeeds(context, ref, home),
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Row(children: [
            const HallyIconBadge(icon: HallyIcons.shoppingCartSimple, color: HallyModule.shopping, size: 56),
            const SizedBox(width: HallySpace.sm + 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l10n.easyNeedRow, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                if (lines.isEmpty)
                  Text(l10n.easyNeedRowBody, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant))
                else
                  for (final line in lines)
                    Text(line,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
            const Icon(HallyIcons.caretRight, size: 32),
          ]),
        ),
      ),
      ),
    );
  }
}

Widget _back(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return TextButton.icon(
    key: const Key('easy.needs.back'),
    style: TextButton.styleFrom(minimumSize: const Size(64, 56), textStyle: _easyText.copyWith(fontSize: 20)),
    onPressed: () => Navigator.of(context).maybePop(),
    icon: const Icon(HallyIcons.caretLeft, size: 28),
    label: Text(l10n.easyNeedBack),
  );
}

/// "İhtiyaçlarım": each need with who brings it. A tap reads the line aloud.
class EasyNeedsScreen extends ConsumerWidget {
  const EasyNeedsScreen({super.key, required this.home});

  final EasyHome home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final needs = ref.watch(easyNeedsProvider);
    final lang = Localizations.localeOf(context).languageCode;
    return Scaffold(
      key: const Key('easy.needsList'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
          children: [
            Align(alignment: Alignment.centerLeft, child: _back(context)),
            Text(l10n.easyNeedsTitle, style: _easyText.copyWith(fontSize: 30, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.md),
            ...switch (needs) {
              AsyncData(:final value) => [
                  for (final n in value)
                    Padding(
                      padding: const EdgeInsets.only(bottom: HallySpace.sm + 2),
                      child: Material(
                        color: n.bought ? HallyColors.softOf(HallyColors.mint, b) : theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(HallyRadius.lg),
                        child: InkWell(
                          key: Key('easy.need.${n.id}'),
                          borderRadius: BorderRadius.circular(HallyRadius.lg),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(ref
                                .read(storySpeakerProvider)
                                .speak('${n.text}. ${easyNeedStatus(l10n, n).replaceAll('✓', '')}', language: lang, onDone: () {})
                                .catchError((_) {}));
                          },
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 72),
                            child: Padding(
                              padding: const EdgeInsets.all(HallySpace.md),
                              child: Row(children: [
                                SizedBox(
                                  width: 48,
                                  child: easyNeedEmoji(l10n, n.text) != null
                                      ? Text(easyNeedEmoji(l10n, n.text)!, textAlign: TextAlign.center, style: _emoji.copyWith(fontSize: 34))
                                      : Icon(HallyIcons.basket, size: 32, color: HallyColors.readableOn(HallyModule.shopping, b)),
                                ),
                                const SizedBox(width: HallySpace.sm + 2),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(n.text, style: _easyText.copyWith(fontSize: 22, color: theme.colorScheme.onSurface)),
                                    Text(easyNeedStatus(l10n, n),
                                        style: theme.textTheme.titleMedium?.copyWith(
                                            color: n.state == 'Open'
                                                ? theme.colorScheme.onSurfaceVariant
                                                : HallyColors.readableOn(n.bought ? HallyColors.mint : HallyColors.cherry, b))),
                                  ]),
                                ),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              AsyncError() => [HallyErrorState(onRetry: () => ref.invalidate(easyNeedsProvider))],
              _ => [const Padding(padding: EdgeInsets.all(HallySpace.xl), child: HallyLoading())],
            },
            const SizedBox(height: HallySpace.sm),
            FilledButton.icon(
              key: const Key('easy.needs.more'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), textStyle: _easyText.copyWith(fontSize: 20)),
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EasyNeedAddScreen(home: home)));
                ref.invalidate(easyNeedsProvider);
              },
              icon: const Icon(HallyIcons.plus, size: 26),
              label: Text(l10n.easyNeedMore),
            ),
            const SizedBox(height: HallySpace.sm),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(HallyIcons.speakerHigh, size: 18, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Flexible(
                child: Text(l10n.easyNeedTapToHear,
                    textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// "Neye ihtiyacın var?": the big mic on top, six tiles, typing as the last resort. Then "Ne zaman lazım?".
class EasyNeedAddScreen extends ConsumerStatefulWidget {
  const EasyNeedAddScreen({super.key, required this.home});

  final EasyHome home;

  @override
  ConsumerState<EasyNeedAddScreen> createState() => _EasyNeedAddScreenState();
}

class _EasyNeedAddScreenState extends ConsumerState<EasyNeedAddScreen> {
  /// Chosen items in order: (text, health).
  final _chosen = <(String, bool)>[];
  bool _listening = false;
  String _words = '';
  late final VoiceInput _voice = ref.read(voiceInputProvider);

  @override
  void initState() {
    super.initState();
    _voice;
  }

  @override
  void dispose() {
    if (_listening) unawaited(_voice.cancel());
    super.dispose();
  }

  bool _has(String text) => _chosen.any((c) => c.$1 == text);

  void _toggle(String text, bool health) => setState(() => _has(text) ? _chosen.removeWhere((c) => c.$1 == text) : _chosen.add((text, health)));

  Future<void> _say() async {
    final l10n = AppLocalizations.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final messenger = ScaffoldMessenger.of(context);
    if (_listening) return _voice.stop();
    if (!await _voice.ensureReady()) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.easyVoiceNoMic, style: const TextStyle(fontSize: 18))));
      return;
    }
    if (!mounted) return;
    setState(() {
      _listening = true;
      _words = '';
    });
    await _voice.listen(
      localeId: voiceLocaleFor(lang),
      onText: (w) {
        if (mounted) setState(() => _words = w);
      },
      onDone: (w) {
        if (!mounted) return;
        setState(() => _listening = false);
        final items = parseNeedItems(w, lang);
        if (items.isEmpty) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.easyVoiceNothing, style: const TextStyle(fontSize: 18))));
          return;
        }
        HapticFeedback.selectionClick();
        setState(() {
          for (final i in items) {
            if (!_has(i)) _chosen.add((i, false));
          }
        });
      },
    );
  }

  Future<void> _type() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.easyNeedTypeHint, style: _easyText.copyWith(fontSize: 22)),
        content: TextField(
          key: const Key('easy.needs.typeField'),
          controller: controller,
          autofocus: true,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(fontSize: 22),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          FilledButton(
            key: const Key('easy.needs.typeOk'),
            style: FilledButton.styleFrom(minimumSize: const Size(96, 52), textStyle: _easyText.copyWith(fontSize: 18)),
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(l10n.easyNeedOk),
          ),
        ],
      ),
    );
    controller.dispose();
    final t = text?.trim() ?? '';
    if (t.isNotEmpty && !_has(t)) setState(() => _chosen.add((t, false)));
  }

  Future<void> _next() async {
    final items = List.of(_chosen);
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => EasyNeedWhenScreen(items: items)));
    if (done == true && mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final brand = HallyColors.accent(HallyColors.cherry, b);
    final tiles = easyNeedTiles(l10n, health: widget.home.consent == 'given');
    final extra = [
      for (final c in _chosen)
        if (!tiles.any((t) => t.$4 == c.$1)) c.$1,
    ];
    return Scaffold(
      key: const Key('easy.needsAdd'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
          children: [
            Align(alignment: Alignment.centerLeft, child: _back(context)),
            Text(l10n.easyNeedAddTitle, style: _easyText.copyWith(fontSize: 28, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.md),
            Material(
              color: _listening ? HallyColors.softOf(HallyColors.cherry, b) : theme.colorScheme.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HallyRadius.lg), side: BorderSide(color: brand, width: 2.5)),
              child: InkWell(
                key: const Key('easy.needs.say'),
                borderRadius: BorderRadius.circular(HallyRadius.lg),
                onTap: _say,
                child: Padding(
                  padding: const EdgeInsets.all(HallySpace.md),
                  child: Row(children: [
                    CircleAvatar(radius: 30, backgroundColor: brand, child: Icon(HallyIcons.microphone, size: 30, color: theme.colorScheme.onPrimary)),
                    const SizedBox(width: HallySpace.md),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_listening ? l10n.easyVoiceListening : l10n.easyNeedSay, style: _easyText.copyWith(fontSize: 24, color: brand)),
                        Text(_listening && _words.isNotEmpty ? _words : l10n.easyNeedSayHint,
                            maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: HallySpace.md),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: HallySpace.sm + 2,
              crossAxisSpacing: HallySpace.sm + 2,
              childAspectRatio: 1.5,
              children: [
                for (final (key, emoji, label, text, health) in tiles)
                  Material(
                    color: _has(text) ? HallyColors.softOf(HallyColors.cherry, b) : theme.colorScheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                      side: BorderSide(color: _has(text) ? brand : theme.colorScheme.outlineVariant, width: _has(text) ? 2.5 : 1),
                    ),
                    child: InkWell(
                      key: Key('easy.needs.tile.$key'),
                      borderRadius: BorderRadius.circular(HallyRadius.lg),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _toggle(text, health);
                      },
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(emoji, style: _emoji.copyWith(fontSize: 38)),
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(label, maxLines: 1, style: _easyText.copyWith(fontSize: 19, color: theme.colorScheme.onSurface)),
                          ),
                        ),
                      ]),
                    ),
                  ),
              ],
            ),
            if (extra.isNotEmpty) ...[
              const SizedBox(height: HallySpace.sm),
              Wrap(spacing: HallySpace.sm, runSpacing: HallySpace.xs, children: [
                for (final e in extra)
                  InputChip(
                    key: Key('easy.needs.extra.$e'),
                    label: Text(e, style: _easyText.copyWith(fontSize: 18)),
                    onDeleted: () => setState(() => _chosen.removeWhere((c) => c.$1 == e)),
                  ),
              ]),
            ],
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('easy.needs.add'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), textStyle: _easyText.copyWith(fontSize: 21)),
              onPressed: _chosen.isEmpty ? null : _next,
              child: Text(l10n.easyNeedAdd(_chosen.length)),
            ),
            const SizedBox(height: HallySpace.sm),
            OutlinedButton.icon(
              key: const Key('easy.needs.type'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56), textStyle: _easyText.copyWith(fontSize: 18)),
              onPressed: _type,
              icon: const Icon(HallyIcons.notePencil, size: 24),
              label: Text(l10n.easyNeedType),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Ne zaman lazım?": two big buttons (or said aloud), then "Ailene haber verdim". Pops with true once sent.
class EasyNeedWhenScreen extends ConsumerStatefulWidget {
  const EasyNeedWhenScreen({super.key, required this.items});

  /// (text, health).
  final List<(String, bool)> items;

  @override
  ConsumerState<EasyNeedWhenScreen> createState() => _EasyNeedWhenScreenState();
}

class _EasyNeedWhenScreenState extends ConsumerState<EasyNeedWhenScreen> {
  bool _busy = false;
  bool _sent = false;
  bool _listening = false;
  late final VoiceInput _voice = ref.read(voiceInputProvider);

  @override
  void initState() {
    super.initState();
    _voice;
  }

  @override
  void dispose() {
    if (_listening) unawaited(_voice.cancel());
    super.dispose();
  }

  Future<void> _send(bool today) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final api = ref.read(easyApiProvider);
      final plain = [
        for (final i in widget.items)
          if (!i.$2) i.$1
      ];
      final health = [
        for (final i in widget.items)
          if (i.$2) i.$1
      ];
      // Commas split items on the server; a comma inside a typed item would split it, which is fine for a list.
      if (plain.isNotEmpty) await api.addNeed(plain.join(', '), neededToday: today);
      if (health.isNotEmpty) await api.addNeed(health.join(', '), neededToday: today, health: true);
      HapticFeedback.mediumImpact();
      ref.invalidate(easyNeedsProvider);
      if (mounted) setState(() => _sent = true);
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          content:
              Text(e is ApiException && e.code == 'shopping.too_many' ? l10n.easyNeedTooMany : l10n.easyVoiceFailed, style: const TextStyle(fontSize: 18))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _say() async {
    final lang = Localizations.localeOf(context).languageCode;
    if (_listening) return _voice.stop();
    if (!await _voice.ensureReady() || !mounted) return;
    setState(() => _listening = true);
    await _voice.listen(
      localeId: voiceLocaleFor(lang),
      onText: (_) {},
      onDone: (w) {
        if (!mounted) return;
        setState(() => _listening = false);
        final today = parseNeedWhen(w, lang);
        if (today != null) unawaited(_send(today));
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    if (_sent) {
      return Scaffold(
        key: const Key('easy.needs.sent'),
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(HallySpace.lg), children: [
            const SizedBox(height: HallySpace.xl),
            Icon(HallyIcons.checkCircle, size: 80, color: HallyColors.readableOn(HallyColors.mint, b)),
            const SizedBox(height: HallySpace.md),
            Text(l10n.easyNeedSent, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 30, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.sm),
            Text(widget.items.map((i) => i.$1).join(', '), textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.easyNeedSentBody, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            const SizedBox(height: HallySpace.xl),
            FilledButton(
              key: const Key('easy.needs.done'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(64), textStyle: _easyText.copyWith(fontSize: 21)),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.easyNeedOk),
            ),
          ]),
        ),
      );
    }
    final first = widget.items.first.$1;
    final emoji = easyNeedTiles(l10n, health: true).where((t) => t.$4 == first).firstOrNull?.$2;
    return Scaffold(
      key: const Key('easy.needs.when'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xl),
          children: [
            Align(alignment: Alignment.centerLeft, child: _back(context)),
            const SizedBox(height: HallySpace.md),
            if (widget.items.length == 1 && emoji != null) Text(emoji, textAlign: TextAlign.center, style: _emoji.copyWith(fontSize: 64)),
            Text(widget.items.map((i) => i.$1).join(', '),
                textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 28, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.lg),
            Text(l10n.easyNeedWhen, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.md),
            FilledButton(
              key: const Key('easy.needs.today'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(72), textStyle: _easyText.copyWith(fontSize: 22)),
              onPressed: _busy ? null : () => _send(true),
              child: Text(l10n.easyNeedToday),
            ),
            const SizedBox(height: HallySpace.sm + 2),
            OutlinedButton(
              key: const Key('easy.needs.noRush'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(72), textStyle: _easyText.copyWith(fontSize: 22)),
              onPressed: _busy ? null : () => _send(false),
              child: Text(l10n.easyNeedNoRush),
            ),
            const SizedBox(height: HallySpace.xl),
            Material(
              color: HallyColors.softOf(HallyColors.cherry, b),
              borderRadius: BorderRadius.circular(HallyRadius.lg),
              child: InkWell(
                key: const Key('easy.needs.whenSay'),
                borderRadius: BorderRadius.circular(HallyRadius.lg),
                onTap: _say,
                child: Padding(
                  padding: const EdgeInsets.all(HallySpace.md),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(HallyIcons.microphone, size: 24, color: HallyColors.readableOn(HallyColors.cherry, b)),
                    const SizedBox(width: HallySpace.sm),
                    Flexible(
                      child: Text(_listening ? l10n.easyVoiceListening : l10n.easyNeedWhenVoice,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(color: HallyColors.readableOn(HallyColors.cherry, b), fontWeight: FontWeight.w700)),
                    ),
                  ]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
