import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/token_storage.dart' show hallySecureStorage;
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../sharing/story_card.dart' show StoryPalette;
import '../planning/planning_repository.dart';

/// "Aile serisi" (server: FamilyStreak): days in a row the family finished at least one task.
class FamilyStreak {
  const FamilyStreak({required this.days, required this.todayDone, required this.restUsedThisWeek, this.milestone});

  factory FamilyStreak.fromJson(Map<String, dynamic> j) => FamilyStreak(
        days: j['days'] as int,
        todayDone: j['todayDone'] as bool? ?? false,
        restUsedThisWeek: j['restUsedThisWeek'] as bool? ?? false,
        milestone: j['milestone'] as int?,
      );

  final int days;
  final bool todayDone;
  final bool restUsedThisWeek;

  /// Set on a day worth celebrating (3, 7, 14, 21, 30, every 50).
  final int? milestone;
}

abstract interface class StreakRepository {
  Future<FamilyStreak> get(String familyId);
}

class ApiStreakRepository implements StreakRepository {
  ApiStreakRepository(this._api);

  final ApiClient _api;

  @override
  Future<FamilyStreak> get(String familyId) async {
    try {
      final res = await _api.dio.get<Map<String, dynamic>>('/api/v1/families/$familyId/streak');
      return FamilyStreak.fromJson(res.data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }
}

final streakRepositoryProvider = Provider<StreakRepository>((ref) => ApiStreakRepository(ref.watch(apiClientProvider)));

/// Refreshes with Today, so finishing a task moves the streak.
final streakProvider = FutureProvider.autoDispose.family<FamilyStreak, String>((ref, familyId) async {
  await ref.watch(todayProvider(familyId).future);
  return ref.watch(streakRepositoryProvider).get(familyId);
});

/// Which milestones were already celebrated on this phone, so each one shows once.
abstract interface class CelebrationStore {
  Future<bool> seen(String familyId, int milestone);
  Future<void> markSeen(String familyId, int milestone);
}

class SecureCelebrationStore implements CelebrationStore {
  SecureCelebrationStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  final FlutterSecureStorage _storage;

  String _key(String familyId) => 'streak_celebrated_$familyId';

  @override
  Future<bool> seen(String familyId, int milestone) async {
    try {
      return int.tryParse(await _storage.read(key: _key(familyId)) ?? '') == milestone;
    } catch (_) {
      return true; // Unsure: better to skip a party than to repeat it on every launch.
    }
  }

  @override
  Future<void> markSeen(String familyId, int milestone) async {
    try {
      await _storage.write(key: _key(familyId), value: '$milestone');
    } catch (_) {}
  }
}

final celebrationStoreProvider = Provider<CelebrationStore>((ref) => SecureCelebrationStore());

const _flame = Color(0xFFC2410C);
const _gold = Color(0xFFFFD66B);
const _goldInk = Color(0xFF6B3A00);

/// The small "🔥 12 gün" pill in Today's top bar; tapping it explains the streak. Hidden under two days.
class StreakPill extends ConsumerWidget {
  const StreakPill({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(streakProvider(familyId)).valueOrNull;
    if (s == null || s.days < 2) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Semantics(
      button: true,
      label: l10n.streakPillSemantics(s.days),
      excludeSemantics: true,
      child: InkWell(
        key: const Key('today.streak'),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
        onTap: () => showStreakSheet(context, s),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(color: s.todayDone ? _gold : _gold.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(HallyRadius.pill)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.local_fire_department_rounded, size: 16, color: _flame),
            const SizedBox(width: 3),
            Text(l10n.streakDays(s.days), style: const TextStyle(color: _goldInk, fontWeight: FontWeight.w800, fontSize: 13)),
          ]),
        ),
      ),
    );
  }
}

Future<void> showStreakSheet(BuildContext context, FamilyStreak s) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx);
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.local_fire_department_rounded, size: 34, color: _flame),
                  const SizedBox(width: HallySpace.sm),
                  Text(l10n.streakTitle(s.days), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                ]),
                const SizedBox(height: HallySpace.sm),
                Text(l10n.streakHow, style: theme.textTheme.bodyLarge),
                const SizedBox(height: HallySpace.sm),
                Text(s.restUsedThisWeek ? l10n.streakRestUsed : l10n.streakRestLeft,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                if (!s.todayDone) ...[
                  const SizedBox(height: HallySpace.sm),
                  Text(l10n.streakTodayPending(s.days + 1), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                ],
              ],
            ),
          ),
        );
      },
    );

