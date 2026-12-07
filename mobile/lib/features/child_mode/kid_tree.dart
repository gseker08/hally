import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/token_storage.dart';
import '../../core/design/brand.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../messages/kid_chats.dart';
import 'child_mode_repository.dart';
import 'package:hally/core/design/icons.dart';

/// The tree's level from lifetime cherries. Each level needs five more cherries than the one before
/// (0, 10, 25, 45, 70, 100, 135, ...), so the first levels come quickly and later ones take a while.
class KidLevel {
  const KidLevel._(this.level, this.from, this.to, this.earned);

  factory KidLevel.of(int earned) {
    var level = 1;
    while (threshold(level + 1) <= earned) {
      level++;
    }
    return KidLevel._(level, threshold(level), threshold(level + 1), earned);
  }

  /// Cherries needed to reach [level].
  static int threshold(int level) => 5 * (level - 1) * (level + 2) ~/ 2;

  final int level;
  final int from;
  final int to;
  final int earned;

  int get left => to - earned;
  double get progress => ((earned - from) / (to - from)).clamp(0.0, 1.0);

  /// "Tohum", "Filiz", ... "Kiraz Efsanesi" (seven names; every level past seven is a legend).
  String name(AppLocalizations l10n) => switch (level) {
        1 => l10n.kidLevel1,
        2 => l10n.kidLevel2,
        3 => l10n.kidLevel3,
        4 => l10n.kidLevel4,
        5 => l10n.kidLevel5,
        6 => l10n.kidLevel6,
        _ => l10n.kidLevel7,
      };
}

/// One badge: the server sends the ids a child has; the phone knows them all.
class KidBadge {
  const KidBadge(this.id, this.icon, this.color);

  final String id;

  /// Null draws the cherry mark.
  final IconData? icon;
  final Color color;

  static const all = [
    KidBadge('first_cherry', null, HallyColors.cherry),
    KidBadge('helper', HallyIcons.broom, HallyColors.sage),
    KidBadge('habit_hero', HallyIcons.repeat, HallyColors.mist),
    KidBadge('feelings', HallyIcons.heart, HallyColors.cherry),
    KidBadge('sleep_hero', HallyIcons.moon, HallyColors.lavender),
    KidBadge('busy_bee', HallyIcons.bookOpen, HallyColors.butter),
    KidBadge('bag_ready', HallyIcons.backpack, HallyColors.peach),
    KidBadge('streak_7', HallyIcons.fire, HallyColors.peach),
    KidBadge('screen_free', HallyIcons.tree, HallyColors.sage),
    KidBadge('first_reward', HallyIcons.gift, HallyColors.lavender),
  ];

  Widget glyph(Brightness b, double size) => icon == null
      ? HallyMark(size: size * 1.15, colors: b == Brightness.dark ? HallyMarkColors.onDark : HallyMarkColors.onLight)
      : Icon(icon, size: size, color: HallyColors.accent(color, b));

  String title(AppLocalizations l10n) => switch (id) {
        'first_cherry' => l10n.kidBadgeFirstCherry,
        'helper' => l10n.kidBadgeHelper,
        'habit_hero' => l10n.kidBadgeHabitHero,
        'feelings' => l10n.kidBadgeFeelings,
        'sleep_hero' => l10n.kidBadgeSleepHero,
        'busy_bee' => l10n.kidBadgeBusyBee,
        'bag_ready' => l10n.kidBadgeBagReady,
        'streak_7' => l10n.kidBadgeStreak,
        'screen_free' => l10n.kidBadgeScreenFree,
        _ => l10n.kidBadgeFirstReward,
      };

  String how(AppLocalizations l10n) => switch (id) {
        'first_cherry' => l10n.kidBadgeFirstCherryHow,
        'helper' => l10n.kidBadgeHelperHow,
        'habit_hero' => l10n.kidBadgeHabitHeroHow,
        'feelings' => l10n.kidBadgeFeelingsHow,
        'sleep_hero' => l10n.kidBadgeSleepHeroHow,
        'busy_bee' => l10n.kidBadgeBusyBeeHow,
        'bag_ready' => l10n.kidBadgeBagReadyHow,
        'streak_7' => l10n.kidBadgeStreakHow,
        'screen_free' => l10n.kidBadgeScreenFreeHow,
        _ => l10n.kidBadgeFirstRewardHow,
      };
}

