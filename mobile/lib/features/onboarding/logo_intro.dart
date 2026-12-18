import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/token_storage.dart';
import '../../core/design/brand_motion.dart';
import '../../core/design/tokens.dart';

/// Whether this phone has already played the logo intro (it plays once, on the very first open).
abstract interface class IntroStore {
  Future<bool> seen();
  Future<void> markSeen();
}

class SecureIntroStore implements IntroStore {
  SecureIntroStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  final FlutterSecureStorage _storage;
  static const _key = 'logo_intro_seen';

  @override
  Future<bool> seen() async {
    try {
      return await _storage.read(key: _key) == '1';
    } catch (_) {
      return true; // Unsure: better to skip the intro than to show it on every launch.
    }
  }

  @override
  Future<void> markSeen() async {
    try {
      await _storage.write(key: _key, value: '1');
    } catch (_) {}
  }
}

final introStoreProvider = Provider<IntroStore>((ref) => SecureIntroStore());

/// Shows the logo intro over [child] (the welcome screen) the first time, then cross-fades to it.
class IntroGate extends ConsumerStatefulWidget {
  const IntroGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IntroGate> createState() => _IntroGateState();
}

class _IntroGateState extends ConsumerState<IntroGate> {
  /// null while the flag loads: an empty canvas, so the welcome screen never flashes before the intro.
  bool? _show;

  @override
  void initState() {
    super.initState();
    final store = ref.read(introStoreProvider);
    store.seen().then((seen) {
      if (!mounted) return;
      setState(() => _show = !seen);
      // Marked at once, so closing the app mid-intro doesn't replay it.
      if (!seen) store.markSeen();
    });
  }

  @override
  Widget build(BuildContext context) {
    final Widget current = switch (_show) {
      null => const Scaffold(key: ValueKey('intro.wait')),
      true => Scaffold(
          key: const ValueKey('intro'),
          body: HallyLogoIntro(onDone: () => setState(() => _show = false)),
        ),
      false => KeyedSubtree(key: const ValueKey('intro.done'), child: widget.child),
    };
    return AnimatedSwitcher(duration: HallyMotion.slow, switchInCurve: HallyMotion.curve, child: current);
  }
}
