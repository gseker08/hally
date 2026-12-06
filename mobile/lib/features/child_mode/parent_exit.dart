import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/design/tokens.dart';
import '../../core/security/parent_lock.dart';
import '../../l10n/gen/app_localizations.dart';
import 'child_lock.dart';
import 'child_mode_repository.dart';
import 'package:hally/core/design/icons.dart';

/// How long a parent holds the child's name before "Ebeveyn çıkışı" opens. Long enough that a child does not find it by
/// accident; nothing on the screen says it is there.
const parentExitHold = Duration(seconds: 3);

/// The hidden way out of child mode: holding [child] for [parentExitHold] asks for the parents' PIN.
class ParentExitGesture extends StatelessWidget {
  const ParentExitGesture({super.key, required this.child, this.elder = false});

  final Widget child;

  /// Kolay mod: a grown-up's phone, so the sheet talks about Kolay mod, not child mode.
  final bool elder;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        key: const Key('kid.parentExit'),
        behavior: HitTestBehavior.opaque,
        gestures: {
          LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(duration: parentExitHold),
            (r) => r.onLongPress = () {
              HapticFeedback.heavyImpact();
              showParentExitSheet(context, elder: elder);
            },
          ),
        },
        child: child,
      );
}

Future<void> showParentExitSheet(BuildContext context, {bool elder = false}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ParentExitSheet(elder: elder),
    );

class _ParentExitSheet extends ConsumerStatefulWidget {
  const _ParentExitSheet({this.elder = false});

  final bool elder;

  @override
  ConsumerState<_ParentExitSheet> createState() => _ParentExitSheetState();
}

class _ParentExitSheetState extends ConsumerState<_ParentExitSheet> {
  final _pad = GlobalKey<PinPadState>();
  String? _error;
  bool _busy = false;

  Future<void> _submit(String pin) async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(childApiProvider).exit(pin);
      HapticFeedback.mediumImpact();
      await ref.read(childLockProvider).stop();
      if (mounted) Navigator.of(context).pop();
      // No session any more: the router goes back to the start screen.
      ref.invalidate(childSessionProvider);
    } on ChildExitException catch (e) {
      HapticFeedback.vibrate();
      setState(() => _error = e.wrong
          ? l10n.kidExitWrong(e.triesLeft ?? 0)
          : e.blocked
              ? l10n.kidExitBlocked
              : widget.elder
                  ? l10n.easyExitNoPin
                  : l10n.kidExitNoPin);
      _pad.currentState?.clear();
    } catch (e) {
      setState(() => _error = apiErrorText(l10n, e));
      _pad.currentState?.clear();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.elder ? l10n.easyExitTitle : l10n.kidExitTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(widget.elder ? l10n.easyExitBody : l10n.kidExitBody, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: HallySpace.md),
            PinPad(key: _pad, enabled: !_busy, error: _error, onComplete: _submit),
            const SizedBox(height: HallySpace.md),
            Text(widget.elder ? l10n.easyExitHelp : l10n.kidExitHelp, textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// Four dots and a number pad. Calls [onComplete] when four digits are in.
class PinPad extends StatefulWidget {
  const PinPad({super.key, required this.onComplete, this.enabled = true, this.error, this.hint});

  final ValueChanged<String> onComplete;
  final bool enabled;
  final String? error;
  final String? hint;

  static const length = 4;

  @override
  State<PinPad> createState() => PinPadState();
}

class PinPadState extends State<PinPad> {
  String _pin = '';

  void clear() => setState(() => _pin = '');

  void _tap(String digit) {
    if (!widget.enabled || _pin.length >= PinPad.length) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += digit);
    if (_pin.length == PinPad.length) widget.onComplete(_pin);
  }

  void _back() {
    if (!widget.enabled || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final ink = HallyColors.accent(HallyColors.cherry, b);
    final message = widget.error ?? widget.hint;
    Widget key(String label, {Key? k, VoidCallback? onTap, Widget? child}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Material(
              color: onTap == null ? Colors.transparent : theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(HallyRadius.md),
              child: InkWell(
                key: k,
                borderRadius: BorderRadius.circular(HallyRadius.md),
                onTap: onTap,
                child: SizedBox(
                  height: 56,
                  child: Center(child: child ?? Text(label, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
                ),
              ),
            ),
          ),
        );
    Widget digit(String d) => key(d, k: Key('pin.$d'), onTap: () => _tap(d));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          key: const Key('pin.dots'),
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < PinPad.length; i++)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 8),
                width: 18,
                height: 18,
                decoration: BoxDecoration(shape: BoxShape.circle, color: i < _pin.length ? ink : null, border: Border.all(color: ink, width: 2.5)),
              ),
          ],
        ),
        const SizedBox(height: HallySpace.sm),
        SizedBox(
          height: 36,
          child: message == null
              ? null
              : Text(message,
                  key: const Key('pin.message'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: widget.error != null ? ink : theme.colorScheme.onSurfaceVariant, fontWeight: widget.error != null ? FontWeight.w700 : null)),
        ),
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(children: [for (final d in row) digit(d)]),
        Row(children: [
          key(''),
          digit('0'),
          key('', k: const Key('pin.back'), onTap: _back, child: const Icon(HallyIcons.backspace)),
        ]),
      ],
    );
  }
}