/// Watches the streak on Today and throws a small party (confetti, big number, share) the first time a milestone
/// is reached on this phone. Renders nothing itself.
class StreakCelebrationListener extends ConsumerStatefulWidget {
  const StreakCelebrationListener({super.key, required this.familyId});

  final String familyId;

  @override
  ConsumerState<StreakCelebrationListener> createState() => _StreakCelebrationListenerState();
}

class _StreakCelebrationListenerState extends ConsumerState<StreakCelebrationListener> {
  bool _showing = false;

  Future<void> _maybeCelebrate(FamilyStreak s) async {
    final m = s.milestone;
    if (m == null || !s.todayDone || _showing) return;
    final store = ref.read(celebrationStoreProvider);
    if (await store.seen(widget.familyId, m)) return;
    await store.markSeen(widget.familyId, m);
    if (!mounted) return;
    _showing = true;
    await showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      pageBuilder: (ctx, _, __) => StreakCelebration(days: m),
    );
    _showing = false;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(streakProvider(widget.familyId), (_, next) {
      final s = next.valueOrNull;
      if (s != null) _maybeCelebrate(s);
    });
    return const SizedBox.shrink();
  }
}

/// Full-screen "12 gün aile serisi!" with falling confetti, a share button (the weekly story card) and "Harika".
class StreakCelebration extends StatefulWidget {
  const StreakCelebration({super.key, required this.days});

  final int days;

  @override
  State<StreakCelebration> createState() => _StreakCelebrationState();
}

class _StreakCelebrationState extends State<StreakCelebration> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(seconds: 3))..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final reduce = MediaQuery.of(context).disableAnimations;
    // Same colours as the story card, so the moment and the card feel like one.
    final pal = StoryPalette.current;
    return Material(
      key: const Key('streak.celebration'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: pal.background),
        ),
        child: Stack(
        children: [
          if (!reduce) Positioned.fill(child: AnimatedBuilder(animation: _c, builder: (_, __) => CustomPaint(painter: _Confetti(_c.value)))),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(HallySpace.lg),
              child: Column(
                children: [
                  const Spacer(),
                  Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      color: _gold,
                      shape: BoxShape.circle,
                      boxShadow: [BoxShadow(color: _gold.withValues(alpha: 0.35), spreadRadius: 14)],
                    ),
                    child: const Icon(Icons.local_fire_department_rounded, size: 76, color: _flame),
                  ),
                  const SizedBox(height: HallySpace.lg),
                  Text(l10n.streakCelebrateTitle(widget.days),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.displaySmall?.copyWith(color: pal.fg, fontWeight: FontWeight.w800, height: 1.05)),
                  const SizedBox(height: HallySpace.sm),
                  Text(l10n.streakCelebrateBody,
                      textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: pal.body ?? pal.fg.withValues(alpha: 0.9))),
                  const Spacer(),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('streak.share'),
                      style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _goldInk, minimumSize: const Size.fromHeight(54)),
                      onPressed: () {
                        Navigator.of(context).pop();
                        GoRouter.of(context).push('/weekly-card');
                      },
                      icon: const Icon(Icons.ios_share_rounded),
                      label: Text(l10n.streakShare),
                    ),
                  ),
                  const SizedBox(height: HallySpace.sm),
                  TextButton(
                    key: const Key('streak.close'),
                    style: TextButton.styleFrom(foregroundColor: pal.fg, minimumSize: const Size.fromHeight(48)),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.streakClose),
                  ),
                ],
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }
}

class _Confetti extends CustomPainter {
  _Confetti(this.t);

  final double t;
  static const _colors = [_gold, HallyColors.cherry, HallyColors.mint, _flame];

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(7);
    final p = Paint();
    for (var i = 0; i < 70; i++) {
      final x = rnd.nextDouble() * size.width;
      final speed = 0.6 + rnd.nextDouble() * 0.8;
      final y = -20 + (t * speed * 1.3 + rnd.nextDouble() * 0.25) * size.height;
      if (y > size.height) continue;
      canvas.save();
      canvas.translate(x + math.sin(t * 8 + i) * 12, y);
      canvas.rotate(t * 6 * speed + i);
      p.color = _colors[i % _colors.length].withValues(alpha: (1 - t * 0.6).clamp(0.0, 1.0));
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-4, -7, 8, 14), const Radius.circular(3)), p);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Confetti old) => old.t != t;
}
