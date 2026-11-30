import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/family_repository.dart';
import '../share/whatsapp_chat.dart';
import 'capture_memory.dart';
import 'capture_repository.dart';
import 'capture_sheet.dart';
import 'intake_screen.dart';

/// The export file waiting for the import screen (a share from WhatsApp, or a file the parent picked).
final pendingChatFileProvider = StateProvider<String?>((ref) => null);

void openChatImport(BuildContext context, WidgetRef ref, String path) {
  ref.read(pendingChatFileProvider.notifier).state = path;
  context.push('/capture/chat/import');
}

/// "WhatsApp sohbeti ekle": how to export a school group's chat, what happens to it, and a file picker.
class ChatGuideScreen extends ConsumerWidget {
  const ChatGuideScreen({super.key});

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['txt', 'zip']);
    final path = files.isEmpty ? null : files.first.path;
    if (path != null && context.mounted) openChatImport(context, ref, path);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.chatGuideTitle)),
      body: HallyPage(
        bottom: FilledButton(
          key: const Key('chatGuide.openWhatsApp'),
          onPressed: () async {
            final ok = await launchUrl(Uri.parse('whatsapp://'), mode: LaunchMode.externalApplication).catchError((_) => false);
            if (!ok && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.chatWhatsAppMissing)));
            }
          },
          child: Text(l10n.chatOpenWhatsApp),
        ),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(HallySpace.md),
              child: Column(
                children: [
                  _Step(1, Text(l10n.chatGuideStep1)),
                  _Step(
                    2,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(ios ? l10n.chatGuideStep2Ios : l10n.chatGuideStep2Android, style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(ios ? l10n.chatGuideStep2Android : l10n.chatGuideStep2Ios, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  _Step(3, Text(l10n.chatGuideStep3, style: const TextStyle(fontWeight: FontWeight.w700))),
                  _Step(4, Text(l10n.chatGuideStep4)),
                ],
              ),
            ),
          ),
          const SizedBox(height: HallySpace.md),
          HallySectionHeader(title: l10n.chatPrivacyTitle),
          const PrivacyCard(),
          const SizedBox(height: HallySpace.sm),
          Row(
            children: [
              Text(l10n.chatHaveFile, style: theme.textTheme.bodySmall),
              TextButton(key: const Key('chatGuide.pick'), onPressed: () => _pick(context, ref), child: Text(l10n.chatPickFile)),
            ],
          ),
        ],
      ),
    );
  }
}

class PrivacyCard extends StatelessWidget {
  const PrivacyCard({super.key, this.lines});

  final List<String>? lines;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final items = lines ?? [l10n.chatPrivacy1, l10n.chatPrivacy2, l10n.chatPrivacy3, l10n.chatPrivacy4];
    return Container(
      padding: const EdgeInsets.all(HallySpace.md - 2),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyColors.sage, theme.brightness),
        borderRadius: BorderRadius.circular(HallyRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_rounded, size: 16, color: HallyColors.readableOn(HallyColors.sage, theme.brightness)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(line, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.n, this.child);

  final int n;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: HallyColors.softOf(HallyColors.powder, theme.brightness),
            child: Text('$n', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: HallyColors.readableOn(HallyColors.powder, theme.brightness))),
          ),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(child: Padding(padding: const EdgeInsets.only(top: 3), child: child)),
        ],
      ),
    );
  }
}

/// Reads the export on the phone, keeps the last days, removes names and numbers, then sends only that text.
class ChatImportScreen extends ConsumerStatefulWidget {
  const ChatImportScreen({super.key});

  @override
  ConsumerState<ChatImportScreen> createState() => _ChatImportScreenState();
}

class _ChatImportScreenState extends ConsumerState<ChatImportScreen> {
  static const _ranges = [7, 14, 30];

