import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/design/faces.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'child_photo.dart';
import 'look_picker.dart';
import 'family_repository.dart';
import '../../core/api/api_error_text.dart';
import 'package:hally/core/design/icons.dart';

/// Colour keys the API accepts, in the order new children get them. Red (brand) and orange (delays)
/// are left out on purpose so a child's colour never reads as an alert.
const childColorKeys = ['sky', 'mint', 'lavender', 'sun', 'teal', 'indigo'];

Color childColor(String key) => switch (key) {
      'mint' => HallyColors.childMint,
      'lavender' => HallyColors.childLavender,
      'sun' => HallyColors.childSun,
      'teal' => HallyColors.childTeal,
      'indigo' => HallyColors.childIndigo,
      _ => HallyColors.childSky,
    };

/// The child selected in the filter bar on Today, Calendar and Tasks (null = everyone). Shared so the
/// choice follows the parent from screen to screen.
final childFilterProvider = StateProvider<String?>((ref) => null);

/// Keeps only items tagged with [childId]. Untagged (whole-family) items show under "Hepsi" only: mixing them
/// into every child's list made one child look like they had everything.
List<T> filterByChild<T>(List<T> items, List<String> Function(T) childIdsOf, String? childId) =>
    childId == null ? items : items.where((i) => childIdsOf(i).contains(childId)).toList();

/// Children of the family (never a "Yakınım" profile), or an empty list while it loads.
List<ChildProfile> watchChildren(WidgetRef ref, String familyId) => ref.watch(familyProvider(familyId)).value?.children ?? const [];

/// Everyone the family looks after, children and "Yakınım" profiles: for shared features (medicines, health card,
/// tags, album, documents…).
List<ChildProfile> watchPeople(WidgetRef ref, String familyId) => ref.watch(familyProvider(familyId)).value?.people ?? const [];

/// The child opened from a timer (notification, widget, "Şu an" card, Çocuklar tab) first, the others after.
List<ChildProfile> focusFirst(List<ChildProfile> children, String? focusId) {
  if (focusId == null) return children;
  return [
    ...children.where((c) => c.id == focusId),
    ...children.where((c) => c.id != focusId),
  ];
}

/// A card's outline: the timer's own card is framed in the brand colour when a screen was opened for it.
ShapeBorder? focusCardShape(BuildContext context, bool focused) {
  if (!focused) return null;
  final theme = Theme.of(context);
  return RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(HallyRadius.lg),
    side: BorderSide(color: HallyColors.accent(HallyColors.cherry, theme.brightness), width: 2),
  );
}

/// Round badge for a child: their photo in a ring of their colour, or their initial on their colour.
class ChildBadge extends StatelessWidget {
  const ChildBadge({super.key, required this.child, this.size = 22});

  final ChildProfile child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = child.photoUrl;
    return Tooltip(
      message: child.firstName,
      child: url == null
          ? ChildInitial(child: child, size: size)
          : Consumer(builder: (context, ref, _) {
              final photo = ref.watch(childPhotoProvider(url)).value;
              if (photo == null) return ChildInitial(child: child, size: size);
              return ChildPhotoCircle(bytes: photo, color: childColor(child.color), size: size);
            }),
    );
  }
}

/// The child's drawn look, or their initial on their colour.
class ChildInitial extends StatelessWidget {
  const ChildInitial({super.key, required this.child, required this.size});

  final ChildProfile child;
  final double size;

  @override
  Widget build(BuildContext context) {
    // A drawn look ("Profil görünümü") keeps the child's colour as its ring, like a photo.
    if (HallyLooks.face(child.look) case final face?) {
      return Container(
        key: const Key('child.drawn'),
        width: size,
        height: size,
        padding: EdgeInsets.all(size < 30 ? 1.5 : 2.5),
        decoration: BoxDecoration(shape: BoxShape.circle, color: childColor(child.color)),
        child: ClipOval(child: CustomPaint(painter: HallyFacePainter(face))),
      );
    }
    final initial = child.firstName.trim().isEmpty ? '?' : child.firstName.trim().characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: childColor(child.color)),
      child: Text(initial, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.5, height: 1)),
    );
  }
}

/// A photo in a circle with a ring of [color].
class ChildPhotoCircle extends StatelessWidget {
  const ChildPhotoCircle({super.key, required this.bytes, required this.color, required this.size});

