import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/design/brand.dart';
import '../../core/design/celebrate.dart';
import '../../core/design/faces.dart';
import '../../core/design/glow.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'child_lock.dart';
import '../activities/activity_screens.dart' show KidIdeasCard;
import '../allowance/allowance_screens.dart' show KidSavingsSection;
import '../asks/ask_screens.dart' show KidAskCard;
import '../bedtime/bedtime.dart' show bedtimeLaterProvider;
import '../bedtime/bedtime_screens.dart' show KidBedtimeCard, KidBedtimeScreen, KidNightView;
import '../calls/call_controller.dart' show callControllerProvider;
import '../messages/kid_chats.dart';
import '../calls/calls_repository.dart' show childCallsApiProvider;
import '../calls/kid_call.dart';
import '../exams/exams.dart' show ChildExam;
import '../location/location_screens.dart' show KidLocationCard, LocationReporterScope;
import '../special_days/special_days.dart';
import '../prep/prep_screens.dart' show KidPrepCards;
import '../special_days/special_days_screen.dart' show SpecialDayCountdownBox, specialDayCountdown, specialDayLabel;
import '../goal/goal_widgets.dart' show GoalBody, GoalMiniCard;
import '../mood/mood.dart' show moodSkippedProvider;
import '../mood/mood_widgets.dart' show KidMoodCard;
import '../../router.dart' show routerProvider;
import '../notifications/push.dart' show PushEvent, hallyMessengerKey, pushMessagingProvider;
import '../school/school_screens.dart' show KidSchoolCards;
import '../family/children.dart' show childColor;
import 'child_mode_repository.dart';
import 'kid_tree.dart';
import 'offline_code.dart' show KidOfflinePage;
import 'parent_exit.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';
import '../calls/callkit.dart';

/// "Bu telefon bir çocuğun": the child types the six-digit code from a parent's phone.
class KidPairScreen extends ConsumerStatefulWidget {
  const KidPairScreen({super.key, this.easy = false});

  /// Opened from "Bu telefon yakınımın": the same code, Kolay mod words.
  final bool easy;

  @override
  ConsumerState<KidPairScreen> createState() => _KidPairScreenState();
}

class _KidPairScreenState extends ConsumerState<KidPairScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    final l10n = AppLocalizations.of(context);
    final code = _code.text.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      setState(() => _error = l10n.kidPairInvalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(childApiProvider).pair(code);
      ref.invalidate(childSessionProvider);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.code == 'pairing.code_invalid' || e.status == 422 || e.status == 400 ? l10n.kidPairInvalid : l10n.errorGeneric;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(HallySpace.lg),
          children: [
            const Center(child: CherryIcon(size: 72)),
            const SizedBox(height: HallySpace.md),
            Text(widget.easy ? l10n.easyPairTitle : l10n.kidPairTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
            const SizedBox(height: HallySpace.sm),
            Text(widget.easy ? l10n.easyPairBody : l10n.kidPairBody, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            const SizedBox(height: HallySpace.lg),
            TextField(
              key: const Key('kid.code'),
              controller: _code,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              textAlign: TextAlign.center,
              inputFormatters: const [PairingCodeFormatter()],
              style: theme.textTheme.headlineMedium?.copyWith(letterSpacing: 12, fontWeight: FontWeight.w700),
              decoration: InputDecoration(hintText: '••••••', labelText: l10n.kidPairCode, errorText: _error),
              onSubmitted: (_) => _pair(),
            ),
            const SizedBox(height: HallySpace.md),
            FilledButton(key: const Key('kid.pair'), onPressed: _busy ? null : _pair, child: Text(l10n.kidPairButton)),
          ],
        ),
      ),
    );
  }
}

/// Keeps only the digits of what was typed or pasted. A pasted message ("Hally kodun: 482 913 …") gives its
/// first six-digit code, so a code shared over WhatsApp can be pasted as a whole.
class PairingCodeFormatter extends TextInputFormatter {
  const PairingCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final grouped = RegExp(r'(?<!\d)(\d{3})[ -]?(\d{3})(?!\d)').firstMatch(newValue.text);
    var digits = grouped != null && newValue.text.length > 6 ? '${grouped[1]}${grouped[2]}' : newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 6) digits = digits.substring(0, 6);
    return TextEditingValue(text: digits, selection: TextSelection.collapsed(offset: digits.length));
  }
}

/// The child's phone: Bugünüm, Kavanoz, Ödüller. When today's screen time is used up the lock page covers it.
class KidShell extends ConsumerStatefulWidget {
  const KidShell({super.key});

  @override
  ConsumerState<KidShell> createState() => _KidShellState();
}

class _KidShellState extends ConsumerState<KidShell> with WidgetsBindingObserver {
  int _tab = 0;

  /// The good-night page after the routine was closed (only when the phone does not lock for the night).
  bool _nightClosed = false;