  ChatExport? _chat;
  bool _loading = true;
  int _days = 14;
  List<String> _childIds = const [];
  bool _remember = true;
  DateTime? _after;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final path = ref.read(pendingChatFileProvider);
    ChatExport? chat;
    if (path != null) {
      try {
        final file = File(path);
        chat = WhatsAppChat.read(await file.readAsBytes(), file.uri.pathSegments.last);
      } catch (_) {}
    }
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    ChatGroupLink? link;
    if (chat?.groupName != null && familyId != null) {
      link = await ref.read(captureMemoryProvider).group(familyId, chat!.groupName!);
    }
    if (!mounted) return;
    setState(() {
      _chat = chat;
      _loading = false;
      if (link != null) {
        _childIds = link.childIds;
        _after = link.lastMessageAt;
      }
    });
  }

  ScrubbedChat _scrub(AppLocalizations l10n) => WhatsAppChat.scrub(
        _chat!.messages,
        now: DateTime.now(),
        days: _days,
        after: _after,
        personLabel: l10n.chatPerson,
        numberLabel: l10n.chatNumber,
      );

  Future<void> _submit(String familyId, List<ChildProfile> children) async {
    final l10n = AppLocalizations.of(context);
    final scrubbed = _scrub(l10n);
    if (scrubbed.messageCount == 0) return;
    final known = children.map((c) => c.id).toSet();
    final childIds = _childIds.where(known.contains).toList();
    final group = _chat!.groupName;
    if (group != null) {
      await ref.read(captureMemoryProvider).setGroup(
            familyId,
            group,
            _remember ? ChatGroupLink(childIds: childIds, lastMessageAt: scrubbed.newest) : null,
          );
    }
    ref.read(analyticsProvider).track(AnalyticsEvent.captureStarted, {'source': 'chat_export', 'messages': scrubbed.messageCount});
    if (!mounted) return;
    await runCapture(
      context,
      ref,
      () => ref.read(captureRepositoryProvider).captureBundle(familyId, text: scrubbed.text, childIds: childIds, source: 'ChatExport'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    if (_loading || familyId == null) return Scaffold(appBar: AppBar(), body: const HallyLoading());
    if (_chat == null) {
      return Scaffold(
        appBar: AppBar(),
        body: HallyEmptyState(
          icon: Icons.search_off_rounded,
          color: HallyColors.apricot,
          title: l10n.chatFileUnreadable,
          body: '',
          action: OutlinedButton(onPressed: () => context.pushReplacement('/capture/chat'), child: Text(l10n.chatGuideTitle)),
        ),
      );
    }
    final children = ref.watch(familyProvider(familyId)).valueOrNull?.children ?? const <ChildProfile>[];
    final chat = _chat!;
    final group = chat.groupName ?? l10n.chatDefaultGroup;
    final scrubbed = _scrub(l10n);
    final number = NumberFormat.decimalPattern(Localizations.localeOf(context).toLanguageTag());

    return Scaffold(
      appBar: AppBar(
        title: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: HallySpace.md),
            child: Center(child: HallyPill(label: l10n.chatBadge, color: HallyColors.mist)),
          ),
        ],
      ),
      body: HallyPage(
        bottom: FilledButton.icon(
          key: const Key('chatImport.find'),
          icon: const Icon(Icons.auto_awesome_rounded),
          onPressed: scrubbed.messageCount == 0 ? null : () => _submit(familyId, children),
          label: Text(l10n.intakeFind),
        ),
        children: [
          Row(
            children: [
              _Stat(value: number.format(chat.messages.length), label: l10n.chatStatMessages),
              const SizedBox(width: HallySpace.sm),
              _Stat(value: number.format(scrubbed.messageCount), label: l10n.chatStatRecent(_days)),
              const SizedBox(width: HallySpace.sm),
              _Stat(value: number.format(scrubbed.datedCount), label: l10n.chatStatDated),
            ],
          ),
          if (_after != null) ...[
            const SizedBox(height: HallySpace.sm),
            Text(l10n.chatOnlyNew(DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).add_Hm().format(_after!)),
                style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: HallySpace.md),
          Text(l10n.chatRange, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.sm),
          Wrap(
            spacing: HallySpace.sm,
            children: [
              for (final d in _ranges)
                ChoiceChip(
                  key: Key('chatImport.days.$d'),
                  label: Text(l10n.chatDays(d)),
                  selected: _days == d,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _days = d),
                ),
            ],
          ),
          if (children.isNotEmpty) ...[
            const SizedBox(height: HallySpace.md),
            Text(l10n.chatGroupWhose, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: HallySpace.sm),
            ChildChoice(children: children, selected: _childIds, onChanged: (ids) => setState(() => _childIds = ids)),
          ],
          if (chat.groupName != null)
            SwitchListTile(
              key: const Key('chatImport.remember'),
              contentPadding: EdgeInsets.zero,
              value: _remember,
              onChanged: (v) => setState(() => _remember = v),
              title: Text(l10n.chatRemember(group), style: theme.textTheme.bodyMedium),
            ),
          const SizedBox(height: HallySpace.sm),
          if (scrubbed.messageCount == 0)
            Text(l10n.chatNothingNew, style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.apricot))
          else
            PrivacyCard(lines: [l10n.chatScrubbed(scrubbed.numbersRemoved, scrubbed.namesRemoved, l10n.chatPerson, scrubbed.messageCount)]),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.chatThenReview, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: HallySpace.sm + 2, horizontal: 4),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(HallyRadius.md),
        ),
        child: Column(
          children: [
            Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