const _gold = Color(0xFFD9A441);
const goldenCherry = HallyMarkColors(cherry: _gold, stem: HallyColors.cherryStem, leaf: HallyColors.leaf, shine: true);

/// The top of the tree tab: "Ağacım · Seviye 4", the level name and a bar to the next level, the tree with today's
/// cherries on it, badges and "Aileme göster".
class KidTreeSection extends StatefulWidget {
  const KidTreeSection({super.key, required this.home});

  final ChildHome home;

  @override
  State<KidTreeSection> createState() => _KidTreeSectionState();
}

class _KidTreeSectionState extends State<KidTreeSection> {
  final _shot = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final home = widget.home;
    final lv = KidLevel.of(home.earned);
    final next = home.nextReward;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KidLevelUpListener(childId: home.childId, level: lv.level),
        RepaintBoundary(
          key: _shot,
          child: Container(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, HallySpace.sm),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [HallyColors.softOf(HallyColors.sage, b), theme.scaffoldBackgroundColor],
              ),
              borderRadius: BorderRadius.circular(HallyRadius.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  HallyAvatar(name: home.firstName, size: 48),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l10n.kidTreeTitle(lv.level),
                          key: const Key('kid.tree.level'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      Text(lv.name(l10n),
                          style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.accent(HallyColors.peach, b))),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: lv.progress),
                            duration: const Duration(milliseconds: 900),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, __) => LinearProgressIndicator(
                                  value: v,
                                  minHeight: 10,
                                  backgroundColor: theme.colorScheme.surface,
                                  color: HallyColors.accent(HallyColors.cherry, b),
                                  semanticsLabel: l10n.kidLevelNext(lv.left),
                                )),
                      ),
                      const SizedBox(height: 4),
                      Text(l10n.kidLevelNext(lv.left), style: theme.textTheme.bodySmall),
                    ]),
                  ),
                ]),
                CherryTree(cherries: home.balance, level: lv.level),
                Text(
                  next == null ? l10n.kidTreeCount(home.balance) : l10n.kidTreeRewardLeft(home.balance, next.title, next.cost - home.balance),
                  key: const Key('kid.tree.caption'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: HallySpace.md),
        _BadgesCard(earned: home.badges.toSet()),
        const SizedBox(height: HallySpace.sm),
        FilledButton.icon(
          key: const Key('kid.tree.show'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => _show(context, lv.level),
          icon: const Icon(HallyIcons.paperPlaneRight),
          label: Text(l10n.kidShowFamily),
        ),
      ],
    );
  }

  /// "Aileme göster": a picture of the tree goes to the chat of the adult the child picks.
  Future<void> _show(BuildContext context, int level) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final userId = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (_) => const _PickAdult());
    if (userId == null || !mounted) return;
    try {
      final boundary = _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      await ProviderScope.containerOf(this.context, listen: false)
          .read(kidChatsApiProvider)
          .sendPhoto(userId, png!.buffer.asUint8List(), 'agacim.png', 'image/png', caption: l10n.kidShowCaption(level));
      HapticFeedback.mediumImpact();
      messenger.showSnackBar(SnackBar(content: Text(l10n.kidShowSent)));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }
}

class _PickAdult extends ConsumerWidget {
  const _PickAdult();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final chats = ref.watch(kidChatListProvider);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l10n.kidShowPick, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: HallySpace.sm),
          ...chats.when(
            loading: () => [const Padding(padding: EdgeInsets.all(HallySpace.lg), child: HallyLoading())],
            error: (_, __) => [HallyErrorState(onRetry: () => ref.invalidate(kidChatListProvider))],
            data: (list) => list.chats.isEmpty
                ? [Text(l10n.callNoOne)]
                : [
                    for (final c in list.chats)
                      ListTile(
                        key: Key('kid.tree.to.${c.otherUserId ?? c.key}'),
                        leading: HallyAvatar(name: c.otherName ?? '', size: 44),
                        title: Text((c.otherName ?? '').split(' ').first, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                        onTap: () => Navigator.of(context).pop(c.otherUserId ?? c.key),
                      ),
                  ],
          ),
        ]),
      ),
    );
  }
}

