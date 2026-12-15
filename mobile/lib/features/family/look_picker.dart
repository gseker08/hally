import 'package:flutter/material.dart';

import '../../core/design/faces.dart';
import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';

/// What the person chose in "Profil görünümü": a look ("drawing:background"), or null to show the initial again.
class LookChoice {
  const LookChoice(this.look);

  final String? look;
}

/// "Profil görünümü": pick one of Hally's eight drawings on one of six pastel backgrounds. Returns null when closed
/// without saving. [forChild] starts on a child drawing when there is no look yet.
Future<LookChoice?> showLookPicker(BuildContext context, {required String name, String? current, bool forChild = false}) {
  return showModalBottomSheet<LookChoice>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => LookPicker(name: name, current: current, forChild: forChild),
  );
}

class LookPicker extends StatefulWidget {
  const LookPicker({super.key, required this.name, this.current, this.forChild = false});

  final String name;
  final String? current;
  final bool forChild;

  @override
  State<LookPicker> createState() => _LookPickerState();
}

class _LookPickerState extends State<LookPicker> {
  late String _drawing;
  late String _background;

  @override
  void initState() {
    super.initState();
    final parts = widget.current?.split(':');
    final valid = parts != null && parts.length == 2 && HallyLooks.drawings.contains(parts[0]) && HallyLooks.backgrounds.contains(parts[1]);
    _drawing = valid ? parts[0] : (widget.forChild ? 'girl' : 'woman');
    _background = valid ? parts[1] : 'powder';
  }

  String _backgroundName(AppLocalizations l10n, String key) => switch (key) {
        'powder' => l10n.lookBgPowder,
        'peach' => l10n.lookBgPeach,
        'butter' => l10n.lookBgButter,
        'sage' => l10n.lookBgSage,
        'mist' => l10n.lookBgMist,
        _ => l10n.lookBgLavender,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final ink = theme.colorScheme.onSurface;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.lookTitle, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
          const SizedBox(height: HallySpace.md),
          Center(
            child: HallyFaceAvatar(key: const Key('look.preview'), face: HallyLooks.of(_drawing, _background), size: 112),
          ),
          const SizedBox(height: HallySpace.xs),
          Text(widget.name, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          const SizedBox(height: HallySpace.lg),
          Text(l10n.lookDrawing, style: theme.textTheme.titleSmall),
          const SizedBox(height: HallySpace.sm),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: HallySpace.sm + 2,
            crossAxisSpacing: HallySpace.sm + 2,
            children: [
              for (final (i, d) in HallyLooks.drawings.indexed)
                Semantics(
                  button: true,
                  selected: d == _drawing,
                  label: l10n.lookDrawingLabel(i + 1),
                  child: GestureDetector(
                    key: Key('look.drawing.$d'),
                    onTap: () => setState(() => _drawing = d),
                    child: AnimatedContainer(
                      duration: HallyMotion.fast,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: d == _drawing ? ink : Colors.transparent, width: 2.5),
                      ),
                      child: ClipOval(child: CustomPaint(painter: HallyFacePainter(HallyLooks.of(d, _background)))),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: HallySpace.lg),
          Text(l10n.lookBackground, style: theme.textTheme.titleSmall),
          const SizedBox(height: HallySpace.sm),
          Wrap(
            spacing: HallySpace.sm,
            runSpacing: HallySpace.sm,
            children: [
              for (final bg in HallyLooks.backgrounds)
                Semantics(
                  button: true,
                  selected: bg == _background,
                  label: _backgroundName(l10n, bg),
                  child: GestureDetector(
                    key: Key('look.bg.$bg'),
                    onTap: () => setState(() => _background = bg),
                    child: Container(
                      width: 48,
                      height: 48,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: bg == _background ? ink : Colors.transparent, width: 2.5),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: HallyLooks.of(_drawing, bg).background,
                          border: Border.all(color: b == Brightness.dark ? HallyColors.lineDark : HallyColors.line),
                        ),
                        child: bg == _background ? Icon(HallyIcons.check, size: 18, color: HallyColors.ink) : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: HallySpace.md),
          Text(l10n.lookPhotoNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: HallySpace.lg),
          FilledButton(
            key: const Key('look.save'),
            onPressed: () => Navigator.of(context).pop(LookChoice(HallyLooks.encode(_drawing, _background))),
            child: Text(l10n.eventSave),
          ),
          if (widget.current != null)
            TextButton(
              key: const Key('look.initial'),
              onPressed: () => Navigator.of(context).pop(const LookChoice(null)),
              child: Text(l10n.lookUseInitial),
            ),
        ],
      ),
    );
  }
}