  /// A child's phone has no live channel: it asks for ringing calls every few seconds while the app is open
  /// (the push wakes it when the app is in the background).
  Timer? _callPoll;
  bool _foreground = true;
  StreamSubscription<PushEvent>? _pushes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _callPoll = Timer.periodic(const Duration(seconds: 4), (t) {
      if (!_foreground) return;
      ref.read(callControllerProvider.notifier).poll();
      unawaited(_readDeviceUsed());
      // iPad/iPhone: extra minutes, bedtime and new site rules from the parents, also when no push gets through
      // (Android's lock asks every 5 s itself while closed).
      if (t.tick % 5 == 0) unawaited(_syncLock());
      // New messages without push (no Google services, or push not allowed): check now and then.
      if (t.tick % 5 == 0) ref.invalidate(kidChatListProvider);
      // Something waits for a parent's approval: its cherries show up without pulling the page down.
      if (t.tick % 5 == 0 && (ref.read(childHomeProvider).value?.today.any((i) => i.isPending) ?? false)) {
        ref.invalidate(childHomeProvider);
      }
    });
    unawaited(_registerPush());
    // Opened from the "extra time" notification: take the new limit now, not at the next round.
    unawaited(_syncLock().then((_) => _readDeviceUsed()));
  }

  /// iPad/iPhone: asks the server for the newest limit and puts it on the device; Today loads again when it changed, so
  /// "Süren doldu" goes away together with Apple's lock page.
  Future<void> _syncLock() async {
    if (!ChildLockController.isIos) return;
    final changed = await ref.read(childLockProvider).sync();
    if (changed && mounted) ref.invalidate(childHomeProvider);
  }

  /// The ring follows the phone's own count (other apps; Hally and the home screen don't count).
  Future<void> _readDeviceUsed() async {
    if (!ChildLockController.supported) return;
    final used = await ref.read(childLockProvider).usedToday();
    if (!mounted) return;
    final live = ref.read(childDeviceUsedProvider.notifier);
    if (live.state != used) live.state = used;
  }

  /// So a parent's call can ring this phone.
  Future<void> _registerPush() async {
    final push = ref.read(pushMessagingProvider);
    try {
      if (!await push.init() || !await push.requestPermission()) return;
      // While the app is open Android doesn't show pushes: show a parent's screen time change here and refresh.
      _pushes ??= push.foreground.listen((e) {
        if (!mounted) return;
        // A message from a parent (or another adult the parents allow): refresh "Ailem" and show it unless that chat is open.
        if (e.data['kind'] == 'ChildMessage') {
          ref.invalidate(kidChatListProvider);
          if (_tab != 1) {
            final text = [e.title, e.body].whereType<String>().join(': ');
            if (text.isNotEmpty) hallyMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
          }
          return;
        }
        if (e.data['kind'] != 'ChildScreen') return;
        ref.invalidate(childHomeProvider);
        // iPad/iPhone: lift (or put on) the lock at once instead of at the next round.
        unawaited(_syncLock());
        final text = [e.title, e.body].whereType<String>().join(' · ');
        if (text.isNotEmpty) hallyMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
      });
      final token = await push.token();
      if (token != null) await ref.read(childCallsApiProvider).registerPushToken(token, voipToken: await IosCallKit.waitForToken());
    } catch (_) {
      // Next app start tries again; until then calls ring while the app is open.
    }
  }

  @override
  void dispose() {
    _callPoll?.cancel();
    _pushes?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Approvals and extra minutes arrive while the app is in the background.
    _foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      ref.read(callControllerProvider.notifier).poll();
      unawaited(_syncLock().then((_) => _readDeviceUsed()));
      ref.invalidate(childHomeProvider);
      ref.invalidate(kidChatListProvider);
      // Bedtime steps open again each time the app comes back while they wait.
      ref.read(bedtimeLaterProvider.notifier).state = false;
      // Coming back from the Android settings pages after granting a permission.
      ref.invalidate(childLockStatusProvider);
    }
  }

  /// Starts the Android lock as soon as both permissions are there (and again after an update or a crash).
  Future<void> _startLock(ChildLockStatus? status) async {
    if (status == null || !status.ready || status.running) return;
    final session = await ref.read(childSessionProvider.future);
    if (session == null) return;
    await ref.read(childLockProvider).start(session.token);
    ref.invalidate(childLockStatusProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final home = ref.watch(childHomeProvider);
    ref.listen(childLockStatusProvider, (_, next) => _startLock(next.value));
    return LocationReporterScope(
        kid: true,
        child: home.when(
          loading: () => const Scaffold(body: HallyLoading()),
          error: (e, _) => Scaffold(
              body: e is ApiException && e.noAnswer ? KidOfflinePage(error: e) : HallyErrorState(error: e, onRetry: () => ref.invalidate(childHomeProvider))),
          data: (server) {
            final h = server.withScreen(server.screen.withDeviceUsed(ref.watch(childDeviceUsedProvider)));
            if (h.screen.locked && h.screen.bedtime) return KidNightView(home: h);
            // iPad/iPhone: Hally's own use is not screen time and Apple's shield closes the other apps, so Hally stays open
            // and Today says the time is up. (Android opens this page from its lock overlay.)
            final ios = ref.watch(childLockStatusProvider).value?.ios ?? ChildLockController.isIos;
            if (h.screen.locked && !ios) return KidLockView(home: h);
            final bed = h.bedtime;
            if (bed != null && bed.due && !ref.watch(bedtimeLaterProvider)) return KidBedtimeScreen(key: ValueKey(bed.done), bedtime: bed);
            if (bed != null && bed.finished && !_nightClosed && DateTime.now().difference(bed.finishedAt!).inHours < 2) {
              return KidNightView(home: h, onClose: () => setState(() => _nightClosed = true));
            }
            final pages = [_ApprovalCelebration(home: h, child: _KidToday(home: h)), const KidFamilyPage(), _KidJar(home: h), _KidRewards(home: h)];
            final unread = ref.watch(kidChatListProvider).value?.totalUnread ?? 0;
            final theme = Theme.of(context);
            final dark = theme.brightness == Brightness.dark;
            return Scaffold(
              body: Stack(children: [
                // "Sıcak ışık" on Bugünüm only; the other tabs stay plain.
                if (_tab == 0) const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow()),
                SafeArea(
                  child: RefreshIndicator(
                    onRefresh: () => ref.refresh(childHomeProvider.future),
                    child: pages[_tab],
                  ),
                ),
              ]),
              // A floating pill like the parents' bar, so the kid screen feels like the same app.
              bottomNavigationBar: SafeArea(
                minimum: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.sm),
                child: Container(
                  key: const Key('kid.nav'),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(HallyRadius.pill),
                    border: Border.all(color: dark ? HallyColors.lineDark : HallyColors.lineSoft),
                    boxShadow: HallyShadows.float(theme.brightness),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(HallyRadius.pill),
                    // The side space keeps the first and last label clear of the round ends with large text.
                    child: ColoredBox(
                      color: theme.colorScheme.surface.withValues(alpha: 0.97),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.15,
                          child: NavigationBar(
                height: 68,
                backgroundColor: Colors.transparent,
                selectedIndex: _tab,
                onDestinationSelected: (i) {
                  if (i == 0 && _tab != 0) ref.invalidate(childHomeProvider);
                  setState(() => _tab = i);
                },
                destinations: [
                  NavigationDestination(key: const Key('kid.tab.today'), icon: const Icon(HallyIcons.sun), selectedIcon: const Icon(HallyIcons.sun), label: l10n.kidTabToday),
                  NavigationDestination(
                      key: const Key('kid.tab.family'),
                      icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(HallyIcons.chatCircle)),
                      selectedIcon: const Icon(HallyIcons.chatCircle),
                      label: l10n.kidTabFamily),
                  NavigationDestination(key: const Key('kid.tab.jar'), icon: const CherryIcon(size: 24), label: l10n.kidTabTree),
                  NavigationDestination(
                      key: const Key('kid.tab.rewards'), icon: const Icon(HallyIcons.gift), selectedIcon: const Icon(HallyIcons.gift), label: l10n.kidTabRewards),
                ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ));
  }
}

/// The child's cherry total on Today: flying cherries land here and make it bounce.
final kidBalanceKey = GlobalKey<HallyBumpState>();

/// Today's rows by item id, so an approval that arrives later can start its cherries from the right row.
final _kidRowKeys = <String, GlobalKey>{};

/// When a parent approves a job the child sent ("Onay bekliyor" → done), its cherries fly into the counter on the
/// child's screen the next time Today refreshes. Waiting itself stays calm; a rejection just goes away quietly.
class _ApprovalCelebration extends StatefulWidget {
  const _ApprovalCelebration({required this.home, required this.child});

  final ChildHome home;
  final Widget child;

  @override
  State<_ApprovalCelebration> createState() => _ApprovalCelebrationState();
}

class _ApprovalCelebrationState extends State<_ApprovalCelebration> {
  @override
  void didUpdateWidget(_ApprovalCelebration oldWidget) {
    super.didUpdateWidget(oldWidget);
    final waiting = {for (final i in oldWidget.home.today) if (i.isPending) i.id};
    final approved = [for (final i in widget.home.today) if (waiting.contains(i.id) && i.isDone) i];
    if (approved.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final item in approved) {
        final row = _kidRowKeys[item.id]?.currentContext;
        if (row != null) celebrateCherries(row, count: item.cherries, earned: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Cherries already in the new total but still on their way to the counter.
final kidCherriesInFlight = ValueNotifier<int>(0);

/// A finished task: a burst on the row, and when the cherries are earned right away (no parent OK needed)
/// they fly from the row into the counter, which bounces as each one lands.
void celebrateCherries(BuildContext row, {required int count, required bool earned}) {
  if (!row.mounted) return;
  final from = centerOf(row);
  if (from == null) return;
  final width = (row.findRenderObject() as RenderBox?)?.size.width ?? 0;
  final tail = from + Offset(width / 2 - 40, 0);
  showDoneBurst(row, center: tail, color: HallyColors.cherry);
  final to = centerOf(kidBalanceKey.currentContext);
  if (!earned || to == null) return;
  // Fewer cherries fly than are earned for big rewards, so each landing adds its share and the last one the rest.
  final flying = count.clamp(1, 6);
  var left = count;
  var landed = 0;
  kidCherriesInFlight.value = count;
  flyCherries(row, from: tail, to: to, count: count, onArrive: () {
    landed++;
    left = landed == flying ? 0 : left - count ~/ flying;
    kidCherriesInFlight.value = left;
    HapticFeedback.selectionClick();
  });
}

Future<void> _act(BuildContext context, WidgetRef ref, Future<ChildHome> Function(ChildApi api) action, String Function(ChildHome) message,
    {void Function(ChildHome home)? onDone}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final home = await action(ref.read(childApiProvider));
    HapticFeedback.mediumImpact();
    onDone?.call(home);
    messenger.showSnackBar(SnackBar(content: Text(message(home))));
    ref.invalidate(childHomeProvider);
    // iPad/iPhone: time bought with cherries opens Apple's lock now, not at the next round.
    unawaited(ref.read(childLockProvider).sync());
  } on UnpairedException {
    ref.invalidate(childSessionProvider);
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.code == 'points.not_enough' ? l10n.pointsNotEnough : l10n.errorGeneric)));
  }
}

class _KidToday extends ConsumerWidget {
  const _KidToday({required this.home});

  final ChildHome home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final next = home.nextReward;
    final todo = home.today.where((i) => !i.isDone).length;
    return ListView(
      padding: const EdgeInsets.all(HallySpace.md),
      children: [
        // The child's drawn avatar (or initial in their colour), the day, the greeting and the streak.
        Row(
          children: [
            _KidAvatar(home: home),
            const SizedBox(width: HallySpace.sm + 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat('EEEE', locale).format(DateTime.now()),
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  // Holding the greeting is the hidden parent exit (no button a child could find).
                  ParentExitGesture(
                    child: Text(l10n.kidHello(home.firstName),
                        key: const Key('kid.hello'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            if (home.streakDays > 0) _StreakPill(days: home.streakDays),
          ],
        ),
        const SizedBox(height: HallySpace.md),
        if (home.bedtime case final bed? when bed.due) KidBedtimeCard(bedtime: bed),
        if (home.todayMood == null && !ref.watch(moodSkippedProvider)) const KidMoodCard(),
        const KidAskCard(),
        const KidLocationCard(),
        if (home.school case final school?) KidSchoolCards(school: school),
        if (home.prep.isNotEmpty) KidPrepCards(lists: home.prep),
        for (final exam in home.exams.take(2)) _KidExamCard(exam: exam),
        if (home.sibling case final sibling?) KidSiblingCard(sibling: sibling),
        if (home.specialDays.where((d) => d.daysLeft <= 14).firstOrNull case final day?)
          _KidSpecialDayCard(day: day, own: day.childId == home.childId),
        const _LockSetupCard(),
        _CherryCard(home: home, next: next),
        const SizedBox(height: HallySpace.sm),
        _ScreenPanel(screen: home.screen),
        if (home.screen.locked) _TimeUpActions(home: home),
        HallySectionHeader(title: l10n.kidMyTasks, count: todo),
        if (home.today.isEmpty)
          Padding(padding: const EdgeInsets.all(HallySpace.lg), child: Text(l10n.kidNoTasks, textAlign: TextAlign.center))
        else
          for (final item in home.today)
            KeyedSubtree(
              key: _kidRowKeys.putIfAbsent(item.id, GlobalKey.new),
              child: Builder(
                builder: (row) => _KidTaskCard(
                  key: Key('kid.item.${item.id}'),
                  item: item,
                  color: childColor(home.color),
                  onTap: item.isDone || item.isPending
                      ? null
                      : () => _act(context, ref, (api) => api.markDone(item), (h) => h.requireApproval ? l10n.kidDoneSent : l10n.kidDoneCherry(item.cherries),
                          onDone: (h) => celebrateCherries(row, count: item.cherries, earned: !h.requireApproval)),
                ),
              ),
            ),
      ],
    );
  }
}

/// The child's drawn look in a white ring with a soft shadow, or their initial in their colour.
class _KidAvatar extends StatelessWidget {
  const _KidAvatar({required this.home});

  final ChildHome home;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final face = HallyLooks.face(home.look);
    final color = childColor(home.color);
    return DecoratedBox(
      key: Key(face == null ? 'kid.avatar.initial' : 'kid.avatar.drawn'),
      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: HallyShadows.soft(b)),
      child: face != null
          ? HallyFaceAvatar(face: face, size: 56)
          : Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color, border: Border.all(color: HallyColors.softOf(color, b), width: 3)),
              child:
                  Text(home.firstName.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 22)),
            ),
    );
  }
}

/// "5 gün" next to the greeting: the cherry streak, on a white pill.
class _StreakPill extends StatelessWidget {
  const _StreakPill({required this.days});

  final int days;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final fire = HallyColors.accent(HallyColors.apricot, b);
    return Container(
      key: const Key('kid.streak'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.pill),
        border: Border.all(color: b == Brightness.dark ? HallyColors.lineDark : HallyColors.lineSoft),
        boxShadow: b == Brightness.dark ? null : HallyShadows.soft(b),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(HallyIcons.fire, size: 16, color: fire),
        const SizedBox(width: 4),
        Text(l10n.kidStreak(days), style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: fire)),
      ]),
    );
  }
}

