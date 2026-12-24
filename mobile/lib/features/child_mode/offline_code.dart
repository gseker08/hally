import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/token_storage.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../core/locale/units.dart';
import '../../l10n/gen/app_localizations.dart';
import '../screen_time/screen_time_repository.dart' show formatScreenDuration;
import 'child_lock.dart';
import 'child_mode_repository.dart';
import 'kid_screens.dart' show PairingCodeFormatter;

/// The amounts a code can carry and how many codes a parent can make in a day (ScreenCodes.cs on the server).
const _codeMinutes = [15, 30, 60];
const _codesPerDay = 10;

/// What typing a code led to: the minutes it carries (and the day it was made for), or how many tries are left, or how
/// long to wait, or that only going online helps now.
class CodeResult {
  const CodeResult({this.minutes, this.day, this.triesLeft = 0, this.wait, this.needsInternet = false});

  final int? minutes;
  final String? day;
  final int triesLeft;
  final Duration? wait;

  /// Too many wrong codes since the device was last online: no more tries until it is (the clock can't undo that).
  final bool needsInternet;
}

/// Extra time without internet: a parent reads out a six-digit code from their phone and this device checks it alone, with
/// the key it got the last time it was online. A code counts once. It is made for the family's day, which can differ from
/// this device's (another time zone, a code made just before midnight), so yesterday's and tomorrow's codes count too.
/// What was used waits here until the server hears it.
class OfflineCodes {
  OfflineCodes([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const maxTries = 5;
  static const wait = Duration(minutes: 15);

  /// Wrong codes allowed between two times online. The wait above goes by the device's clock, which a child can change;
  /// this count can't be changed, so guessing stays hopeless.
  static const maxMisses = 15;
  static const _name = 'hally.offline_code';

  final FlutterSecureStorage _storage;

  Future<Map<String, dynamic>> _read() async {
    final raw = await _storage.read(key: _name);
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      return {};
    }
  }

  Future<void> _write(Map<String, dynamic> s) => _storage.write(key: _name, value: jsonEncode(s));

  static String compute(String key, String day, int minutes, int serial) {
    final hash = Hmac(sha256, base64Decode(key)).convert(utf8.encode('$day|$minutes|$serial')).bytes;
    final number = hash[0] * 0x1000000 + hash[1] * 0x10000 + hash[2] * 0x100 + hash[3];
    return (number % 1000000).toString().padLeft(6, '0');
  }

  static String _day(DateTime d, [int offset = 0]) {
    final x = DateTime(d.year, d.month, d.day + offset);
    return '${x.year}-${'${x.month}'.padLeft(2, '0')}-${'${x.day}'.padLeft(2, '0')}';
  }

  /// Used codes as "day|code" (an older version kept one day's codes in `used`).
  static List<String> _used(Map<String, dynamic> s) => [
        ...(s['usedCodes'] as List? ?? const []).cast<String>(),
        if (s['usedDay'] case final String day) for (final c in (s['used'] as List? ?? const [])) '$day|$c',
      ];

  /// The key came with the child's home page. Another child's key (paired again) starts over; being online again gives
  /// back the tries.
  Future<void> saveKey(String key) async {
    final s = await _read();
    if (s['key'] != key) {
      await _write({'key': key});
    } else if ((s['misses'] as int? ?? 0) > 0 || (s['tries'] as int? ?? 0) > 0 || s['waitUntil'] != null) {
      await _write({...s, 'misses': 0, 'tries': 0, 'waitUntil': null});
    }
  }

  Future<bool> hasKey() async => (await _read())['key'] != null;

  /// Checks a typed code. A right one is used up only by [markUsed], once the lock took the minutes.
  Future<CodeResult> check(String code, {DateTime? at}) async {
    final now = at ?? DateTime.now();
    final s = await _read();
    final misses = s['misses'] as int? ?? 0;
    if (misses >= maxMisses) return const CodeResult(needsInternet: true);
    final until = DateTime.tryParse(s['waitUntil'] as String? ?? '');
    // A clock set back waits no longer than [wait].
    if (until != null && now.isBefore(until)) {
      final left = until.difference(now);
      return CodeResult(wait: left > wait ? wait : left);
    }
    final key = s['key'] as String?;
    if (key != null) {
      final used = _used(s);
      for (final offset in const [0, -1, 1]) {
        final day = _day(now, offset);
        if (used.contains('$day|$code')) continue;
        for (final minutes in _codeMinutes) {
          for (var serial = 0; serial < _codesPerDay; serial++) {
            if (compute(key, day, minutes, serial) == code) return CodeResult(minutes: minutes, day: day);
          }
        }
      }
    }
    final tries = (s['tries'] as int? ?? 0) + 1;
    final blocked = tries >= maxTries;
    await _write({
      ...s,
      'tries': blocked ? 0 : tries,
      'misses': misses + 1,
      'waitUntil': blocked ? now.add(wait).toIso8601String() : null,
    });
    if (misses + 1 >= maxMisses) return const CodeResult(needsInternet: true);
    return blocked ? const CodeResult(wait: wait) : CodeResult(triesLeft: maxTries - tries);
  }

  /// [day] is the one [check] found the code for (default: [at]'s day).
  Future<void> markUsed(String code, int usedSeconds, {String? day, DateTime? at}) async {
    final now = at ?? DateTime.now();
    final s = await _read();
    final oldest = _day(now, -3);
    await _write({
      ...s,
      'tries': 0,
      'usedDay': null,
      'used': null,
      // Kept for a few days: a code counts on the day before and after its own.
      'usedCodes': [..._used(s).where((u) => u.compareTo(oldest) >= 0), '${day ?? _day(now)}|$code'],
      'unsent': [...(s['unsent'] as List? ?? const []), {'code': code, 'usedSeconds': usedSeconds}],
    });
  }

  /// Codes the server hasn't heard of, as `POST /api/v1/child/screen` takes them.
  Future<List<Map<String, dynamic>>> unsent() async => ((await _read())['unsent'] as List? ?? const []).cast<Map<String, dynamic>>();

  Future<void> markSent(int count) async {
    final s = await _read();
    await _write({...s, 'unsent': (s['unsent'] as List? ?? const []).skip(count).toList()});
  }
}

final offlineCodesProvider = Provider<OfflineCodes>((ref) => OfflineCodes());

final _hasKeyProvider = FutureProvider.autoDispose<bool>((ref) => ref.watch(offlineCodesProvider).hasKey());

/// Child mode without internet. Where the lock runs with a limit, it says how today's time stands and takes a parent's
/// code; anywhere else it is the usual "no internet" page.
class KidOfflinePage extends ConsumerStatefulWidget {
  const KidOfflinePage({super.key, required this.error});

