import 'package:file_picker/file_picker.dart';
import 'package:camera/camera.dart' show CameraException;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'vault.dart';
import '../capture/document_camera.dart';
import '../billing/paywall_screen.dart';
import 'package:hally/core/design/icons.dart';
import '../notifications/notification_routes.dart' show leaveForToday;

String _locale(BuildContext context) => Localizations.localeOf(context).toLanguageTag();

String vaultCategoryLabel(AppLocalizations l10n, VaultCategory c) => switch (c) {
      VaultCategory.identity => l10n.vaultCatIdentity,
      VaultCategory.health => l10n.vaultCatHealth,
      VaultCategory.insurance => l10n.vaultCatInsurance,
      VaultCategory.school => l10n.vaultCatSchool,
      VaultCategory.other => l10n.vaultCatOther,
    };

IconData vaultCategoryIcon(VaultCategory c) => switch (c) {
      VaultCategory.identity => HallyIcons.identificationBadge,
      VaultCategory.health => HallyIcons.syringe,
      VaultCategory.insurance => HallyIcons.shield,
      VaultCategory.school => HallyIcons.graduationCap,
      VaultCategory.other => HallyIcons.fileText,
    };

Color vaultCategoryColor(VaultCategory c) => switch (c) {
      VaultCategory.identity => HallyColors.cherry,
      VaultCategory.health => HallyColors.sage,
      VaultCategory.insurance => HallyColors.lavender,
      VaultCategory.school => HallyColors.mist,
      VaultCategory.other => HallyColors.powder,
    };

/// "Son geçerlilik: 12 Mart 2027" or "Süresi doldu" / "20 gün kaldı" when it is close.
String? vaultExpiryLabel(BuildContext context, VaultDoc d) {
  final l10n = AppLocalizations.of(context);
  if (d.expiresOn == null) return null;
  final left = d.daysLeft ?? 0;
  if (d.expiring) return left < 0 ? l10n.vaultExpired : l10n.vaultDaysLeft(left);
  return l10n.vaultExpiresOn(DateFormat.yMMMd(_locale(context)).format(d.expiresOn!));
}

/// The expiry as a pill: orange when expired or close, never red.
Widget? vaultExpiryPill(BuildContext context, VaultDoc d) {
  final label = vaultExpiryLabel(context, d);
  return label == null ? null : HallyPill(label: label, color: d.expiring ? HallyColors.apricot : HallyColors.mist);
}

Future<void> _guard(BuildContext context, Future<void> Function() fn) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await fn();
  } on CameraException {
    messenger.showSnackBar(SnackBar(content: Text(l10n.chatPhotoPickFailed)));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
  }
}

/// Shows [child] once the phone's lock was passed (for a few minutes); otherwise the locked door.
class VaultGate extends ConsumerWidget {
  const VaultGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    if (vaultUnlocked(ref.watch(vaultUnlockedAtProvider))) return child;
    Future<void> open() async {
      if (await ref.read(vaultLockProvider).unlock(l10n.vaultUnlockReason)) {
        ref.read(vaultUnlockedAtProvider.notifier).state = DateTime.now();
      }
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.lg),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.cherry, b), shape: BoxShape.circle),
            child: Icon(HallyIcons.lock, size: 42, color: HallyColors.accent(HallyColors.cherry, b)),
          ),
          const SizedBox(height: HallySpace.md),
          Text(l10n.vaultLocked, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: HallySpace.xs),
          Text(l10n.vaultLockedBody, textAlign: TextAlign.center),
          const SizedBox(height: HallySpace.lg),
          FilledButton.icon(key: const Key('vault.unlock'), onPressed: open, icon: const Icon(HallyIcons.fingerprint), label: Text(l10n.vaultUnlock)),
        ]),
      ),
    );
  }
}

/// Ailem → Belge kasası: categories, expiring documents in orange, behind the phone's lock.
class VaultScreen extends ConsumerStatefulWidget {
  const VaultScreen({super.key});