/// A white (dark: surface) card with a thin border and a soft shadow: the child Today's cards in "Sıcak ışık".
BoxDecoration _kidCard(ThemeData theme, {Color? border}) {
  final b = theme.brightness;
  return BoxDecoration(
    color: theme.colorScheme.surface,
    borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
    border: Border.all(color: border ?? (b == Brightness.dark ? HallyColors.lineDark : HallyColors.lineSoft), width: border == null ? 1 : 2),
    boxShadow: b == Brightness.dark ? null : HallyShadows.soft(b),
  );
}

/// The cherry count (counting up while cherries fly in), the streak, and how far the next reward is.
class _CherryCard extends StatelessWidget {
  const _CherryCard({required this.home, required this.next});

  final ChildHome home;
  final ChildReward? next;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final cherry = HallyColors.accent(HallyColors.cherry, b);
    final reward = next;
    return Container(
      key: const Key('kid.cherryCard'),
      padding: const EdgeInsets.fromLTRB(HallySpace.sm + 4, HallySpace.md, HallySpace.md, HallySpace.md),
      decoration: _kidCard(theme),
      child: ValueListenableBuilder<int>(
        valueListenable: kidCherriesInFlight,
        builder: (_, flying, __) {
          final shown = home.balance - flying;
          return Row(
            children: [
              // The mascot lives in the counter: happy, and beaming once the next reward is reached.
              HallyMascot(size: 92, mood: reward != null && shown >= reward.cost ? HallyMascotMood.joyful : HallyMascotMood.happy),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        HallyBump(
                          key: kidBalanceKey,
                          value: shown,
                          child: Text('$shown',
                              key: const Key('kid.balance'),
                              style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: cherry, height: 1)),
                        ),
                        const SizedBox(width: HallySpace.sm),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text(l10n.kidCherries, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                          ),
                        ),
                      ],
                    ),
                    if (reward != null) ...[
                      const SizedBox(height: HallySpace.sm + 2),
                      Row(
                        children: [
                          Icon(HallyIcons.gift, size: 16, color: theme.colorScheme.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Expanded(
                              child: Text(l10n.kidNextReward(reward.title),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                          Text('${math.min(shown, reward.cost)}/${reward.cost}', style: TextStyle(fontWeight: FontWeight.w700, color: cherry)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(HallyRadius.pill),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: reward.cost == 0 ? 1 : (shown / reward.cost).clamp(0.0, 1.0)),
                          duration: (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? Duration.zero : HallyMotion.medium,
                          builder: (_, v, __) => LinearProgressIndicator(
                            value: v,
                            minHeight: 10,
                            color: cherry,
                            backgroundColor: HallyColors.softOf(HallyColors.cherry, b),
                          ),
                        ),
                      ),
                      if (reward.cost > shown) ...[
                        const SizedBox(height: 6),
                        Text(l10n.kidMore(reward.cost - shown), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// One job as a big card (at least 76pt tall): icon, title, cherries, and a 44pt done circle.
/// Waiting for a parent's OK it says "Ailene soruldu" on a butter chip.
class _KidTaskCard extends StatelessWidget {
  const _KidTaskCard({super.key, required this.item, required this.color, required this.onTap});

  final ChildItem item;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final line = b == Brightness.dark ? HallyColors.lineDark : HallyColors.lineSoft;
    final butter = HallyColors.accent(HallyColors.butter, b);
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.sm + 2),
      child: Material(
        color: item.isDone ? theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5) : theme.colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
          side: BorderSide(color: item.isPending ? butter : line, width: item.isPending ? 2 : 1),
        ),
        elevation: item.isDone || b == Brightness.dark ? 0 : 1,
        shadowColor: const Color(0xFF6E3C46).withValues(alpha: 0.14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 84),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 4),
              child: Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(18)),
                    child: Icon(item.isHabit ? HallyIcons.fire : HallyIcons.listChecks, size: 26, color: HallyColors.readableOn(color, b)),
                  ),
                  const SizedBox(width: HallySpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.title,
                            style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                                decoration: item.isDone ? TextDecoration.lineThrough : null,
                                color: item.isDone ? theme.colorScheme.onSurfaceVariant : null)),
                        if (item.isPending)
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: HallyPill(label: l10n.kidAskedFamily, color: HallyColors.butter, icon: HallyIcons.hourglassHigh),
                          )
                        else if (item.isHabit)
                          Text(l10n.kidHabit, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  const SizedBox(width: HallySpace.sm),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _DoneCircle(item: item),
                      const SizedBox(height: 4),
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('+${item.cherries}', style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(width: 2),
                        const CherryIcon(size: 14),
                      ]),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Kardeşin geliyor! 112 gün kaldı": only the count, never anything about the pregnancy.
class KidSiblingCard extends StatelessWidget {
  const KidSiblingCard({super.key, required this.sibling});

  final ChildSibling sibling;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: Container(
        key: const Key('kid.sibling'),
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.lg),
        decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.peach, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
        child: Column(children: [
          Text(sibling.babyCount > 1 ? l10n.kidSiblingsComing : l10n.kidSiblingComing,
              textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          Text('${sibling.daysLeft}',
              key: const Key('kid.sibling.days'),
              style: theme.textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w800, color: HallyColors.readableOn(HallyColors.peach, b))),
          Text(l10n.pregnancyDaysLeftUnit, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

/// "Doğum gününe 3 uyku kaldı!" for the child's own birthday, a small countdown for anyone else's day.
class _KidSpecialDayCard extends StatelessWidget {
  const _KidSpecialDayCard({required this.day, required this.own});

  final SpecialDay day;
  final bool own;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final title = own && day.kind == SpecialDayKind.birthday
        ? (day.daysLeft == 0 ? l10n.kidOwnBirthdayToday : l10n.kidOwnBirthdaySoon(day.daysLeft))
        : '${specialDayLabel(l10n, day)} · ${specialDayCountdown(l10n, day.daysLeft)}';
    return Card(
      key: const Key('kid.specialDay'),
      color: HallyColors.softOf(HallyColors.cherry, b),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Row(children: [
          SpecialDayCountdownBox(daysLeft: day.daysLeft, color: HallyColors.cherry, size: 54, solid: true),
          const SizedBox(width: HallySpace.md),
          Expanded(child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
        ]),
      ),
    );
  }
}

class _KidExamCard extends ConsumerWidget {
  const _KidExamCard({required this.exam});

  final ChildExam exam;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final locale = Localizations.localeOf(context).toLanguageTag();
    final title = switch (exam.daysLeft) {
      0 => l10n.kidExamToday(exam.subject),
      1 => l10n.kidExamTomorrow(exam.subject),
      _ => l10n.kidExamOn(DateFormat(exam.daysLeft < 7 ? 'EEEE' : 'd MMMM', locale).format(exam.date), exam.subject),
    };
    final minutes = exam.studySeconds ~/ 60;
    return Padding(
      padding: const EdgeInsets.only(bottom: HallySpace.md),
      child: Container(
        key: Key('kid.exam.${exam.id}'),
        padding: const EdgeInsets.all(HallySpace.md),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [HallyColors.softOf(HallyColors.mist, b), HallyColors.softOf(HallyColors.lavender, b)],
          ),
          borderRadius: BorderRadius.circular(HallyRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Text('📝', style: TextStyle(fontSize: 36)),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (exam.topics != null) Text(exam.topics!, style: theme.textTheme.bodyMedium),
                ]),
              ),
            ]),
            if (exam.daysLeft > 0) ...[
              const SizedBox(height: HallySpace.sm),
              Container(
                padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.xs, HallySpace.xs),
                decoration: BoxDecoration(color: theme.colorScheme.surface.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(HallyRadius.md)),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      exam.state == 'Done'
                          ? l10n.kidExamStudyDone
                          : minutes > 0
                              ? l10n.kidExamStudied(minutes)
                              : l10n.kidExamStudyPrompt,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (exam.state == 'Pending')
                    HallyPill(label: l10n.kidWaiting, color: HallyColors.butter)
                  else if (exam.state == 'Todo')
                    FilledButton(
                      key: Key('kid.exam.${exam.id}.studied'),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                      onPressed: () => _act(context, ref, (api) => api.examStudied(exam.id), (h) => h.requireApproval ? l10n.kidDoneSent : l10n.kidDoneCherry(1)),
                      child: Text(l10n.kidExamStudyButton),
                    ),
                ]),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DoneCircle extends StatelessWidget {
  const _DoneCircle({required this.item});

  final ChildItem item;

  @override
  Widget build(BuildContext context) {
    final color = HallyColors.accent(HallyColors.cherry, Theme.of(context).brightness);
    final filled = item.isDone || item.isPending;
    return AnimatedContainer(
      duration: HallyMotion.medium,
      width: 52,
      height: 52,
      decoration: BoxDecoration(shape: BoxShape.circle, color: filled ? color : null, border: Border.all(color: color, width: 3)),
      child: filled ? Icon(HallyIcons.check, color: Theme.of(context).colorScheme.onPrimary, size: 28) : null,
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(HallySpace.md),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(HallyRadius.md)),
        child: child,
      );
}

/// iPad/iPhone when today's time is up: ask for more, or buy minutes with cherries, without leaving Today.
class _TimeUpActions extends ConsumerStatefulWidget {
  const _TimeUpActions({required this.home});

  final ChildHome home;

  @override
  ConsumerState<_TimeUpActions> createState() => _TimeUpActionsState();
}

class _TimeUpActionsState extends ConsumerState<_TimeUpActions> {
  bool _asked = false;

  Future<void> _ask() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(childApiProvider).requestTime(15);
      if (mounted) setState(() => _asked = true);
      messenger.showSnackBar(SnackBar(content: Text(l10n.kidLockAsked)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
      // No internet: the offline page takes a parent's code instead.
      if (e is ApiException && e.noAnswer && mounted) ref.invalidate(childHomeProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final buy = widget.home.affordableScreenReward;
    return Container(
      key: const Key('kid.timeUp'),
      margin: const EdgeInsets.only(top: HallySpace.sm),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: _kidCard(theme),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l10n.kidLockTitle, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: HallySpace.sm),
        OutlinedButton(key: const Key('kid.timeUp.ask'), onPressed: _asked ? null : _ask, child: Text(_asked ? l10n.kidLockAsked : l10n.kidLockAsk)),
        if (buy != null) ...[
          const SizedBox(height: HallySpace.sm),
          OutlinedButton(
            key: const Key('kid.timeUp.buy'),
            onPressed: () => _act(context, ref, (api) => api.redeem(buy.id), (_) => l10n.kidBoughtScreen(buy.screenMinutes!)),
            child: Text(l10n.kidLockBuy(buy.cost, buy.screenMinutes!)),
          ),
        ],
      ]),
    );
  }
}

class _ScreenPanel extends StatelessWidget {
  const _ScreenPanel({required this.screen});

  final ChildScreen screen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final left = screen.minutesLeft;
    final limit = screen.limitMinutes;
    // The last five minutes turn orange (attention, never red) and the ring gives one soft pulse.
    final low = left != null && limit != null && left <= 5;
    final color = HallyColors.accent(low ? HallyColors.apricot : HallyColors.mist, b);
    final share = limit == null || limit == 0 ? 0.0 : (left! / limit).clamp(0.0, 1.0);
    final calm = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Container(
      key: const Key('kid.screenCard'),
      padding: const EdgeInsets.all(HallySpace.md),
      decoration: _kidCard(theme),
      child: Row(
        children: [
          // On open the ring drains like sand from full to what is left today.
          TweenAnimationBuilder<double>(
            key: ValueKey(low),
            tween: Tween(begin: calm ? share : 1, end: share),
            duration: const Duration(milliseconds: 1100),
            curve: Curves.easeOutCubic,
            builder: (_, v, child) => Transform.scale(
              scale: low && !calm ? 1 + 0.08 * math.sin(math.pi * ((1 - v) / (1 - share + 0.0001)).clamp(0.0, 1.0)) : 1,
              child: SizedBox.square(
                dimension: 68,
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox.expand(
                      child: CircularProgressIndicator(
                          value: v, strokeWidth: 7, strokeCap: StrokeCap.round, color: color, backgroundColor: color.withValues(alpha: 0.15))),
                  child!,
                ]),
              ),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(left == null ? '∞' : '$left', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
            ]),
          ),
          const SizedBox(width: HallySpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.kidScreenTitle,
                    style: theme.textTheme.titleMedium?.copyWith(
                        color: low ? HallyColors.readableOn(HallyColors.apricot, b) : theme.colorScheme.onSurface, fontWeight: FontWeight.w700)),
                if (left != null)
                  Text('$left ${l10n.kidScreenLeft}', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KidJar extends StatelessWidget {
  const _KidJar({required this.home});

  final ChildHome home;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final inCycle = home.streakDays > 0 && home.streakDays % 7 == 0 ? 7 : home.streakDays % 7;
    return ListView(
      padding: const EdgeInsets.all(HallySpace.md),
      children: [
        KidTreeSection(home: home),
        const SizedBox(height: HallySpace.md),
        const KidSavingsSection(),
        const _KidGoal(),
        _Panel(
          color: HallyColors.softOf(HallyColors.butter, b),
          child: Column(children: [
            Text('✨ ${l10n.kidGoldenIn(home.nextBonusIn)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 7; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: CircleAvatar(
                      radius: 15,
                      backgroundColor: i < inCycle ? HallyColors.accent(HallyColors.cherry, b) : HallyColors.softOf(HallyColors.cherry, b),
                      child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: i < inCycle ? Colors.white : null)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: HallySpace.sm),
            Text(l10n.kidGoldenBody, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          ]),
        ),
        const SizedBox(height: HallySpace.md),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            title: Text(l10n.kidThisWeek, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(l10n.kidWeekCherries(home.weekCherries)),
            leading: const CherryIcon(size: 28),
          ),
        ),
      ],
    );
  }
}

/// The family goal in the jar tab; nothing when none runs (or it fails to load).
class _KidGoal extends ConsumerWidget {
  const _KidGoal();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goal = ref.watch(kidGoalProvider).value?.goal;
    if (goal == null) return const SizedBox.shrink();
    return GoalMiniCard(
      goal: goal,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(AppLocalizations.of(context).goalTitle),
            actions: [
              Center(child: Text(AppLocalizations.of(context).goalDaysLeft(goal.daysLeft))),
              const SizedBox(width: HallySpace.md),
            ],
          ),
          body: GoalBody(goal: goal),
        ),
      )),
    );
  }
}