  final Uint8List bytes;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ring = size < 30 ? 1.5 : size * 0.06;
    final decode = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(ring),
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: ClipOval(
        child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: decode, width: size, height: size),
      ),
    );
  }
}

/// Small overlapping badges for the children an item is tagged with. Renders nothing for whole-family items.
class ChildBadges extends ConsumerWidget {
  const ChildBadges({super.key, required this.familyId, required this.childIds, this.size = 22});

  final String familyId;
  final List<String> childIds;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (childIds.isEmpty) return const SizedBox.shrink();
    final byId = {for (final c in watchPeople(ref, familyId)) c.id: c};
    final tagged = [for (final id in childIds) if (byId[id] != null) byId[id]!];
    if (tagged.isEmpty) return const SizedBox.shrink();
    final shown = tagged.take(3).toList();
    return SizedBox(
      width: size + (shown.length - 1) * size * 0.6,
      height: size,
      child: Stack(
        children: [
          for (final (i, c) in shown.indexed)
            Positioned(
              left: i * size * 0.6,
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.surface, width: 1.5)),
                child: ChildBadge(child: c, size: size),
              ),
            ),
        ],
      ),
    );
  }
}

/// Avatar filter (v4): "Hepsi", one 32px avatar per child and, for parents, a dashed "add child" circle. The
/// active item gets a 2px ink ring and its name underneath; the rest a 1px line ring, so nothing changes size.
/// One shared selection ([childFilterProvider]) filters Today, Tasks, Calendar, Exams and Medicines together.
/// Hidden until the family has at least two children: with one child there is nothing to tell apart.
class ChildFilterBar extends ConsumerWidget {
  const ChildFilterBar(
      {super.key, required this.familyId, this.padding = const EdgeInsets.symmetric(horizontal: HallySpace.md), this.includeElders = false, this.nameOf});

  final String familyId;
  final EdgeInsets padding;

  /// Shared screens (medicines) also list "Yakınım" profiles.
  final bool includeElders;

  /// How a person is named under the avatar (a relative's relation); defaults to the first name.
  final String Function(ChildProfile)? nameOf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final children = includeElders ? watchPeople(ref, familyId) : watchChildren(ref, familyId);
    if (children.length < 2) return const SizedBox.shrink();
    var selected = ref.watch(childFilterProvider);
    if (selected != null && !children.any((c) => c.id == selected)) selected = null;
    void select(String? id) => ref.read(childFilterProvider.notifier).state = id;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? HallyColors.inkDark : HallyColors.ink;
    final canAdd = !includeElders && !ref.watch(isCaregiverProvider);

