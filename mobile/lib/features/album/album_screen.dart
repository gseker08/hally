import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../family/family_repository.dart';
import 'album.dart';
import 'package:hally/core/design/icons.dart';

/// Aile albümü (`/album`): the family-chat photos, plus direct-chat photos someone added, grouped by month.
class AlbumScreen extends ConsumerStatefulWidget {
  const AlbumScreen({super.key});

  @override
  ConsumerState<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends ConsumerState<AlbumScreen> {
  AlbumFilter _filter = const AlbumAll();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final album = ref.watch(albumProvider(familyId));
    final children = watchPeople(ref, familyId);
    final locale = Localizations.localeOf(context).toLanguageTag();

    Widget chip(String key, Widget label, AlbumFilter value, bool selected, {Widget? avatar, Color? color}) => Padding(
          padding: const EdgeInsets.only(right: HallySpace.sm),
          child: ChoiceChip(
            key: Key('album.filter.$key'),
            avatar: avatar,
            showCheckmark: avatar == null,
            label: label,
            selected: selected,
            selectedColor: color,
            onSelected: (_) => setState(() => _filter = value),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.albumTitle)),
      body: album.when(
        skipLoadingOnRefresh: true,
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(albumProvider(familyId))),
        data: (all) {
          final shown = filterAlbum(all, _filter);
          final months = groupByMonth(shown);
          return RefreshIndicator(
            onRefresh: () => ref.refresh(albumProvider(familyId).future),
            child: CustomScrollView(
              key: const Key('album.list'),
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 52,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.xs, HallySpace.md, HallySpace.xs),
                      children: [
                        chip('all', Text(l10n.childFilterAll), const AlbumAll(), _filter is AlbumAll),
                        for (final c in children)
                          chip(c.id, Text(c.firstName), AlbumChild(c.id), _filter is AlbumChild && (_filter as AlbumChild).childId == c.id,
                              avatar: ChildBadge(child: c, size: 20), color: HallyColors.softOf(childColor(c.color), theme.brightness)),
                        chip('favorites', Text('⭐ ${l10n.albumFavorites}'), const AlbumFavorites(), _filter is AlbumFavorites),
                      ],
                    ),
                  ),
                ),
                if (months.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: HallyEmptyState(
                      icon: HallyIcons.images,
                      title: all.isEmpty ? l10n.albumEmpty : l10n.albumEmptyFilter,
                      body: all.isEmpty ? l10n.albumEmptyBody : l10n.albumEmptyFilterBody,
                    ),
                  ),
                for (final m in months) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, HallySpace.sm),
                    sliver: SliverToBoxAdapter(
                      child: Text.rich(TextSpan(children: [
                        TextSpan(text: toBeginningOfSentenceCase(DateFormat.yMMMM(locale).format(m.month)), style: theme.textTheme.titleMedium),
                        TextSpan(text: ' · ${l10n.albumPhotoCount(m.photos.length)}', style: theme.textTheme.bodySmall),
                      ])),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
                    sliver: SliverGrid.count(
                      crossAxisCount: 3,
                      mainAxisSpacing: 4,
                      crossAxisSpacing: 4,
                      children: [
                        for (final p in m.photos)
                          AlbumTile(
                            key: Key('album.photo.${p.id}'),
                            familyId: familyId,
                            photo: p,
                            children: children,
                            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                              fullscreenDialog: true,
                              builder: (_) => AlbumPhotoPage(familyId: familyId, photoId: p.id),
                            )),
                          ),
                      ],
                    ),
                  ),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: HallySpace.xl)),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A square thumbnail with the first tagged child's name and a star for favourites.
class AlbumTile extends ConsumerWidget {
  const AlbumTile({super.key, required this.familyId, required this.photo, required this.children, required this.onTap});

  final String familyId;
  final AlbumPhoto photo;
  final List<ChildProfile> children;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final bytes = ref.watch(albumPhotoBytesProvider((familyId, photo.id))).value;
    final tagged = [for (final c in children) if (photo.childIds.contains(c.id)) c];
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (bytes != null && bytes.isNotEmpty)
                Hero(tag: 'album.${photo.id}', child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox()))
              else
                const Center(child: Icon(HallyIcons.image)),
              if (tagged.isNotEmpty)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: _Pill(text: tagged.length == 1 ? tagged.first.firstName : '${tagged.first.firstName} +${tagged.length - 1}'),
                ),
              if (photo.favorite) const Positioned(left: 4, bottom: 4, child: _Pill(text: '⭐')),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.88), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.black87)),
      );
}

/// One photo full screen: favourite star, caption and who sent it, and İndir · Etiketle · Sohbette gör · Albümden çıkar.
class AlbumPhotoPage extends ConsumerWidget {
  const AlbumPhotoPage({super.key, required this.familyId, required this.photoId});