/// A glass jar that fills with cherries; new ones drop in with a little bounce.
class CherryJar extends StatelessWidget {
  const CherryJar({super.key, required this.count, this.width = 170});

  final int count;
  final double width;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final shown = math.min(count, 40);
    final height = width * 1.15;
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          Positioned(
            top: 0,
            child: Container(
              width: width * 0.62,
              height: 16,
              decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), borderRadius: BorderRadius.circular(6)),
            ),
          ),
          Positioned(
            top: 12,
            child: Container(
              width: width,
              height: height - 12,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.6),
                border: Border.all(color: HallyColors.line, width: 3),
                borderRadius: BorderRadius.circular(28),
              ),
              padding: const EdgeInsets.all(12),
              alignment: Alignment.bottomCenter,
              child: Wrap(
                alignment: WrapAlignment.center,
                verticalDirection: VerticalDirection.up,
                spacing: 0,
                runSpacing: -6,
                children: [
                  for (var i = 0; i < shown; i++)
                    TweenAnimationBuilder<double>(
                      key: ValueKey(i),
                      tween: Tween(begin: 0, end: 1),
                      duration: Duration(milliseconds: 300 + math.min(i, 20) * 25),
                      curve: Curves.bounceOut,
                      builder: (_, t, child) => Transform.translate(offset: Offset(0, (1 - t) * -60), child: Opacity(opacity: t.clamp(0, 1), child: child)),
                      child: const CherryIcon(size: 26),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KidRewards extends ConsumerWidget {
  const _KidRewards({required this.home});

  final ChildHome home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    return ListView(
      padding: const EdgeInsets.all(HallySpace.md),
      children: [
        Row(children: [
          Expanded(child: Text(l10n.kidRewardsTitle, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
          const CherryIcon(size: 22),
          Text(' ${home.balance}', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.accent(HallyColors.cherry, b))),
        ]),
        const SizedBox(height: HallySpace.md),
        if (home.rewards.isEmpty)
          Padding(padding: const EdgeInsets.all(HallySpace.lg), child: Text(l10n.kidNoRewards, textAlign: TextAlign.center))
        else
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final r in home.rewards)
                  ListTile(
                    key: Key('kid.reward.${r.id}'),
                    minVerticalPadding: 12,
                    leading: HallyIconBadge(
                      icon: r.screenMinutes != null ? HallyIcons.deviceMobile : HallyIcons.gift,
                      color: r.screenMinutes != null ? HallyColors.mist : HallyColors.lavender,
                    ),
                    title: Text(r.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: r.cost > home.balance
                        ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(l10n.kidMore(r.cost - home.balance)),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(value: home.balance / r.cost, borderRadius: BorderRadius.circular(4)),
                          ])
                        : r.screenMinutes != null
                            ? Text(l10n.kidScreenReward)
                            : null,
                    trailing: FilledButton(
                      key: Key('kid.buy.${r.id}'),
                      style: FilledButton.styleFrom(minimumSize: const Size(72, 40), padding: const EdgeInsets.symmetric(horizontal: 12)),
                      onPressed:
                          r.cost > home.balance ? null : () => _act(context, ref, (api) => api.redeem(r.id), (_) => r.screenMinutes != null ? l10n.kidBoughtScreen(r.screenMinutes!) : l10n.kidBought),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [Text('${r.cost} '), const CherryIcon(size: 16)]),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Today's screen time is used up. The Android lock (next step) shows the same page over every app; calls and the
/// family stay reachable.
class KidLockView extends ConsumerStatefulWidget {
  const KidLockView({super.key, required this.home});

  final ChildHome home;

  @override
  ConsumerState<KidLockView> createState() => _KidLockViewState();
}

class _KidLockViewState extends ConsumerState<KidLockView> {
  bool _asked = false;
  Timer? _poll;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final h = widget.home;
    final buy = h.affordableScreenReward;
    // Without a time reward to buy, say why, so "kirazla süre al" on the phone's lock page doesn't lead nowhere.
    final cheapest = (h.rewards.where((r) => r.screenMinutes != null).toList()..sort((a, b) => a.cost.compareTo(b.cost))).firstOrNull;
    final cherryNote = buy != null
        ? null
        : cheapest == null
            ? l10n.kidLockNoTimeReward
            : l10n.kidLockNeedCherries(cheapest.cost - h.balance, cheapest.screenMinutes!);
    final used = h.screen.usedSeconds ~/ 60;
    return Scaffold(
      key: const Key('kid.lock'),
      backgroundColor: HallyColors.softOf(HallyColors.cherry, b),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(HallySpace.lg),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - HallySpace.lg * 2),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(),
                    Center(
                      child: ParentExitGesture(
                        // "Süren doldu": the cherry settles in and dozes off (one floating "z"), a calm stop rather than a slammed door.
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: (MediaQuery.maybeDisableAnimationsOf(context) ?? false) ? 1 : 0, end: 1),
                          duration: const Duration(milliseconds: 1600),
                          builder: (_, t, __) => SizedBox(
                            width: 140,
                            height: 120,
                            child: Stack(alignment: Alignment.center, children: [
                              Transform.scale(
                                scale: Curves.easeOutBack.transform((t / 0.45).clamp(0.0, 1.0)),
                                child: CircleAvatar(radius: 48, backgroundColor: theme.colorScheme.surface, child: const CherryIcon(size: 56)),
                              ),
                              if (t > 0.4)
                                Positioned(
                                  right: 18 - 6 * ((t - 0.4) / 0.6),
                                  top: 14 - 22 * ((t - 0.4) / 0.6),
                                  child: Opacity(
                                    opacity: math.sin(math.pi * ((t - 0.4) / 0.6)).clamp(0.0, 1.0),
                                    child: Text('z', style: theme.textTheme.titleLarge?.copyWith(color: HallyColors.accent(HallyColors.lavender, b), fontWeight: FontWeight.w700)),
                                  ),
                                ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: HallySpace.md),
                    Text(l10n.kidLockTitle, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.accent(HallyColors.cherry, b))),
                    const SizedBox(height: HallySpace.sm),
                    Text('${l10n.kidLockUsed(_duration(l10n, used))}\n${l10n.kidLockTomorrow}', textAlign: TextAlign.center),
                    const SizedBox(height: HallySpace.lg),
                    KidIdeasCard(requireApproval: h.requireApproval),
                    const Spacer(),
                    const SizedBox(height: HallySpace.md),
                    if (buy != null) ...[
                      OutlinedButton(
                        key: const Key('kid.lock.buy'),
                        style: OutlinedButton.styleFrom(backgroundColor: theme.colorScheme.surface),
                        onPressed: () => _act(context, ref, (api) => api.redeem(buy.id), (_) => l10n.kidBoughtScreen(buy.screenMinutes!)),
                        child: Text(l10n.kidLockBuy(buy.cost, buy.screenMinutes!)),
                      ),
                      const SizedBox(height: HallySpace.sm),
                    ],
                    if (cherryNote != null) ...[
                      Text(cherryNote, key: const Key('kid.lock.cherryNote'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                      const SizedBox(height: HallySpace.sm),
                    ],
                    OutlinedButton(
                      key: const Key('kid.lock.ask'),
                      style: OutlinedButton.styleFrom(backgroundColor: theme.colorScheme.surface),
                      onPressed: _asked
                          ? null
                          : () async {
                              final messenger = ScaffoldMessenger.of(context);
                              try {
                                await ref.read(childApiProvider).requestTime(15);
                                setState(() => _asked = true);
                                // A parent's "Evet" adds the minutes; look for it now and then so the lock opens by itself.
                                _poll ??= Timer.periodic(const Duration(seconds: 15), (_) => ref.invalidate(childHomeProvider));
                                messenger.showSnackBar(SnackBar(content: Text(l10n.kidLockAsked)));
                              } catch (e) {
                                messenger.showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
                                if (e is ApiException && e.noAnswer && mounted) ref.invalidate(childHomeProvider);
                              }
                            },
                      child: Text(_asked ? l10n.kidLockAsked : l10n.kidLockAsk),
                    ),
                    const SizedBox(height: HallySpace.sm),
                    OutlinedButton.icon(
                      key: const Key('kid.lock.call'),
                      onPressed: () => showKidCallSheet(context),
                      icon: const Icon(HallyIcons.videoCamera),
                      label: Text(l10n.kidLockCall),
                    ),
                    const SizedBox(height: HallySpace.sm),
                    Row(children: [
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => launchUrl(Uri.parse('tel:112')),
                          icon: const Icon(HallyIcons.phone),
                          label: Text(l10n.kidLockEmergency),
                        ),
                      ),
                      Expanded(
                        child: TextButton.icon(
                          onPressed: () => ref.invalidate(childHomeProvider),
                          icon: const Icon(HallyIcons.arrowClockwise),
                          label: Text(l10n.kidLockCheck),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _duration(AppLocalizations l10n, int minutes) => minutes >= 60 ? l10n.kidHoursMinutes(minutes ~/ 60, minutes % 60) : l10n.kidMinutes(minutes);
}

/// Android: the permissions the screen lock needs; iPad/iPhone: Screen Time access and the apps a parent picks. Set up
/// once by a parent on the child's device.
class _LockSetupCard extends ConsumerWidget {
  const _LockSetupCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(childLockStatusProvider).value;
    if (status == null || !status.supported) return const SizedBox.shrink();
    if (status.ios) return _IosLockSetup(status: status);
    if (status.complete) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final lock = ref.read(childLockProvider);
    Widget step(Key key, String title, bool done, Future<void> Function() open, {String? subtitle}) => ListTile(
          key: key,
          contentPadding: EdgeInsets.zero,
          leading: Icon(done ? HallyIcons.checkCircle : HallyIcons.circle, color: done ? HallyColors.accent(HallyColors.sage, theme.brightness) : null),
          title: Text(title),
          subtitle: subtitle == null ? null : Text(subtitle),
          trailing: done ? null : TextButton(onPressed: open, child: Text(l10n.kidLockSetupOpen)),
        );
    return Card(
      key: const Key('kid.lockSetup'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.sm, HallySpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.kidLockSetupTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(l10n.kidLockSetupBody, style: theme.textTheme.bodySmall),
            step(const Key('kid.lockSetup.usage'), l10n.kidLockSetupUsage, status.usageAccess, lock.openUsageAccess),
            step(const Key('kid.lockSetup.overlay'), l10n.kidLockSetupOverlay, status.overlay, lock.openOverlay),
            step(const Key('kid.lockSetup.web'), l10n.kidLockSetupWeb, status.web, lock.startWeb, subtitle: l10n.kidLockSetupWebBody),
            step(const Key('kid.lockSetup.admin'), l10n.kidLockSetupAdmin, status.admin, lock.requestAdmin, subtitle: l10n.kidLockSetupAdminBody),
          ],
        ),
      ),
    );
  }
}

/// iPad/iPhone child lock setup (Apple's Screen Time API): the parent approves Hally's access with their Apple ID, then
/// everything counts and closes at the limit. Apps that stay open, are always closed or show on the parents' phones are
/// optional, behind the small "change apps" link.
class _IosLockSetup extends ConsumerWidget {
  const _IosLockSetup({required this.status});

  final ChildLockStatus status;

  // Apple's approval sheet sends the app to the background, and coming back rebuilds the child home, so this card can be
  // gone by the time the approval returns. Everything after an await goes through the container, never this card's ref.
  Future<void> _authorize(BuildContext context, ProviderContainer container) async {
    final l10n = AppLocalizations.of(context);
    try {
      await container.read(childLockProvider).authorize();
    } on PlatformException catch (e) {
      if (e.code == 'denied') return;
      hallyMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(switch (e.code) {
        'notChild' => l10n.kidLockIosNotChild,
        'managed' => l10n.kidLockIosManaged,
        _ => l10n.kidLockIosUnavailable,
      })));
      return container.invalidate(childLockStatusProvider);
    }
    container.invalidate(childLockStatusProvider);
    // The parent is still holding the device: show that the lock is on, with the optional choices.
    final here = context.mounted ? context : container.read(routerProvider).routerDelegate.navigatorKey.currentContext;
    if (here != null && here.mounted) _showChoices(here, container, status);
  }

  /// Apple's picker for [kind]: whether the parent saved, or null when a parent has to allow it first (or it failed).
  Future<bool?> _open(ProviderContainer ref, String kind, {VoidCallback? onLocked, VoidCallback? onFailed}) async {
    final token = (await ref.read(childSessionProvider.future))?.token;
    if (token == null) return null;
    try {
      final saved = await ref.read(childLockProvider).pick(kind, token);
      if (saved) ref.invalidate(childLockStatusProvider);
      return saved;
    } on PlatformException catch (e) {
      (e.code == 'needsApproval' ? onLocked : onFailed)?.call();
      return null;
    }
  }

  Future<void> _pick(BuildContext context, ProviderContainer ref, String kind) async {
    final l10n = AppLocalizations.of(context);
    void failed() => hallyMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(l10n.kidLockIosUnavailable)));
    var locked = false;
    var saved = await _open(ref, kind, onLocked: () => locked = true, onFailed: failed);
    if (locked && context.mounted) {
      final approved = await showModalBottomSheet<bool>(context: context, showDragHandle: true, isScrollControlled: true, builder: (_) => const _IosApprovalSheet());
      if (approved == true && context.mounted) saved = await _open(ref, kind, onLocked: failed, onFailed: failed);
    }
    if (saved != true || !context.mounted) return;
    final status = await ref.read(childLockStatusProvider.future);
    // Saved means done: the choices close too, or it looks like the pick starts over (and they would hide the message).
    if (context.mounted) Navigator.pop(context);
    hallyMessengerKey.currentState?.showSnackBar(SnackBar(
        content: Text(switch (kind) {
      'named' when status.named == 0 => l10n.kidLockIosNamedNone,
      'named' when !status.namedSent => l10n.kidLockIosNamedWaiting,
      'named' => l10n.kidLockIosNamedSaved,
      _ => l10n.measureSaved,
    })));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    if (status.authorized) {
      return Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          key: const Key('kid.lockSetup.ios.edit'),
          onPressed: () => _showChoices(context, ProviderScope.containerOf(context, listen: false), status),
          icon: const Icon(HallyIcons.lock, size: 18),
          label: Text(l10n.kidLockIosEdit),
        ),
      );
    }
    return Card(
      key: const Key('kid.lockSetup'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.sm, HallySpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.kidLockSetupTitle, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(l10n.kidLockSetupBody, style: theme.textTheme.bodySmall),
            _step(context, const Key('kid.lockSetup.ios.access'), l10n.kidLockIosAccess, l10n.kidLockIosAccessBody, status.authorized,
                l10n.kidLockSetupOpen, () => _authorize(context, ProviderScope.containerOf(context, listen: false)), changeable: false),
          ],
        ),
      ),
    );
  }

  List<Widget> _pickSteps(BuildContext context, ProviderContainer ref, ChildLockStatus status) {
    final l10n = AppLocalizations.of(context);
    return [
      _step(context, const Key('kid.lockSetup.ios.free'), l10n.kidLockIosFree, l10n.kidLockIosFreeBody, status.free > 0, l10n.kidLockIosChoose,
          () => _pick(context, ref, 'free'), optional: true),
      _step(context, const Key('kid.lockSetup.ios.blocked'), l10n.kidLockIosBlocked, l10n.kidLockIosBlockedBody, status.blocked > 0,
          l10n.kidLockIosChoose, () => _pick(context, ref, 'blocked'), optional: true),
      _step(context, const Key('kid.lockSetup.ios.named'), l10n.kidLockIosNamed, l10n.kidLockIosNamedBody, status.named > 0,
          l10n.kidLockIosChoose, () => _pick(context, ref, 'named'), optional: true),
    ];
  }

  Widget _step(BuildContext context, Key key, String title, String subtitle, bool done, String action, VoidCallback onTap, {bool optional = false, bool changeable = true}) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return ListTile(
      key: key,
      contentPadding: EdgeInsets.zero,
      leading: Icon(done ? HallyIcons.checkCircle : HallyIcons.circle, color: done ? HallyColors.accent(HallyColors.sage, theme.brightness) : null),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: done && !changeable ? null : TextButton(onPressed: onTap, child: Text(done || optional ? l10n.kidLockIosChange : action)),
    );
  }

  void _showChoices(BuildContext context, ProviderContainer ref, ChildLockStatus status) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.md),
          // Follows the status, so a pick saved from here shows its tick at once.
          child: Consumer(
            builder: (sheet, live, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _IosLockLine(status: live.watch(childLockStatusProvider).value ?? status),
                ..._pickSteps(sheet, ref, live.watch(childLockStatusProvider).value ?? status),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the iPad's lock does right now, and why it stays open when it does.
class _IosLockLine extends StatelessWidget {
  const _IosLockLine({required this.status});

  final ChildLockStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (text, works) = switch (status.state) {
      IosLockState.up => (l10n.kidLockIosStateUp, true),
      IosLockState.bedtime => (l10n.kidLockIosStateBedtime, true),
      IosLockState.open => (l10n.kidLockIosStateOpen(status.usedMinutes, status.limitMinutes), true),
      IosLockState.noLimit => (l10n.kidLockIosStateNoLimit, false),
      IosLockState.paused => (l10n.kidLockIosStatePaused, false),
      IosLockState.notCounting => (l10n.kidLockIosStateNotCounting, false),
    };
    final color = HallyColors.accent(works ? HallyColors.sage : HallyColors.apricot, theme.brightness);
    return Padding(
      key: Key('kid.lockState.${status.state.name}'),
      padding: const EdgeInsets.only(bottom: HallySpace.sm),
      child: Row(
        children: [
          HallyIconBadge(icon: works ? HallyIcons.lock : HallyIcons.info, color: color, size: 40),
          const SizedBox(width: HallySpace.sm),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}

/// "Bir ebeveynden onay bekleniyor": asks the parents' phones and closes with true once one of them says yes.
class _IosApprovalSheet extends ConsumerStatefulWidget {
  const _IosApprovalSheet();

  @override
  ConsumerState<_IosApprovalSheet> createState() => _IosApprovalSheetState();
}

class _IosApprovalSheetState extends ConsumerState<_IosApprovalSheet> {
  AppPicksState _state = AppPicksState.pending;
  bool _failed = false;
  bool _busy = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _ask() async {
    _timer?.cancel();
    setState(() {
      _state = AppPicksState.pending;
      _failed = false;
    });
    await _load((lock, token) => lock.askPicks(token), first: true);
    if (mounted && !_failed && _state == AppPicksState.pending) {
      _timer = Timer.periodic(const Duration(seconds: 3), (_) => _load((lock, token) => lock.picksState(token)));
    }
  }

  Future<void> _load(Future<AppPicksState> Function(ChildLockController lock, String token) call, {bool first = false}) async {
    if (_busy) return;
    _busy = true;
    try {
      final token = (await ref.read(childSessionProvider.future))?.token;
      if (token == null) return;
      final state = await call(ref.read(childLockProvider), token);
      if (!mounted) return;
      if (state == AppPicksState.approved) {
        _timer?.cancel();
        Navigator.of(context).pop(true);
        return;
      }
      if (state == AppPicksState.refused) _timer?.cancel();
      setState(() => _state = state);
    } on PlatformException {
      // A lost connection while waiting: the next check tries again.
      if (first && mounted) setState(() => _failed = true);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final refused = _state == AppPicksState.refused;
    final (title, body) = _failed
        ? (l10n.kidLockIosApproveTitle, l10n.kidLockIosApproveFailed)
        : refused
            ? (l10n.kidLockIosApproveNo, l10n.kidLockIosApproveNoBody)
            : (l10n.kidLockIosApproveTitle, l10n.kidLockIosApproveBody);
    return SafeArea(
      child: SingleChildScrollView(
        key: const Key('kid.approval'),
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const HallyIconBadge(icon: HallyIcons.lock, color: HallyColors.cherry, size: 56),
            const SizedBox(height: HallySpace.md),
            Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(body, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            if (_failed || refused) FilledButton(key: const Key('kid.approval.again'), onPressed: _ask, child: Text(l10n.kidLockIosApproveAgain)),
            TextButton(key: const Key('kid.approval.cancel'), onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
          ],
        ),
      ),
    );
  }
}