  @override
  ConsumerState<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends ConsumerState<VaultScreen> {
  VaultCategory? _category;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final caregiver = ref.watch(isCaregiverProvider);
    final unlocked = vaultUnlocked(ref.watch(vaultUnlockedAtProvider));
    final children = watchPeople(ref, familyId);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.vaultTitle),
        actions: [
          if (!caregiver && unlocked)
            Padding(
              padding: const EdgeInsets.only(right: HallySpace.sm),
              child: FilledButton.icon(
                key: const Key('vault.add'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: () => showVaultEditor(context, ref, familyId: familyId),
                icon: const Icon(HallyIcons.plus, size: 18),
                label: Text(l10n.vaultAdd),
              ),
            ),
        ],
      ),
      body: VaultGate(
        child: ref.watch(vaultProvider(familyId)).when(
              loading: () => const HallyLoading(),
              error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(vaultProvider(familyId))),
              data: (docs) {
                if (docs.isEmpty) {
                  return HallyEmptyState(icon: HallyIcons.lock, title: l10n.vaultEmpty, body: l10n.vaultEmptyBody, color: HallyColors.cherry);
                }
                final expiring = docs.where((d) => d.expiring).length;
                final shown = docs.where((d) => _category == null || d.category == _category).toList();
                return ListView(
                  padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, 80),
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(vertical: HallySpace.sm),
                      child: Row(children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(label: Text(l10n.childFilterAll), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
                        ),
                        for (final c in VaultCategory.values)
                          if (docs.any((d) => d.category == c))
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                key: Key('vault.cat.${c.wire}'),
                                label: Text(vaultCategoryLabel(l10n, c)),
                                selected: _category == c,
                                onSelected: (_) => setState(() => _category = c),
                              ),
                            ),
                      ]),
                    ),
                    if (expiring > 0)
                      Container(
                        key: const Key('vault.expiring'),
                        margin: const EdgeInsets.only(bottom: HallySpace.sm),
                        padding: const EdgeInsets.all(HallySpace.sm + 2),
                        decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.apricot, b), borderRadius: BorderRadius.circular(HallyRadius.md)),
                        child: Row(children: [
                          Icon(HallyIcons.clock, color: HallyColors.accent(HallyColors.apricot, b)),
                          const SizedBox(width: HallySpace.sm),
                          Expanded(child: Text(l10n.vaultExpiringBanner(expiring), style: const TextStyle(fontWeight: FontWeight.w700))),
                        ]),
                      ),
                    Card(
                      child: Column(children: [
                        for (final d in shown)
                          ListTile(
                            key: Key('vault.doc.${d.id}'),
                            leading: CircleAvatar(
                              backgroundColor: HallyColors.softOf(vaultCategoryColor(d.category), b),
                              child: Icon(vaultCategoryIcon(d.category), color: HallyColors.accent(vaultCategoryColor(d.category), b)),
                            ),
                            title: Text(d.title),
                            subtitle: Text([
                              if (children.where((c) => c.id == d.childId).firstOrNull case final c?) c.firstName,
                              vaultCategoryLabel(l10n, d.category),
                            ].join(' · ')),
                            trailing: vaultExpiryPill(context, d),
                            onTap: () => context.push('/vault/${d.id}'),
                          ),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(HallySpace.sm),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(HallyIcons.lock, size: 16, color: theme.colorScheme.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(child: Text(l10n.vaultEncrypted, style: theme.textTheme.bodySmall)),
                      ]),
                    ),
                  ],
                );
              },
            ),
      ),
    );
  }
}

/// One document: its pages, details, the health-card switch and who it is shared with.
class VaultDocScreen extends ConsumerWidget {
  const VaultDocScreen({super.key, required this.docId});

  final String docId;