  final String familyId;
  final String photoId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final photo = ref.watch(albumProvider(familyId)).value?.where((p) => p.id == photoId).firstOrNull;
    if (photo == null) {
      return Scaffold(backgroundColor: Colors.black, appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white));
    }
    final bytes = ref.watch(albumPhotoBytesProvider((familyId, photoId))).value;
    final children = watchPeople(ref, familyId);
    final tagged = [for (final c in children) if (photo.childIds.contains(c.id)) c.firstName];
    final theme = Theme.of(context);

    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
      } catch (_) {
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.errorGeneric)));
      }
    }

    Future<void> update({bool? favorite, List<String>? childIds}) => run(() async {
          await ref.read(albumRepositoryProvider).update(familyId, photo.id, favorite: favorite, childIds: childIds);
          ref.invalidate(albumProvider(familyId));
        });

    final details = [
      photo.senderName ?? l10n.chatFormerMember,
      photo.fromFamilyChat ? l10n.albumFromFamilyChat : l10n.albumFromDirectChat,
      if (tagged.isNotEmpty) l10n.albumTagged(tagged.join(', ')),
    ].join(' · ');

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: Text(DateFormat.yMMMMd(locale).format(photo.takenAt.toLocal()), style: const TextStyle(fontSize: 15)),
        actions: [
          IconButton(
            key: const Key('album.favorite'),
            tooltip: l10n.albumFavorites,
            icon: Icon(photo.favorite ? HallyIcons.star : HallyIcons.star, color: photo.favorite ? HallyColors.butter : Colors.white),
            onPressed: () => update(favorite: !photo.favorite),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: bytes == null || bytes.isEmpty
                    ? const CircularProgressIndicator(color: Colors.white54)
                    : Hero(tag: 'album.${photo.id}', child: Image.memory(bytes, fit: BoxFit.contain)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.md, HallySpace.lg, HallySpace.md),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (photo.caption.isNotEmpty)
                    Text('“${photo.caption}”', style: theme.textTheme.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(details, key: const Key('album.details'), style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70)),
                ],
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, HallySpace.sm),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Action(
                          key: const Key('album.download'),
                          icon: HallyIcons.downloadSimple,
                          label: l10n.albumDownload,
                          onTap: bytes == null || bytes.isEmpty ? null : () => run(() => _share(bytes, photo)),
                        ),
                        _Action(
                          key: const Key('album.tag'),
                          icon: HallyIcons.smiley,
                          label: l10n.albumTag,
                          onTap: children.isEmpty
                              ? null
                              : () async {
                                  final ids = await _pickChildren(context, children, photo.childIds.toSet());
                                  if (ids != null) await update(childIds: ids.toList());
                                },
                        ),
                        if (photo.chatKey != null)
                          _Action(
                            key: const Key('album.chat'),
                            icon: HallyIcons.chatCircle,
                            label: l10n.albumSeeInChat,
                            onTap: () {
                              final key = photo.chatKey!;
                              final other = photo.fromFamilyChat
                                  ? null
                                  : ref.read(familyProvider(familyId)).value?.members.where((m) => m.userId == key).firstOrNull?.displayName;
                              final router = GoRouter.of(context);
                              Navigator.of(context).pop();
                              router.push('/chats/$key', extra: other);
                            },
                          ),
                        if (photo.canRemove)
                          _Action(
                            key: const Key('album.remove'),
                            icon: HallyIcons.imageBroken,
                            label: l10n.albumRemove,
                            onTap: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: Text(l10n.albumRemoveTitle),
                                  content: Text(l10n.albumRemoveBody),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.cancel)),
                                    FilledButton(
                                        key: const Key('album.remove.confirm'),
                                        onPressed: () => Navigator.of(context).pop(true),
                                        child: Text(l10n.albumRemove)),
                                  ],
                                ),
                              );
                              if (ok != true) return;
                              await run(() async {
                                await ref.read(albumRepositoryProvider).remove(familyId, photo.id);
                                if (context.mounted) Navigator.of(context).pop();
                                ref.invalidate(albumProvider(familyId));
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: HallySpace.sm),
                    Container(
                      padding: const EdgeInsets.all(HallySpace.sm),
                      decoration: BoxDecoration(
                        color: HallyColors.softOf(HallyColors.sky, theme.brightness),
                        borderRadius: BorderRadius.circular(HallyRadius.md),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('👪 '),
                          Expanded(child: Text(l10n.albumWhoSees, style: theme.textTheme.bodySmall)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Future<void> _share(Uint8List bytes, AlbumPhoto photo) {
    final ext = _extensionOf(bytes);
    return SharePlus.instance.share(ShareParams(files: [XFile.fromData(bytes, mimeType: 'image/$ext', name: 'hally-${photo.id.substring(0, 8)}.$ext')]));
  }

  static String _extensionOf(Uint8List b) {
    if (b.length > 3 && b[0] == 0x89 && b[1] == 0x50) return 'png';
    if (b.length > 11 && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50) return 'webp';
    if (b.length > 11 && b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) return 'heic';
    return 'jpeg';
  }
}

Future<Set<String>?> _pickChildren(BuildContext context, List<ChildProfile> children, Set<String> initial) {
  var selected = {...initial};
  final l10n = AppLocalizations.of(context);
  return showModalBottomSheet<Set<String>>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.albumTagTitle, style: Theme.of(context).textTheme.titleMedium),
              ChildPicker(children: children, selected: selected, onChanged: (s) => setState(() => selected = s)),
              const SizedBox(height: HallySpace.md),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('album.tag.save'),
                  onPressed: () => Navigator.of(context).pop(selected),
                  child: Text(l10n.eventSave),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Action extends StatelessWidget {
  const _Action({super.key, required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = onTap == null ? theme.disabledColor : theme.colorScheme.onSurface;
    return Expanded(child: InkWell(
      borderRadius: BorderRadius.circular(HallyRadius.md),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: HallySpace.xs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: onTap == null ? color : HallyColors.cherry),
            const SizedBox(height: 4),
            Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: color)),
          ],
        ),
      ),
    ));
  }
}