class _BadgesCard extends StatelessWidget {
  const _BadgesCard({required this.earned});

  final Set<String> earned;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final count = KidBadge.all.where((x) => earned.contains(x.id)).length;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(HallyIcons.trophy, color: HallyColors.accent(HallyColors.peach, b)),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.kidBadges, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            Text('$count/${KidBadge.all.length}', key: const Key('kid.badges.count'), style: theme.textTheme.titleSmall),
          ]),
          const SizedBox(height: HallySpace.sm),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final badge in KidBadge.all) _BadgeChip(badge: badge, has: earned.contains(badge.id)),
            ],
          ),
        ]),
      ),
    );
  }
}

class _BadgeChip extends StatelessWidget {
  const _BadgeChip({required this.badge, required this.has});

  final KidBadge badge;
  final bool has;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Semantics(
      button: true,
      label: '${badge.title(l10n)}${has ? '' : ', ${l10n.kidBadgeLocked}'}',
      child: InkResponse(
        key: Key('kid.badge.${badge.id}'),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Opacity(opacity: has ? 1 : 0.35, child: badge.glyph(b, 56)),
                const SizedBox(height: HallySpace.sm),
                Text(badge.title(l10n), textAlign: TextAlign.center, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(has ? l10n.kidBadgeHave : badge.how(l10n), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
              ]),
            ),
          ),
        ),
        child: ExcludeSemantics(
          child: Container(
            width: 54,
            height: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: has ? HallyColors.softOf(badge.color, b) : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              shape: BoxShape.circle,
              border: Border.all(color: has ? HallyColors.accent(badge.color, b) : Colors.transparent, width: 2),
            ),
            child: has ? badge.glyph(b, 26) : Icon(HallyIcons.lock, size: 20, color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6)),
          ),
        ),
      ),
    );
  }
}

/// A cherry tree that grows with the level; its cherries are the jar's balance (up to the slots it has) and every
/// level past the first hangs a golden cherry (up to three).
///
/// It comes alive when shown: the crown grows in, the cherries pop onto the branches one by one (golden ones last)
/// and the tree sways gently a couple of times before it rests. New cherries earned while it is on screen pop in the
/// same way. Nothing moves when the phone asks for reduced motion.
class CherryTree extends StatefulWidget {
  const CherryTree({super.key, required this.cherries, required this.level, this.height = 270});

  final int cherries;
  final int level;
  final double height;

  // Where cherries hang, as fractions of the crown's box.
  static const _slots = [
    Offset(0.32, 0.30),
    Offset(0.47, 0.17),
    Offset(0.62, 0.24),
    Offset(0.72, 0.45),
    Offset(0.22, 0.52),
    Offset(0.52, 0.50),
    Offset(0.82, 0.58),
    Offset(0.38, 0.65),
    Offset(0.62, 0.68),
    Offset(0.13, 0.36),
    Offset(0.85, 0.30),
    Offset(0.28, 0.78),
    Offset(0.73, 0.80),
    Offset(0.50, 0.33),
    Offset(0.42, 0.45),
    Offset(0.58, 0.86),
  ];
  static const _golden = [Offset(0.74, 0.12), Offset(0.18, 0.18), Offset(0.92, 0.46)];

  @override
  State<CherryTree> createState() => _CherryTreeState();
}

