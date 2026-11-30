import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import '../share/share_intake.dart';
import '../share/whatsapp_chat.dart';
import 'capture_memory.dart';
import 'capture_models.dart';
import 'capture_repository.dart';
import 'capture_sheet.dart';

/// What the intake screen reads: shared or pasted content, plus where it came from ("Share", "Clipboard").
class IntakeRequest {
  const IntakeRequest(this.items, {required this.source});

  final List<SharedItem> items;
  final String source;
}

final pendingIntakeProvider = StateProvider<IntakeRequest?>((ref) => null);

/// Opens the intake screen for [items] (a share, or text from the clipboard).
void openIntake(BuildContext context, WidgetRef ref, List<SharedItem> items, {required String source}) {
  ref.read(pendingIntakeProvider.notifier).state = IntakeRequest(items, source: source);
  context.push('/capture/intake');
}

/// "Hally'ye gelenler": everything that arrived in one share (messages, screenshots, PDFs) with a "for whom?" choice,
/// then read as one capture.
class IntakeScreen extends ConsumerStatefulWidget {
  const IntakeScreen({super.key});

  @override
  ConsumerState<IntakeScreen> createState() => _IntakeScreenState();
}

class _IntakeScreenState extends ConsumerState<IntakeScreen> {
  /// null until the remembered choice is loaded; empty = whole family.
  List<String>? _childIds;

  @override
  void initState() {
    super.initState();
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId != null) {
      ref.read(captureMemoryProvider).lastChildIds(familyId).then((ids) {
        if (mounted) setState(() => _childIds ??= ids ?? const []);
      });
    }
  }

  Future<void> _submit(String familyId, IntakeRequest request, List<ChildProfile> children) async {
    final l10n = AppLocalizations.of(context);
    final known = children.map((c) => c.id).toSet();
    final childIds = (_childIds ?? const []).where(known.contains).toList();
    final texts = <String>[];
    final files = <CaptureUpload>[];
    for (final item in request.items) {
      switch (item) {
        case SharedText(:final text):
          texts.add(text);
        case SharedImage(:final path, :final mimeType):
          final f = File(path);
          if (await f.exists()) files.add(CaptureUpload(await f.readAsBytes(), f.uri.pathSegments.last, mimeType));
        case SharedPdf(:final path):
          final f = File(path);
          if (await f.exists()) files.add(CaptureUpload(await f.readAsBytes(), f.uri.pathSegments.last, 'application/pdf'));
        case SharedChatFile():
          break; // handled by the chat import screen
      }
    }
    if (!mounted) return;
    if (texts.isEmpty && files.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.intakeFileMissing)));
      return;
    }
    await ref.read(captureMemoryProvider).setLastChildIds(familyId, childIds);
    ref.read(analyticsProvider).track(AnalyticsEvent.captureStarted, {'source': request.source.toLowerCase(), 'files': files.length});
    if (!mounted) return;
    final text = texts.join('\n\n');
    await runCapture(
      context,
      ref,
      () => ref.read(captureRepositoryProvider).captureBundle(
            familyId,
            text: text.length > 19000 ? text.substring(0, 19000) : text,
            files: files,
            childIds: childIds,
            source: request.source,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final request = ref.watch(pendingIntakeProvider);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    if (request == null || familyId == null) {
      return Scaffold(appBar: AppBar(), body: const HallyLoading());
    }
    final children = ref.watch(familyProvider(familyId)).valueOrNull?.children ?? const <ChildProfile>[];
    final parts = <Widget>[];
    for (final item in request.items) {
      switch (item) {
        case SharedText(:final text):
          for (final b in WhatsAppChat.bubbles(text)) {
            parts.add(_Bubble(sender: b.sender, time: b.time, text: b.text));
          }
        case SharedImage(:final path):
          parts.add(_FileRow(icon: Icons.image_rounded, color: HallyColors.mist, title: l10n.intakeImage, subtitle: _name(path), preview: path));
        case SharedPdf(:final path):
          parts.add(_FileRow(icon: Icons.picture_as_pdf_rounded, color: HallyColors.peach, title: _name(path), subtitle: l10n.intakePdf));
        case SharedChatFile():
          break;
      }
    }
    final selected = _childIds ?? const <String>[];
    final selectedNames = children.where((c) => selected.contains(c.id)).map((c) => c.firstName).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.intakeTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HallySpace.md),
            child: Center(child: HallyPill(label: l10n.intakeParts(parts.length), color: HallyColors.powder)),
          ),
        ],
      ),
      body: HallyPage(
        bottom: FilledButton.icon(
          key: const Key('intake.find'),
          icon: const Icon(Icons.auto_awesome_rounded),
          onPressed: () => _submit(familyId, request, children),
          label: Text(l10n.intakeFind),
        ),
        children: [
          ...parts,
          if (children.isNotEmpty) ...[
            const SizedBox(height: HallySpace.md),
            Text(l10n.intakeForWhom, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            ChildChoice(
              children: children,
              selected: selected,
              onChanged: (ids) => setState(() => _childIds = ids),
            ),
            const SizedBox(height: HallySpace.sm),
            Text(
              selectedNames.isEmpty ? l10n.intakeForFamilyHint : l10n.intakeForChildHint(selectedNames.join(', ')),
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: HallySpace.lg),
        ],
      ),
    );
  }

  static String _name(String path) => Uri.file(path).pathSegments.last;
}

/// One child or the whole family, as chips.
class ChildChoice extends StatelessWidget {
  const ChildChoice({super.key, required this.children, required this.selected, required this.onChanged});

  final List<ChildProfile> children;
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      spacing: HallySpace.sm,
      runSpacing: HallySpace.sm,
      children: [
        for (final c in children)
          ChoiceChip(
            key: Key('childChoice.${c.id}'),
            avatar: CircleAvatar(radius: 6, backgroundColor: childColor(c.color)),
            label: Text(c.firstName),
            selected: selected.length == 1 && selected.first == c.id,
            showCheckmark: false,
            onSelected: (_) => onChanged([c.id]),
          ),
        ChoiceChip(
          key: const Key('childChoice.family'),
          label: Text(l10n.intakeWholeFamily),
          selected: selected.isEmpty,
          showCheckmark: false,
          onSelected: (_) => onChanged(const []),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.sender, required this.time, required this.text});

  final String? sender;
  final String? time;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      padding: const EdgeInsets.fromLTRB(HallySpace.md - 2, HallySpace.sm, HallySpace.md - 2, HallySpace.sm),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
          bottomRight: Radius.circular(16),
          bottomLeft: Radius.circular(4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sender != null)
            Text(
              [sender, if (time != null) time].join(' · '),
              style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.onSurfaceVariant),
            ),
          Text(text, maxLines: 8, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.icon, required this.color, required this.title, required this.subtitle, this.preview});

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String? preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final file = preview == null ? null : File(preview!);
    return Container(
      margin: const EdgeInsets.only(bottom: HallySpace.sm),
      padding: const EdgeInsets.all(HallySpace.sm + 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(HallyRadius.md),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(
              dimension: 40,
              child: file != null && file.existsSync()
                  ? Image.file(file, fit: BoxFit.cover, cacheWidth: 120, errorBuilder: (_, __, ___) => _icon(theme))
                  : _icon(theme),
            ),
          ),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _icon(ThemeData theme) => ColoredBox(
        color: HallyColors.softOf(color, theme.brightness),
        child: Icon(icon, color: HallyColors.readableOn(color, theme.brightness), size: 20),
      );
}