/// A parent sets (or changes) the exit PIN: typed twice. Changing one needs the current PIN first, or a reset
/// after the phone's own lock (face, fingerprint or the phone's code).
Future<bool?> showSetExitPinSheet(BuildContext context, String familyId, {bool hasPin = false}) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _SetExitPinSheet(familyId: familyId, hasPin: hasPin),
    );

class _SetExitPinSheet extends ConsumerStatefulWidget {
  const _SetExitPinSheet({required this.familyId, required this.hasPin});

  final String familyId;
  final bool hasPin;

  @override
  ConsumerState<_SetExitPinSheet> createState() => _SetExitPinSheetState();
}

enum _PinStep { current, fresh, repeat }

class _SetExitPinSheetState extends ConsumerState<_SetExitPinSheet> {
  final _pad = GlobalKey<PinPadState>();
  late _PinStep _step = widget.hasPin ? _PinStep.current : _PinStep.fresh;
  String? _current;
  bool _reset = false;
  String? _first;
  String? _error;
  bool _busy = false;

  void _go(_PinStep step, {String? error}) {
    setState(() {
      _step = step;
      _error = error;
    });
    _pad.currentState?.clear();
  }

  Future<void> _forgot() async {
    final ok = await ref.read(parentLockProvider).confirmPinReset();
    if (!mounted) return;
    if (!ok) {
      setState(() => _error = AppLocalizations.of(context).parentLockCancelled);
      return;
    }
    _reset = true;
    _current = null;
    _go(_PinStep.fresh);
  }

  Future<void> _entered(String pin) async {
    final l10n = AppLocalizations.of(context);
    switch (_step) {
      case _PinStep.current:
        _current = pin;
        _go(_PinStep.fresh);
        return;
      case _PinStep.fresh:
        _first = pin;
        _go(_PinStep.repeat);
        return;
      case _PinStep.repeat:
        if (pin != _first) {
          _first = null;
          _go(_PinStep.fresh, error: l10n.exitPinMismatch);
          return;
        }
    }
    setState(() => _busy = true);
    try {
      await ref.read(childModeRepositoryProvider).setExitPin(widget.familyId, pin, currentPin: _current, reset: _reset);
      ref.invalidate(childExitPinProvider(widget.familyId));
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      _busy = false;
      _first = null;
      if (e is ApiException && e.code == 'child.exit_pin_current_wrong') {
        _current = null;
        _go(_PinStep.current, error: l10n.exitPinCurrentWrong);
      } else {
        _go(widget.hasPin && !_reset ? _PinStep.current : _PinStep.fresh, error: apiErrorText(l10n, e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (title, hint) = switch (_step) {
      _PinStep.current => (l10n.exitPinCurrent, l10n.exitPinCurrentHint),
      _PinStep.fresh => (l10n.exitPinNew, l10n.exitPinNewHint),
      _PinStep.repeat => (l10n.exitPinRepeat, null),
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, key: const Key('pin.title'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.md),
            PinPad(key: _pad, enabled: !_busy, error: _error, hint: hint, onComplete: _entered),
            if (_step == _PinStep.current)
              TextButton.icon(
                key: const Key('pin.reset'),
                onPressed: _busy ? null : _forgot,
                icon: const Icon(HallyIcons.fingerprint),
                label: Text(l10n.exitPinReset),
              ),
          ],
        ),
      ),
    );
  }
}