class _CherryTreeState extends State<CherryTree> with SingleTickerProviderStateMixin {
  // 0–0.25 crown grows, 0.15–0.6 cherries pop in turn, 0.55–1 two soft sways that fade out.
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  /// Cherries already hanging before the current animation (they stay put while the new ones pop).
  int _from = 0;
  bool _grow = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void didUpdateWidget(CherryTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cherries > oldWidget.cherries && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _from = math.min(oldWidget.cherries, CherryTree._slots.length);
      _grow = false;
      _c.forward(from: 0.15);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final level = widget.level;
    final height = widget.height;
    // From a small tree at level 1 to full size at level 5.
    final grow = 0.62 + 0.38 * (math.min(level, 5) - 1) / 4;
    final shown = math.min(widget.cherries, CherryTree._slots.length);
    final golden = math.min(level - 1, CherryTree._golden.length);
    return SizedBox(
      height: height,
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        final ch = height * 0.66 * grow;
        final crown = Size(math.min(w, ch * 1.5), ch);
        // The crown sits on a trunk that stands on the ground line (92% down).
        final crownTopLeft = Offset((w - crown.width) / 2, height * 0.92 - height * 0.22 - crown.height);
        final cherry = 26.0 * (0.8 + 0.2 * grow);
        return AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            final crownIn = _grow ? Curves.easeOutBack.transform((t / 0.25).clamp(0.0, 1.0)) : 1.0;
            // Fading sway around the foot of the trunk.
            final sway = t < 0.55 ? 0.0 : math.sin((t - 0.55) / 0.45 * math.pi * 4) * 0.018 * (1 - (t - 0.55) / 0.45);
            final popping = shown + golden - _from;
            double popAt(int i) {
              if (i < _from) return 1;
              final start = 0.15 + 0.4 * (i - _from) / math.max(popping, 1);
              return Curves.easeOutBack.transform(((t - start) / 0.12).clamp(0.0, 1.0));
            }

            Widget at(Offset f, HallyMarkColors colors, Key key, double pop) => Positioned(
                  key: key,
                  left: crownTopLeft.dx + f.dx * crown.width - cherry / 2,
                  top: crownTopLeft.dy + f.dy * crown.height - cherry / 2,
                  child: Transform.scale(scale: pop, alignment: Alignment.topCenter, child: HallyMark(size: cherry, colors: colors)),
                );
            return Transform.rotate(
              angle: sway,
              origin: Offset(0, height * 0.42),
              child: Stack(
                children: [
                  Positioned.fill(child: CustomPaint(painter: _TreePainter(crownTopLeft & crown, b, crownIn))),
                  for (var i = 0; i < shown; i++) at(CherryTree._slots[i], HallyMarkColors.onLight, Key('kid.tree.cherry.$i'), popAt(i)),
                  for (var i = 0; i < golden; i++) at(CherryTree._golden[i], goldenCherry, Key('kid.tree.golden.$i'), popAt(shown + i)),
                ],
              ),
            );
          },
        );
      }),
    );
  }
}

class _TreePainter extends CustomPainter {
  _TreePainter(this.crown, this.b, [this.grow = 1]);

  final Rect crown;
  final Brightness b;

  /// 0–1 (may overshoot a little): how far the leafy crown has grown in.
  final double grow;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = b == Brightness.dark;
    final ground = size.height * 0.92;
    final cx = size.width / 2;
    canvas.drawOval(Rect.fromCenter(center: Offset(cx, ground), width: crown.width * 1.05, height: 24),
        Paint()..color = dark ? const Color(0xFF2E3A33) : HallyColors.sagePastel);
    final bark = Paint()..color = dark ? const Color(0xFF6E5646) : const Color(0xFF8A6A55);
    final trunkW = crown.width * 0.07;
    final top = crown.bottom - crown.height * 0.25;
    canvas.drawPath(
      Path()
        ..moveTo(cx - trunkW * 0.8, ground)
        ..cubicTo(cx - trunkW * 0.6, ground - 40, cx - trunkW * 0.9, top + 30, cx - trunkW * 0.5, top)
        ..lineTo(cx + trunkW * 0.5, top)
        ..cubicTo(cx + trunkW * 0.9, top + 30, cx + trunkW * 0.6, ground - 40, cx + trunkW * 0.8, ground)
        ..close(),
      bark,
    );
    final branch = Paint()
      ..color = bark.color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = trunkW * 0.45;
    canvas.drawPath(
        Path()
          ..moveTo(cx, top + 30)
          ..quadraticBezierTo(cx - crown.width * 0.15, top + 10, cx - crown.width * 0.3, top - 10),
        branch);
    canvas.drawPath(
        Path()
          ..moveTo(cx, top + 24)
          ..quadraticBezierTo(cx + crown.width * 0.15, top, cx + crown.width * 0.3, top - 20),
        branch);