    return SizedBox(
      height: 60 + textGrowth(context, 16),
      child: ListView(
        key: const Key('childFilter'),
        scrollDirection: Axis.horizontal,
        padding: padding,
        children: [
          _FilterAvatar(
            key: const Key('childFilter.all'),
            semantics: l10n.childFilterShowAll,
            label: l10n.childFilterAll,
            selected: selected == null,
            onTap: () => select(null),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(shape: BoxShape.circle, color: selected == null ? ink : (dark ? HallyColors.surfaceAltDark : HallyColors.selected)),
              child: Icon(HallyIcons.usersThree, size: 18, color: selected == null ? (dark ? HallyColors.canvasDark : HallyColors.canvas) : ink),
            ),
          ),
          for (final c in children) ...[
            const SizedBox(width: HallySpace.xs),
            _FilterAvatar(
              key: Key('childFilter.${c.id}'),
              semantics: l10n.childFilterFor(nameOf?.call(c) ?? c.firstName),
              label: nameOf?.call(c) ?? c.firstName,
              selected: selected == c.id,
              // Tapping the active child again goes back to everyone.
              onTap: () => select(selected == c.id ? null : c.id),
              child: ChildBadge(child: c, size: 32),
            ),
          ],
          if (canAdd) ...[
            const SizedBox(width: HallySpace.xs),
            _FilterAvatar(
              key: const Key('childFilter.add'),
              semantics: l10n.childAdd,
              label: '',
              selected: false,
              ring: false,
              onTap: () => showChildSheet(context, ref, familyId: familyId, siblings: children),
              child: CustomPaint(
                painter: _DashedCircle(color: dark ? HallyColors.lineDark : HallyColors.line),
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Icon(HallyIcons.plus, size: 16, color: dark ? HallyColors.inkMutedDark : HallyColors.inkMuted),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FilterAvatar extends StatelessWidget {
  const _FilterAvatar(
      {super.key, required this.semantics, required this.label, required this.selected, required this.onTap, required this.child, this.ring = true});

  final String semantics;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? HallyColors.inkDark : HallyColors.ink;
    final line = dark ? HallyColors.lineDark : HallyColors.line;
    return Semantics(
      button: true,
      selected: selected,
      label: semantics,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 48,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: ring
                        ? BoxDecoration(shape: BoxShape.circle, border: Border.all(color: selected ? ink : line, width: selected ? 2 : 1))
                        : null,
                    child: child,
                  ),
                ),
              ),
              SizedBox(
                height: 14 + textGrowth(context, 14),
                child: selected
                    ? Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: ink, height: 1.2))
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DashedCircle extends CustomPainter {
  const _DashedCircle({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final rect = Offset.zero & size;
    const dashes = 14;
    const sweep = 2 * 3.141592653589793 / dashes;
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect.deflate(0.75), i * sweep, sweep * 0.55, false, paint);
    }
  }

  @override
  bool shouldRepaint(_DashedCircle old) => old.color != color;
}

/// Multi-select chips for tagging a task or event with children. Nothing selected means the whole family.
class ChildPicker extends StatelessWidget {
  const ChildPicker({super.key, required this.children, required this.selected, required this.onChanged});

  final List<ChildProfile> children;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: HallySpace.sm),
        Text(l10n.childPickerLabel, style: theme.textTheme.labelLarge),
        const SizedBox(height: HallySpace.xs),
        Wrap(
          spacing: HallySpace.sm,
          runSpacing: HallySpace.xs,
          children: [
            for (final c in children)
              FilterChip(
                key: Key('childPicker.${c.id}'),
                avatar: ChildBadge(child: c, size: 20),
                label: Text(c.firstName),
                selected: selected.contains(c.id),
                showCheckmark: false,
                selectedColor: HallyColors.softOf(childColor(c.color), theme.brightness),
                onSelected: (on) => onChanged(on ? {...selected, c.id} : ({...selected}..remove(c.id))),
              ),
          ],
        ),
        Text(selected.isEmpty ? l10n.childPickerWholeFamily : '', style: theme.textTheme.bodySmall),
      ],
    );
  }
}

/// Add or edit a child: first name, optional birth year and colour. Returns true when something changed.
Future<bool> showChildSheet(BuildContext context, WidgetRef ref, {required String familyId, ChildProfile? child, required List<ChildProfile> siblings}) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _ChildSheet(familyId: familyId, child: child, siblings: siblings),
  );
  if (changed == true) ref.invalidate(familyProvider(familyId));
  return changed == true;
}

class _ChildSheet extends ConsumerStatefulWidget {
  const _ChildSheet({required this.familyId, required this.child, required this.siblings});

  final String familyId;
  final ChildProfile? child;
  final List<ChildProfile> siblings;

  @override
  ConsumerState<_ChildSheet> createState() => _ChildSheetState();
}

class _ChildSheetState extends ConsumerState<_ChildSheet> {
  late final _name = TextEditingController(text: widget.child?.firstName ?? '');
  late final _year = TextEditingController(text: widget.child?.birthYear?.toString() ?? '');
  late String _color = widget.child?.color ??
      childColorKeys.firstWhere((k) => !widget.siblings.any((s) => s.color == k), orElse: () => childColorKeys.first);
  bool _busy = false;
  String? _error;

  /// A new photo picked in this sheet (PNG), not uploaded yet.
  Uint8List? _newPhoto;

  /// The parent chose to remove the current photo.
  bool _removePhoto = false;

  /// "Profil görünümü": the drawn look chosen in this sheet, saved with the child.
  late String? _look = widget.child?.look;
  bool _lookChanged = false;

  bool get _hasPhoto => _newPhoto != null || (widget.child?.photoUrl != null && !_removePhoto);

