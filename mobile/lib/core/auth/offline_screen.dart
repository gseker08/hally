import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/gen/app_localizations.dart';
import '../design/icons.dart';
import '../design/tokens.dart';
import '../design/widgets.dart';
import 'auth_repository.dart';

/// Signed in, but the profile could not load (no internet or the server is down). Tries again on its own every few
/// seconds and with the button; the router moves on as soon as the profile loads.
class OfflineScreen extends ConsumerStatefulWidget {
  const OfflineScreen({super.key});

  @override
  ConsumerState<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends ConsumerState<OfflineScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => ref.invalidate(meProvider));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: SafeArea(
        child: HallyEmptyState(
          key: const Key('offline'),
          icon: HallyIcons.cloudSlash,
          color: HallyColors.apricot,
          title: l10n.offlineTitle,
          body: l10n.offlineBody,
          action: OutlinedButton.icon(
            key: const Key('offline.retry'),
            onPressed: () => ref.invalidate(meProvider),
            icon: const Icon(HallyIcons.arrowClockwise),
            label: Text(l10n.retry),
          ),
        ),
      ),
    );
  }
}