    final leaves = dark
        ? [const Color(0xFF3F5A44), const Color(0xFF4A6750), const Color(0xFF557457)]
        : [const Color(0xFF9BBE90), const Color(0xFFA9C79F), const Color(0xFFB6D2AC)];
    Offset p(double x, double y) => Offset(crown.left + x * crown.width, crown.top + y * crown.height);
    final r = crown.width * (0.55 + 0.45 * grow);
    canvas.drawCircle(p(0.22, 0.55), r * 0.20, Paint()..color = leaves[0]);
    canvas.drawCircle(p(0.78, 0.53), r * 0.21, Paint()..color = leaves[0]);
    canvas.drawCircle(p(0.5, 0.48), r * 0.30, Paint()..color = leaves[1]);
    canvas.drawCircle(p(0.5, 0.2), r * 0.19, Paint()..color = leaves[2]);
  }

  @override
  bool shouldRepaint(_TreePainter old) => old.crown != crown || old.b != b || old.grow != grow;
}

/// Remembers the last level this phone celebrated; a higher one shows the golden cherry once.
abstract interface class KidLevelStore {
  Future<int?> read(String childId);
  Future<void> write(String childId, int level);
}

class SecureKidLevelStore implements KidLevelStore {
  SecureKidLevelStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  final FlutterSecureStorage _storage;

  @override
  Future<int?> read(String childId) async {
    try {
      return int.tryParse(await _storage.read(key: 'kid_level_$childId') ?? '');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String childId, int level) async {
    try {
      await _storage.write(key: 'kid_level_$childId', value: '$level');
    } catch (_) {}
  }
}

final kidLevelStoreProvider = Provider<KidLevelStore>((ref) => SecureKidLevelStore());

class KidLevelUpListener extends ConsumerStatefulWidget {
  const KidLevelUpListener({super.key, required this.childId, required this.level});

  final String childId;
  final int level;

  @override
  ConsumerState<KidLevelUpListener> createState() => _KidLevelUpListenerState();
}

class _KidLevelUpListenerState extends ConsumerState<KidLevelUpListener> {
  int? _checked;

  @override
  Widget build(BuildContext context) {
    if (_checked != widget.level) {
      _checked = widget.level;
      _check(widget.level);
    }
    return const SizedBox.shrink();
  }

  Future<void> _check(int level) async {
    final store = ref.read(kidLevelStoreProvider);
    final seen = await store.read(widget.childId);
    if (seen != null && seen >= level) return;
    await store.write(widget.childId, level);
    // The first time on this phone only remembers the level: no party for levels reached elsewhere.
    if (seen == null || !mounted) return;
    HapticFeedback.heavyImpact();
    await showDialog<void>(context: context, builder: (_) => KidLevelUpDialog(level: level));
  }
}

class KidLevelUpDialog extends StatelessWidget {
  const KidLevelUpDialog({super.key, required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = KidLevel._(level, 0, 1, 0).name(l10n);
    return Dialog(
      key: const Key('kid.levelUp'),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.lg),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.4, end: 1),
            duration: const Duration(milliseconds: 700),
            curve: Curves.elasticOut,
            builder: (_, s, child) => Transform.scale(scale: s, child: child),
            // The cherry family celebrating, with the new golden cherry on top.
            child: SizedBox(
              width: 220,
              height: 165,
              child: Stack(children: [
                ExcludeSemantics(child: Image.asset(HallyScene.party.asset, width: 220, height: 165, fit: BoxFit.contain)),
                const Positioned(top: 4, right: 18, child: HallyMark(size: 48, colors: goldenCherry)),
              ]),
            ),
          ),
          const SizedBox(height: HallySpace.md),
          Text(l10n.kidLevelUpTitle(level), textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(l10n.kidLevelUpBody(name), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
          const SizedBox(height: HallySpace.md),
          FilledButton(
            key: const Key('kid.levelUp.ok'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.kidLevelUpOk),
          ),
        ]),
      ),
    );
  }
}