  Future<void> _addPage(BuildContext context, WidgetRef ref, String familyId, VaultDoc doc) async {
    final l10n = AppLocalizations.of(context);
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const Key('vault.page.camera'), leading: const Icon(HallyIcons.camera), title: Text(l10n.vaultAddPhoto), onTap: () => Navigator.pop(c, 'camera')),
          ListTile(leading: const Icon(HallyIcons.images), title: Text(l10n.vaultAddGallery), onTap: () => Navigator.pop(c, 'gallery')),
          ListTile(leading: const Icon(HallyIcons.filePdf), title: Text(l10n.vaultAddPdf), onTap: () => Navigator.pop(c, 'pdf')),
        ]),
      ),
    );
    if (source == null || !context.mounted) return;
    await _guard(context, () async {
      final repo = ref.read(vaultRepositoryProvider);
      if (source == 'pdf') {
        final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
        if (files.isEmpty) return;
        await repo.addPage(familyId, doc.id, await files.first.readAsBytes(), files.first.name);
      } else {
        final image = source == 'camera'
            ? await ref.read(documentPhotoTakerProvider)(context)
            : await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 2400);
        if (image == null) return;
        await repo.addPage(familyId, doc.id, await image.readAsBytes(), image.name);
      }
      ref.invalidate(vaultProvider(familyId));
    });
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, String familyId, VaultDoc doc) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l10n.vaultDelete),
        content: Text(l10n.vaultDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l10n.cancel)),
          FilledButton(
            key: const Key('vault.deleteConfirm'),
            style: FilledButton.styleFrom(backgroundColor: HallyColors.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(c, true),
            child: Text(l10n.vaultDelete),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await _guard(context, () async {
      await ref.read(vaultRepositoryProvider).delete(familyId, doc.id);
      ref.invalidate(vaultProvider(familyId));
      if (context.mounted) context.pop();
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final caregiver = ref.watch(isCaregiverProvider);
    final unlocked = vaultUnlocked(ref.watch(vaultUnlockedAtProvider));
    final docsAsync = unlocked ? ref.watch(vaultProvider(familyId)) : null;
    final docs = docsAsync?.value;
    final doc = docs?.where((d) => d.id == docId).firstOrNull;
    // Opened from "belgen doluyor" after the document was deleted, or it is not shared with this caregiver.
    // Only judge a fresh list: right after a new document is saved the list is still reloading and holds the old
    // documents, so the new one is missing for a moment (it used to bounce to Today with "Bu kayıt artık yok").
    if (docs != null && doc == null && !docsAsync!.isLoading) leaveForToday(context);
    final children = watchPeople(ref, familyId);
    final members = ref.watch(familyProvider(familyId)).value?.members ?? const <FamilyMember>[];
    final caregivers = members.where((m) => m.isCaregiver && !m.isRelative).toList();
    final repo = ref.read(vaultRepositoryProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(doc?.title ?? l10n.vaultTitle),
        actions: [
          if (doc != null && !caregiver)
            PopupMenuButton<String>(
              key: const Key('vault.menu'),
              onSelected: (v) => v == 'edit' ? showVaultEditor(context, ref, familyId: familyId, doc: doc) : _delete(context, ref, familyId, doc),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'edit', child: Text(l10n.vaultEdit)),
                PopupMenuItem(value: 'delete', child: Text(l10n.vaultDelete)),
              ],
            ),
        ],
      ),
      body: VaultGate(
        child: doc == null
            ? const HallyLoading()
            : ListView(
                padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 80),
                children: [
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    HallyPill(label: vaultCategoryLabel(l10n, doc.category), color: vaultCategoryColor(doc.category), icon: vaultCategoryIcon(doc.category)),
                    if (children.where((c) => c.id == doc.childId).firstOrNull case final c?) HallyPill(label: c.firstName, color: childColor(c.color)),
                    if (vaultExpiryPill(context, doc) case final pill?) pill,
                  ]),
                  if (doc.note != null) Padding(padding: const EdgeInsets.only(top: HallySpace.sm), child: Text(doc.note!)),
                  HallySectionHeader(title: l10n.vaultPages),
                  SizedBox(
                    height: 170,
                    child: ListView(scrollDirection: Axis.horizontal, children: [
                      for (final p in doc.pages) _PageThumb(familyId: familyId, doc: doc, page: p, canDelete: !caregiver),
                      if (!caregiver && doc.pages.length < 4)
                        InkWell(
                          key: const Key('vault.addPage'),
                          borderRadius: BorderRadius.circular(HallyRadius.md),
                          onTap: () => _addPage(context, ref, familyId, doc),
                          child: Container(
                            width: 120,
                            decoration: BoxDecoration(
                              border: Border.all(color: theme.colorScheme.outlineVariant, width: 1.5),
                              borderRadius: BorderRadius.circular(HallyRadius.md),
                            ),
                            child: const Center(child: Icon(HallyIcons.camera, size: 32)),
                          ),
                        ),
                    ]),
                  ),
                  if (!caregiver) ...[
                    if (doc.childId != null) ...[
                      const SizedBox(height: HallySpace.md),
                      Card(
                        child: SwitchListTile(
                          key: const Key('vault.healthCard'),
                          secondary: const Icon(HallyIcons.firstAidKit),
                          title: Text(l10n.vaultOnHealthCard),
                          value: doc.onHealthCard,
                          onChanged: (on) => _guard(context, () async {
                            await repo.save(familyId, doc.id,
                                title: doc.title, category: doc.category, childId: doc.childId, note: doc.note, expiresOn: doc.expiresOn, onHealthCard: on);
                            ref.invalidate(vaultProvider(familyId));
                          }),
                        ),
                      ),
                    ],
                    HallySectionHeader(title: l10n.vaultShareTitle),
                    Card(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, 0),
                          child: Text(l10n.vaultShareBody, style: theme.textTheme.bodySmall),
                        ),
                        if (caregivers.isEmpty) Padding(padding: const EdgeInsets.all(HallySpace.md), child: Text(l10n.vaultNoCaregivers)),
                        for (final m in caregivers)
                          SwitchListTile(
                            key: Key('vault.share.${m.userId}'),
                            title: Text(m.displayName),
                            value: doc.caregiverIds.contains(m.userId),
                            onChanged: (on) => _guard(context, () async {
                              final ids = {...doc.caregiverIds};
                              on ? ids.add(m.userId) : ids.remove(m.userId);
                              await repo.setCaregivers(familyId, doc.id, ids.toList());
                              ref.invalidate(vaultProvider(familyId));
                            }),
                          ),
                      ]),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