  Future<void> _pickPhoto() async {
    final action = await askChildPhotoAction(context, hasPhoto: _hasPhoto, drawing: true);
    if (action == null || !mounted) return;
    if (action == ChildPhotoAction.drawing) {
      final name = _name.text.trim();
      final choice = await showLookPicker(context, name: name, current: _look, forChild: widget.child?.isElder != true);
      if (choice == null || !mounted) return;
      setState(() {
        _look = choice.look;
        _lookChanged = true;
        // A drawing replaces the photo (the photo would hide it).
        if (choice.look != null) {
          _newPhoto = null;
          _removePhoto = true;
        }
      });
      return;
    }
    if (action == ChildPhotoAction.remove) {
      setState(() {
        _newPhoto = null;
        _removePhoto = true;
      });
      return;
    }
    final source = action == ChildPhotoAction.camera ? ImageSource.camera : ImageSource.gallery;
    final Uint8List? bytes;
    try {
      bytes = await ref.read(childPhotoPickerProvider)(context, source);
    } catch (e) {
      // No camera permission or the picker failed: say so, keep the sheet.
      if (mounted) setState(() => _error = apiErrorText(AppLocalizations.of(context), e));
      return;
    }
    if (bytes == null || !mounted) return;
    setState(() {
      _newPhoto = bytes;
      _removePhoto = false;
      _error = null;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _year.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) Navigator.pop(context, true);
    } on _PhotoUploadFailed {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = AppLocalizations.of(context).childPhotoFailed;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = apiErrorText(AppLocalizations.of(context), e);
        });
      }
    }
  }

  void _save() {
    final l10n = AppLocalizations.of(context);
    final name = _name.text.trim();
    final yearText = _year.text.trim();
    final year = yearText.isEmpty ? null : int.tryParse(yearText);
    final now = DateTime.now().year;
    if (name.isEmpty) {
      setState(() => _error = l10n.childNameRequired);
      return;
    }
    if (yearText.isNotEmpty && (year == null || year < now - 25 || year > now)) {
      setState(() => _error = l10n.childBirthYearInvalid);
      return;
    }
    final repo = ref.read(familyRepositoryProvider);
    final child = widget.child;
    final photo = _newPhoto;
    final remove = _removePhoto && child?.photoUrl != null;
    final look = _lookChanged ? (_look,) : null;
    _run(() async {
      final saved = child == null
          ? await repo.addChild(widget.familyId, firstName: name, birthYear: year, color: _color)
          : await repo.updateChild(widget.familyId, child.id, firstName: name, birthYear: year, color: _color);
      try {
        if (photo != null) {
          await repo.setChildPhoto(widget.familyId, saved.id, photo);
        } else if (remove) {
          await repo.deleteChildPhoto(widget.familyId, saved.id);
        }
        if (look != null) await repo.setChildLook(widget.familyId, saved.id, look.$1);
      } catch (_) {
        // The child itself is saved; refresh the list so the parent sees it, and say the photo did not make it.
        ref.invalidate(familyProvider(widget.familyId));
        throw _PhotoUploadFailed();
      }
    });
  }

  Future<void> _delete(ChildProfile child) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.childDeleteTitle(child.firstName)),
        content: Text(l10n.childDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(MaterialLocalizations.of(context).cancelButtonLabel)),
          FilledButton(key: const Key('child.deleteConfirm'), onPressed: () => Navigator.pop(context, true), child: Text(l10n.childDelete)),
        ],
      ),
    );
    if (ok == true) await _run(() => ref.read(familyRepositoryProvider).deleteChild(widget.familyId, child.id));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final child = widget.child;
    // The form scrolls; the close button on top and Save below stay on screen above the keyboard.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.sm, 0),
            child: Row(
              children: [
                Expanded(child: Text(child == null ? l10n.childAdd : l10n.childEdit, style: theme.textTheme.titleLarge)),
                IconButton(
                  key: const Key('child.close'),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: _busy ? null : () => Navigator.pop(context, false),
                  icon: const Icon(HallyIcons.x),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.sm, HallySpace.lg, HallySpace.md),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
          _PhotoField(
            child: child,
            name: _name,
            color: childColor(_color),
            newPhoto: _newPhoto,
            removed: _removePhoto,
            look: _look,
            onTap: _busy ? null : _pickPhoto,
          ),
          const SizedBox(height: HallySpace.md),
          TextField(
            key: const Key('child.name'),
            controller: _name,
            autofocus: child == null,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: l10n.childName),
          ),
          TextField(
            key: const Key('child.birthYear'),
            controller: _year,
            keyboardType: TextInputType.number,
            maxLength: 4,
            decoration: InputDecoration(labelText: l10n.childBirthYear),
          ),
          Text(l10n.childColor, style: theme.textTheme.labelLarge),
          const SizedBox(height: HallySpace.sm),
          Wrap(
            spacing: HallySpace.sm,
            children: [
              for (final key in childColorKeys)
                Semantics(
                  selected: key == _color,
                  button: true,
                  child: InkResponse(
                    key: Key('child.color.$key'),
                    onTap: () => setState(() => _color = key),
                    child: AnimatedContainer(
                      duration: HallyMotion.fast,
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: childColor(key),
                        border: Border.all(color: key == _color ? theme.colorScheme.onSurface : Colors.transparent, width: 3),
                      ),
                      child: key == _color ? const Icon(HallyIcons.check, color: Colors.white, size: 20) : null,
                    ),
                  ),
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: HallySpace.sm),
            Row(
              children: [
                Icon(HallyIcons.info, size: 18, color: HallyColors.accent(HallyColors.error, Theme.of(context).brightness)),
                const SizedBox(width: HallySpace.xs),
                Expanded(child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: HallyColors.accent(HallyColors.error, theme.brightness)))),
              ],
            ),
          ],
          if (child != null)
            TextButton.icon(
              key: const Key('child.delete'),
              onPressed: _busy ? null : () => _delete(child),
              icon: const Icon(HallyIcons.trash),
              label: Text(l10n.childDelete),
            ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
                HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom > 0 ? HallySpace.sm : MediaQuery.paddingOf(context).bottom + HallySpace.md),
            child: FilledButton(key: const Key('child.save'), onPressed: _busy ? null : _save, child: Text(l10n.eventSave)),
          ),
        ],
      ),
    );
  }
}