  final Object error;

  @override
  ConsumerState<KidOfflinePage> createState() => _KidOfflinePageState();
}

class _KidOfflinePageState extends ConsumerState<KidOfflinePage> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  Timer? _timer;
  bool _busy = false;
  String? _message;
  int? _added;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
    // Back online, the child's page returns by itself.
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _retry());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _focus.dispose();
    _code.dispose();
    super.dispose();
  }

  void _retry() {
    ref.invalidate(childHomeProvider);
    ref.invalidate(childLockStatusProvider);
  }

  Future<void> _use() async {
    if (_busy || _code.text.length != 6) return;
    final l10n = AppLocalizations.of(context);
    final codes = ref.read(offlineCodesProvider);
    final lock = ref.read(childLockProvider);
    final code = _code.text;
    setState(() => _busy = true);
    String? message;
    int? added;
    try {
      final r = await codes.check(code);
      if (r.minutes case final minutes?) {
        final used = await lock.usedToday() ?? 0;
        if (await lock.addCode(code, minutes)) {
          await codes.markUsed(code, used, day: r.day);
          added = minutes;
        } else {
          message = l10n.errorGeneric;
        }
      } else {
        message = r.needsInternet
            ? l10n.kidCodeNeedsInternet
            : r.wait != null
                ? l10n.kidCodeWait((r.wait!.inSeconds / 60).ceil())
                : l10n.kidCodeWrong(r.triesLeft);
      }
    } catch (_) {
      message = l10n.errorGeneric;
    }
    if (!mounted) return;
    ref.invalidate(childLockStatusProvider);
    _code.clear();
    if (added != null) _focus.unfocus();
    setState(() {
      _busy = false;
      _message = message;
      _added = added;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(childLockStatusProvider).value;
    final hasKey = ref.watch(_hasKeyProvider).value ?? false;
    final up = status?.state == IosLockState.up;
    final usable = status != null &&
        hasKey &&
        status.running &&
        status.limitMinutes >= 0 &&
        (up || status.state == IosLockState.open || status.state == IosLockState.notCounting);
    if (!usable) return HallyErrorState(error: widget.error, onRetry: _retry);

    final l10n = AppLocalizations.of(context);
    final lang = langOf(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final added = _added;
    final tint = added != null ? HallyColors.sage : up ? HallyColors.cherry : HallyColors.apricot;
    final left = (status.limitMinutes - status.usedMinutes).clamp(0, 24 * 60);
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          key: Key(added != null ? 'kid.offline.added' : 'kid.offline'),
          padding: const EdgeInsets.all(HallySpace.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: CircleAvatar(
                  radius: 44,
                  backgroundColor: HallyColors.softOf(tint, b),
                  child: Icon(added != null ? HallyIcons.check : up ? HallyIcons.lock : HallyIcons.cloudSlash, size: 34, color: HallyColors.accent(tint, b)),
                ),
              ),
              const SizedBox(height: HallySpace.lg),
              Text(
                added != null ? l10n.kidCodeAdded(formatScreenDuration(added * 60, lang: lang)) : up ? l10n.kidLockTitle : l10n.offlineTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: HallySpace.sm),
              if (added != null) ...[
                Text(l10n.kidCodeAddedBody, textAlign: TextAlign.center),
                const SizedBox(height: HallySpace.lg),
                FilledButton(
                  key: const Key('kid.offline.ok'),
                  onPressed: () => setState(() => _added = null),
                  child: Text(MaterialLocalizations.of(context).okButtonLabel),
                ),
              ] else ...[
                Text(up ? l10n.kidCodeBody : '${l10n.kidCodeLeft(formatScreenDuration(left * 60, lang: lang))} ${l10n.kidCodeMore}', textAlign: TextAlign.center),
                const SizedBox(height: HallySpace.lg),
                _boxes(theme, l10n),
                const SizedBox(height: HallySpace.md),
                ValueListenableBuilder(
                  valueListenable: _code,
                  builder: (_, v, __) => FilledButton(
                    key: const Key('kid.offline.use'),
                    onPressed: _busy || v.text.length != 6 ? null : _use,
                    child: Text(l10n.kidCodeUse),
                  ),
                ),
                const SizedBox(height: HallySpace.md),
                Text(
                  _message ?? l10n.kidCodeNote,
                  key: const Key('kid.offline.note'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: _message == null ? null : HallyColors.accent(HallyColors.apricot, b)),
                ),
                const SizedBox(height: HallySpace.sm),
                TextButton.icon(onPressed: _retry, icon: const Icon(HallyIcons.arrowClockwise), label: Text(l10n.retry)),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  /// Six boxes over one invisible field, so typing, deleting and pasting work as in any field.
  Widget _boxes(ThemeData theme, AppLocalizations l10n) => Stack(children: [
        ExcludeSemantics(
          child: ValueListenableBuilder(
            valueListenable: _code,
            builder: (_, v, __) => CodeBoxes(code: v.text, active: _focus.hasFocus),
          ),
        ),
        Positioned.fill(
          child: TextField(
            key: const Key('kid.offline.code'),
            controller: _code,
            focusNode: _focus,
            keyboardType: TextInputType.number,
            inputFormatters: const [PairingCodeFormatter()],
            showCursor: false,
            enableInteractiveSelection: false,
            expands: true,
            maxLines: null,
            style: const TextStyle(color: Colors.transparent),
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              hintText: l10n.kidCodeLabel,
              hintStyle: const TextStyle(color: Colors.transparent),
            ),
            onSubmitted: (_) => _use(),
          ),
        ),
      ]);
}

/// A six-digit code in boxes: read out on the parent's phone, filled in on the child's device ([active] outlines the
/// empty ones).
class CodeBoxes extends StatelessWidget {
  const CodeBoxes({super.key, required this.code, this.active = false});

  final String code;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    return Row(children: [
      for (var i = 0; i < 6; i++) ...[
        if (i > 0) const SizedBox(width: HallySpace.xs),
        Expanded(
          child: Container(
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(HallyRadius.md),
              border: Border.all(
                color: i < code.length ? Colors.transparent : active ? HallyColors.accent(HallyColors.cherry, b) : theme.colorScheme.outlineVariant,
              ),
            ),
            child: Text(i < code.length ? code[i] : '', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    ]);
  }
}