class _PageThumb extends ConsumerWidget {
  const _PageThumb({required this.familyId, required this.doc, required this.page, required this.canDelete});

  final String familyId;
  final VaultDoc doc;
  final VaultPage page;
  final bool canDelete;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    if (page.isPdf) {
      await _guard(context, () async {
        final bytes = await ref.read(vaultPageProvider((familyId, doc.id, page.id)).future);
        await SharePlus.instance.share(ShareParams(files: [XFile.fromData(bytes, mimeType: page.contentType, name: '${doc.title}.pdf')], title: l10n.vaultOpenPdf));
      });
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(doc.title)),
        body: Consumer(
          builder: (context, ref, _) => ref.watch(vaultPageProvider((familyId, doc.id, page.id))).when(
                loading: () => const HallyLoading(),
                error: (_, __) => const SizedBox.shrink(),
                data: (bytes) => InteractiveViewer(maxScale: 5, child: Center(child: Image.memory(bytes))),
              ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.only(right: HallySpace.sm),
      child: GestureDetector(
        key: Key('vault.page.${page.id}'),
        onTap: () => _open(context, ref),
        onLongPress: !canDelete
            ? null
            : () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: Text(l10n.vaultPageDelete),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l10n.cancel)),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(l10n.vaultPageDelete)),
                    ],
                  ),
                );
                if (ok != true || !context.mounted) return;
                await _guard(context, () async {
                  await ref.read(vaultRepositoryProvider).deletePage(familyId, doc.id, page.id);
                  ref.invalidate(vaultProvider(familyId));
                });
              },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(HallyRadius.md),
          child: Container(
            width: 120,
            color: HallyColors.softOf(HallyColors.mist, b),
            child: page.isPdf
                ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(HallyIcons.filePdf, size: 40, color: HallyColors.accent(HallyColors.cherry, b)),
                    const SizedBox(height: 4),
                    Text(l10n.vaultOpenPdf, style: Theme.of(context).textTheme.labelSmall),
                  ])
                : ref.watch(vaultPageProvider((familyId, doc.id, page.id))).when(
                      loading: () => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                      error: (_, __) => const Icon(HallyIcons.imageBroken),
                      data: (bytes) => Image.memory(bytes, fit: BoxFit.cover),
                    ),
          ),
        ),
      ),
    );
  }
}

/// Adds a document, or edits [doc]: name, type, whose, expiry and a note. A new document opens right away to add pages.
Future<void> showVaultEditor(BuildContext context, WidgetRef ref, {required String familyId, VaultDoc? doc}) async {
  final saved = await showModalBottomSheet<VaultDoc>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _VaultEditor(familyId: familyId, doc: doc),
  );
  ref.invalidate(vaultProvider(familyId));
  if (saved != null && doc == null && context.mounted) await context.push('/vault/${saved.id}');
}

class _VaultEditor extends ConsumerStatefulWidget {
  const _VaultEditor({required this.familyId, this.doc});

  final String familyId;
  final VaultDoc? doc;

  @override
  ConsumerState<_VaultEditor> createState() => _VaultEditorState();
}

