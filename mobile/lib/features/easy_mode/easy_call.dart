import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calls/call_controller.dart';

const _easyText = TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w800);

/// Kolay mod: "Ara" asks once, with two big buttons, whether to call with sound only or with video.
Future<void> showEasyCallChoice(BuildContext context, WidgetRef ref, {required String to, required String name}) async {
  final video = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => EasyCallChoice(name: name),
  );
  if (video == null) return;
  await ref.read(callControllerProvider.notifier).start(to, video: video);
}

class EasyCallChoice extends StatelessWidget {
  const EasyCallChoice({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    Widget big(Key key, IconData icon, String label, Color color, bool video) => SizedBox(
          height: 84,
          child: FilledButton.icon(
            key: key,
            style: FilledButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HallyRadius.lg)),
            ),
            onPressed: () => Navigator.pop(context, video),
            icon: Icon(icon, size: 34),
            label: Text(label, style: _easyText.copyWith(fontSize: 24)),
          ),
        );
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l10n.easyCallWho(name), textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 26, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.lg),
            big(const Key('easy.callVoice'), HallyIcons.phone, l10n.easyCallVoice, HallyColors.accent(HallyColors.sage, theme.brightness), false),
            const SizedBox(height: HallySpace.md),
            big(const Key('easy.callVideo'), HallyIcons.videoCamera, l10n.easyCallVideo, theme.colorScheme.primary, true),
            const SizedBox(height: HallySpace.md),
            TextButton(
              key: const Key('easy.callCancel'),
              style: TextButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.easyCallCancel, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      ),
    );
  }
}
