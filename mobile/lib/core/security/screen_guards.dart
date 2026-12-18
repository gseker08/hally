import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/gen/app_localizations.dart';
import '../auth/auth_repository.dart';
import '../design/icons.dart';
import '../design/widgets.dart';

/// Android: no screenshots or screen recording of [child], and a blank card in recent apps, while it is shown
/// (FLAG_SECURE, MainActivity channel `hally/secure`). For identity papers and policies in the document vault.
class SecureScreen extends StatefulWidget {
  const SecureScreen({super.key, required this.child});

  final Widget child;

  static const _channel = MethodChannel('hally/secure');
  static int _open = 0;

  static Future<void> _set(bool on) async {
    try {
      await _channel.invokeMethod<void>('set', on);
    } catch (e) {
      debugPrint('secure screen: $e');
    }
  }

  @override
  State<SecureScreen> createState() => _SecureScreenState();
}

class _SecureScreenState extends State<SecureScreen> {
  @override
  void initState() {
    super.initState();
    if (SecureScreen._open++ == 0) SecureScreen._set(true);
  }

  @override
  void dispose() {
    if (--SecureScreen._open == 0) SecureScreen._set(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Family settings only a parent may change (who may call whom, who the family looks after). A caregiver or relative
/// who opens one from a link sees why instead of switches the server would refuse.
class ParentOnly extends ConsumerWidget {
  const ParentOnly({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caregiver = ref.watch(meProvider).value?.primaryFamily?.isCaregiver ?? false;
    if (!caregiver) return child;
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      key: const Key('parentOnly'),
      appBar: AppBar(),
      body: HallyEmptyState(icon: HallyIcons.lock, title: l10n.parentOnlyTitle, body: l10n.parentOnlyBody),
    );
  }
}