class _VaultEditorState extends ConsumerState<_VaultEditor> {
  late final _title = TextEditingController(text: widget.doc?.title);
  late final _note = TextEditingController(text: widget.doc?.note);
  late VaultCategory _category = widget.doc?.category ?? VaultCategory.identity;
  late String? _childId = widget.doc?.childId;
  late DateTime? _expiresOn = widget.doc?.expiresOn;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (_title.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final saved = await ref.read(vaultRepositoryProvider).save(widget.familyId, widget.doc?.id,
          title: _title.text.trim(),
          category: _category,
          childId: _childId,
          note: _note.text.trim().isEmpty ? null : _note.text.trim(),
          expiresOn: _expiresOn,
          onHealthCard: _childId != null && (widget.doc?.onHealthCard ?? _category == VaultCategory.health));
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      if (mounted && openPaywallIfLimited(context, e)) return;
      messenger.showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final children = watchPeople(ref, widget.familyId);
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, MediaQuery.viewInsetsOf(context).bottom + HallySpace.md),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const Key('vault.title'),
            controller: _title,
            autofocus: widget.doc == null,
            maxLength: 80,
            decoration: InputDecoration(labelText: l10n.vaultDocTitle),
          ),
          DropdownButtonFormField<VaultCategory>(
            key: const Key('vault.category'),
            initialValue: _category,
            decoration: InputDecoration(labelText: l10n.vaultCategory),
            items: [for (final c in VaultCategory.values) DropdownMenuItem(value: c, child: Text(vaultCategoryLabel(l10n, c)))],
            onChanged: (c) => setState(() => _category = c ?? _category),
          ),
          const SizedBox(height: HallySpace.sm),
          DropdownButtonFormField<String?>(
            key: const Key('vault.child'),
            initialValue: _childId,
            decoration: InputDecoration(labelText: l10n.vaultWhose),
            items: [
              DropdownMenuItem(value: null, child: Text(l10n.vaultWhoseFamily)),
              for (final c in children) DropdownMenuItem(value: c.id, child: Text(c.firstName)),
            ],
            onChanged: (id) => setState(() => _childId = id),
          ),
          ListTile(
            key: const Key('vault.expiry'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(HallyIcons.calendarBlank),
            title: Text(l10n.vaultExpiry),
            subtitle: Text(_expiresOn == null ? l10n.vaultNoExpiry : DateFormat.yMMMd(_locale(context)).format(_expiresOn!)),
            trailing: _expiresOn == null ? null : IconButton(icon: const Icon(HallyIcons.x), onPressed: () => setState(() => _expiresOn = null)),
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                  context: context, initialDate: _expiresOn ?? now.add(const Duration(days: 365)), firstDate: DateTime(now.year - 5), lastDate: DateTime(now.year + 30));
              if (picked != null) setState(() => _expiresOn = picked);
            },
          ),
          TextField(controller: _note, maxLength: 500, maxLines: 3, minLines: 1, decoration: InputDecoration(labelText: l10n.vaultNote)),
          const SizedBox(height: HallySpace.sm),
          FilledButton(key: const Key('vault.save'), onPressed: _busy ? null : _save, child: Text(l10n.prepSave)),
        ]),
      ),
    );
  }
}

/// On a child's health card: the vault documents marked "Sağlık kartında göster" that the viewer may open.
class HealthVaultSection extends ConsumerWidget {
  const HealthVaultSection({super.key, required this.familyId, required this.childId});

  final String familyId;
  final String childId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final member = ref.watch(meProvider).value?.primaryFamily;
    if (member?.isRelative ?? false) return const SizedBox.shrink();
    final docs = (ref.watch(vaultProvider(familyId)).value ?? const <VaultDoc>[]).where((d) => d.childId == childId && d.onHealthCard).toList();
    if (docs.isEmpty) return const SizedBox.shrink();
    final b = Theme.of(context).brightness;
    return Card(
      key: const Key('health.vault'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, 0),
          child: Row(children: [
            Icon(HallyIcons.lock, size: 18, color: HallyColors.accent(HallyColors.cherry, b)),
            const SizedBox(width: 6),
            Text(l10n.vaultHealthDocs, style: Theme.of(context).textTheme.titleMedium),
          ]),
        ),
        for (final d in docs)
          ListTile(
            key: Key('health.vault.${d.id}'),
            leading: Icon(vaultCategoryIcon(d.category)),
            title: Text(d.title),
            trailing: vaultExpiryPill(context, d) ?? const Icon(HallyIcons.caretRight),
            onTap: () => context.push('/vault/${d.id}'),
          ),
      ]),
    );
  }
}

/// A caregiver's Today: the documents a parent opened to them (they have no Ailem tab to find the vault).
class SharedVaultCard extends ConsumerWidget {
  const SharedVaultCard({super.key, required this.familyId});

  final String familyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (ref.watch(meProvider).value?.primaryFamily?.isRelative ?? true) return const SizedBox.shrink();
    final docs = ref.watch(vaultProvider(familyId)).value ?? const <VaultDoc>[];
    if (docs.isEmpty) return const SizedBox.shrink();
    return Card(
      key: const Key('today.sharedVault'),
      margin: const EdgeInsets.only(bottom: HallySpace.md),
      child: ListTile(
        leading: const Icon(HallyIcons.lock),
        title: Text(l10n.vaultTitle),
        subtitle: Text(docs.map((d) => d.title).join(', '), maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: const Icon(HallyIcons.caretRight),
        onTap: () => context.push('/vault'),
      ),
    );
  }
}
