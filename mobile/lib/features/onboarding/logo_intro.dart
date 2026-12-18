import 'package:flutter/material.dart';

import '../../core/design/brand_motion.dart';
import '../../core/design/tokens.dart';

/// Whether the logo intro has played in this run of the app. It plays on every open (cold start), not again when
/// the session restarts inside the same run (sign-out, account or language change). The router keeps the app on
/// "/" until it is true.
abstract final class StartupIntro {
  static final done = ValueNotifier<bool>(false);
}

/// The app's first screen ("/"): the cherry family intro, a tap skips it. When it ends and the session is still
/// loading, the app tile stays with its cherries swaying until the router moves on.
class StartupScreen extends StatefulWidget {
  const StartupScreen({super.key});

  @override
  State<StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends State<StartupScreen> {
  bool _intro = !StartupIntro.done.value;

  void _finish() {
    if (!mounted) return;
    setState(() => _intro = false);
    StartupIntro.done.value = true;
  }

  @override
  Widget build(BuildContext context) {
    final Widget current = _intro
        ? HallyLogoIntro(key: const ValueKey('intro'), onDone: _finish)
        : const HallyStartup(key: ValueKey('intro.done'));
    return Scaffold(body: AnimatedSwitcher(duration: HallyMotion.slow, switchInCurve: HallyMotion.curve, child: current));
  }
}