class _PhotoUploadFailed implements Exception {}

/// Round photo area at the top of the child sheet: the photo (new, current or none) in a ring of the chosen colour,
/// with a camera badge. Tapping it offers camera, gallery and remove.
class _PhotoField extends ConsumerWidget {
  const _PhotoField(
      {required this.child, required this.name, required this.color, required this.newPhoto, required this.removed, required this.onTap, this.look});

  /// The drawn look, shown when there is no photo.
  final String? look;

  final ChildProfile? child;
  final TextEditingController name;
  final Color color;
  final Uint8List? newPhoto;
  final bool removed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    const size = 88.0;
    final url = removed ? null : child?.photoUrl;
    final current = url == null ? null : ref.watch(childPhotoProvider(url)).value;
    final bytes = newPhoto ?? current;
    final hasPhoto = newPhoto != null || url != null;

    Widget avatar;
    if (bytes != null) {
      avatar = ChildPhotoCircle(bytes: bytes, color: color, size: size);
    } else if (HallyLooks.face(look) case final face?) {
      avatar = Container(
        key: const Key('child.photo.drawn'),
        width: size,
        height: size,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        child: ClipOval(child: CustomPaint(painter: HallyFacePainter(face))),
      );
    } else {
      avatar = ValueListenableBuilder<TextEditingValue>(
        valueListenable: name,
        builder: (context, value, _) {
          final text = value.text.trim();
          return Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: HallyColors.softOf(color, theme.brightness), border: Border.all(color: color, width: 3)),
            child: text.isEmpty
                ? Icon(HallyIcons.camera, color: color, size: 32)
                : Text(text.characters.first.toUpperCase(), style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 36, height: 1)),
          );
        },
      );
    }

    return Column(
      children: [
        Semantics(
          button: true,
          label: hasPhoto ? l10n.childPhotoChange : l10n.childPhotoAdd,
          child: InkResponse(
            key: const Key('child.photo'),
            onTap: onTap,
            radius: size / 2 + 8,
            child: SizedBox.square(
              dimension: size + 4,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  avatar,
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: theme.colorScheme.surface, border: Border.all(color: theme.colorScheme.outlineVariant)),
                      child: Icon(HallyIcons.camera, size: 16, color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        TextButton(
          key: const Key('child.photo.button'),
          onPressed: onTap,
          child: Text(hasPhoto ? l10n.childPhotoChange : l10n.childPhotoAdd),
        ),
        Text(l10n.childPhotoPrivacy, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
      ],
    );
  }
}
