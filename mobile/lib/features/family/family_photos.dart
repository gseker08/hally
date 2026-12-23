import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/auth/auth_repository.dart';
import '../../core/design/brand.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'child_photo.dart';
import 'look_picker.dart';
import 'family_repository.dart';
import 'package:hally/core/design/icons.dart';

/// The signed-in person's own photo URL in their family, or null.
final myPhotoUrlProvider = Provider<String?>((ref) {
  final me = ref.watch(meProvider).value;
  final familyId = me?.primaryFamily?.id;
  if (familyId == null) return null;
  return ref.watch(familyProvider(familyId)).value?.photoOf(me!.id);
});

/// A family member's photo URL by user id (in the signed-in person's family), or null.
final memberPhotoUrlProvider = Provider.family<String?, String?>((ref, userId) {
  final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
  if (familyId == null || userId == null) return null;
  return ref.watch(familyProvider(familyId)).value?.photoOf(userId);
});

/// A photo in a circle, loaded by URL; [fallback] shows while it loads or when there is none.
class PhotoCircle extends ConsumerWidget {
  const PhotoCircle({super.key, required this.url, required this.size, required this.fallback, this.ring = false});

  final String? url;
  final double size;
  final Widget fallback;

  /// A surface-coloured ring, for avatars that overlap.
  final bool ring;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = this.url;
    final Uint8List? bytes = url == null ? null : ref.watch(childPhotoProvider(url)).value;
    if (bytes == null) return fallback;
    final decode = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: ring ? Border.all(color: Theme.of(context).colorScheme.surface, width: 2.5) : null,
      ),
      child: ClipOval(
        child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: decode, width: size, height: size),
      ),
    );
  }
}

/// An adult member: their photo, or their initial on a soft colour.
class MemberAvatar extends StatelessWidget {
  const MemberAvatar({super.key, required this.name, required this.photoUrl, this.size = 44, this.ring = false});

  final String name;
  final String? photoUrl;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) =>
      PhotoCircle(url: photoUrl, size: size, ring: ring, fallback: HallyAvatar(name: name, size: size, ring: ring));
}

/// The family's photo, or the Hally mark on soft powder.
class FamilyPhoto extends StatelessWidget {
  const FamilyPhoto({super.key, required this.photoUrl, this.size = 44, this.ring = false});

  final String? photoUrl;
  final double size;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return PhotoCircle(
      url: photoUrl,
      size: size,
      ring: ring,
      fallback: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: HallyColors.softOf(HallyColors.cherry, b),
          border: ring ? Border.all(color: Theme.of(context).colorScheme.surface, width: 2.5) : null,
        ),
        child: HallyMark(size: size * 0.58, colors: b == Brightness.dark ? HallyMarkColors.onDark : HallyMarkColors.onLight),
      ),
    );
  }
}

/// A photo with a small camera badge; tapping it changes the photo.
class EditablePhoto extends StatelessWidget {
  const EditablePhoto({super.key, required this.child, required this.size, required this.label, required this.onTap});

  final Widget child;
  final double size;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final badge = (size * 0.36).clamp(22.0, 30.0);
    return Semantics(
      button: true,
      label: label,
      child: HallyPressable(
        onTap: onTap,
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              child,
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  width: badge,
                  height: badge,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: HallyColors.cherryStrong,
                    border: Border.all(color: theme.colorScheme.surface, width: 2.5),
                  ),
                  child: Icon(HallyIcons.camera, size: badge * 0.5, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lets a parent take, pick or remove the family photo.
Future<void> changeFamilyPhoto(BuildContext context, WidgetRef ref, FamilyDetails family) async {
  final l10n = AppLocalizations.of(context);
  final theme = Theme.of(context);
  final action = await askChildPhotoAction(
    context,
    hasPhoto: family.photoUrl != null,
    header: Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.md, 0, HallySpace.md, HallySpace.sm),
      child: Row(
        children: [
          FamilyPhoto(photoUrl: family.photoUrl, size: 52),
          const SizedBox(width: HallySpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.familyPhotoTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                Text(l10n.familyPhotoNote, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  final repo = ref.read(familyRepositoryProvider);
  await _apply(context, ref, family.id, action,
      upload: (bytes) => repo.setFamilyPhoto(family.id, bytes), remove: () => repo.deleteFamilyPhoto(family.id));
}

/// Lets any adult take, pick or remove their own photo in the family.
Future<void> changeMyPhoto(BuildContext context, WidgetRef ref, String familyId,
    {required bool hasPhoto, required String name, String? look}) async {
  final action = await askChildPhotoAction(context, hasPhoto: hasPhoto, drawing: true);
  if (action == null || !context.mounted) return;
  final repo = ref.read(familyRepositoryProvider);
  if (action == ChildPhotoAction.drawing) {
    final choice = await showLookPicker(context, name: name, current: look);
    if (choice == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final failed = AppLocalizations.of(context).photoUploadFailed;
    try {
      await repo.setMyLook(familyId, choice.look);
      // A drawing replaces the photo (the photo would hide it).
      if (choice.look != null && hasPhoto) await repo.deleteMyPhoto(familyId);
      ref.invalidate(familyProvider(familyId));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
    return;
  }
  await _apply(context, ref, familyId, action, upload: (bytes) => repo.setMyPhoto(familyId, bytes), remove: () => repo.deleteMyPhoto(familyId));
}

/// Lets a parent take, pick or remove the photo of a caregiver or family member, from that person's page.
Future<void> changeMemberPhoto(BuildContext context, WidgetRef ref, String familyId, FamilyMember member) async {
  final action = await askChildPhotoAction(context, hasPhoto: member.photoUrl != null);
  if (action == null || !context.mounted) return;
  final repo = ref.read(familyRepositoryProvider);
  await _apply(context, ref, familyId, action,
      upload: (bytes) => repo.setMemberPhoto(familyId, member.userId, bytes), remove: () => repo.deleteMemberPhoto(familyId, member.userId));
}

Future<void> _apply(BuildContext context, WidgetRef ref, String familyId, ChildPhotoAction action,
    {required Future<Object?> Function(Uint8List bytes) upload, required Future<void> Function() remove}) async {
  final messenger = ScaffoldMessenger.of(context);
  final failed = AppLocalizations.of(context).photoUploadFailed;
  try {
    if (action == ChildPhotoAction.remove) {
      await remove();
    } else {
      final source = action == ChildPhotoAction.camera ? ImageSource.camera : ImageSource.gallery;
      final bytes = await ref.read(childPhotoPickerProvider)(context, source);
      if (bytes == null) return;
      await upload(bytes);
    }
    ref.invalidate(familyProvider(familyId));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(failed)));
  }
}
