import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/gen/app_localizations.dart';
import 'faces.dart';
import 'tokens.dart';
import 'package:hally/core/design/icons.dart';

export 'brand.dart';

/// Standard padded page body used by onboarding-style screens.
class HallyPage extends StatelessWidget {
  const HallyPage({super.key, required this.children, this.bottom});

  final List<Widget> children;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.sm, HallySpace.lg, HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ListView(children: children)),
            if (bottom != null) bottom!,
          ],
        ),
      ),
    );
  }
}

/// Rounded square with a gradient (or tinted) fill holding an icon.
class HallyIconBadge extends StatelessWidget {
  const HallyIconBadge({super.key, required this.icon, required this.color, this.gradient, this.size = 44, this.glow = false});

  final IconData icon;
  final Color color;
  final Gradient? gradient;
  final double size;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final filled = gradient != null;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: gradient,
        color: filled ? null : HallyColors.softOf(color, brightness),
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: glow ? HallyShadows.glow(color) : null,
      ),
      // Soft Living: icons on a pastel use the deep readable tone, not the raw accent.
      child: Icon(icon, color: filled ? Colors.white : HallyColors.readableOn(color, brightness), size: size * 0.5),
    );
  }
}

/// Small rounded label, e.g. "Görev", "3".
class HallyPill extends StatelessWidget {
  const HallyPill({super.key, required this.label, required this.color, this.icon, this.solid = false, this.textColor});

  final String label;
  final Color color;
  final IconData? icon;
  final bool solid;

  /// Overrides the label colour, e.g. for a white pill on a gradient.
  final Color? textColor;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final fg = textColor ?? (solid ? Colors.white : HallyColors.readableOn(color, brightness));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: solid ? color : HallyColors.softOf(color, brightness),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: 0.2),
            ),
          ),
        ],
      ),
    );
  }
}

/// Section title with an accent dot and optional count.
class HallySectionHeader extends StatelessWidget {
  const HallySectionHeader({super.key, required this.title, this.color, this.count, this.action});

  final String title;
  final Color? color;
  final int? count;

  /// A small trailing button, such as "Düzenle".
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = color ?? HallyColors.cherry;
    return Padding(
      padding: const EdgeInsets.fromLTRB(HallySpace.xs, HallySpace.lg, HallySpace.xs, HallySpace.sm + 2),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 18,
            decoration: BoxDecoration(color: HallyColors.softOf(accent, theme.brightness), borderRadius: BorderRadius.circular(3)),
          ),
          const SizedBox(width: HallySpace.sm + 2),
          Expanded(child: Text(title, style: theme.textTheme.titleLarge?.copyWith(fontSize: 19))),
          if (count != null) HallyPill(label: '$count', color: accent),
          if (action != null) action!,
        ],
      ),
    );
  }
}

/// Scales down slightly while pressed and gives a light haptic tap. Wrap any tappable card with it.
class HallyPressable extends StatefulWidget {
  const HallyPressable({super.key, required this.child, required this.onTap, this.borderRadius = HallyRadius.lg});

  final Widget child;
  final VoidCallback? onTap;
  final double borderRadius;

  @override
  State<HallyPressable> createState() => _HallyPressableState();
}

class _HallyPressableState extends State<HallyPressable> {
  bool _down = false;

  void _set(bool v) {
    if (widget.onTap != null && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _set(true),
      onTapUp: (_) => _set(false),
      onTapCancel: () => _set(false),
      onTap: widget.onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            },
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: HallyMotion.fast,
        curve: HallyMotion.curve,
        child: widget.child,
      ),
    );
  }
}

/// Fades and slides its child in once, optionally delayed by [index] for staggered lists.
class HallyEntrance extends StatelessWidget {
  const HallyEntrance({super.key, required this.child, this.index = 0});

  final Widget child;
  final int index;

  @override
  Widget build(BuildContext context) {
    final delay = math.min(index, 8) * 0.06;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 420 + (delay * 1000).round()),
      curve: Interval(delay / (0.42 + delay), 1, curve: HallyMotion.curve),
      builder: (_, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 16), child: child),
      ),
      child: child,
    );
  }
}

/// Soft blurred colour blobs used behind hero areas.
class HallyGlow extends StatelessWidget {
  const HallyGlow({super.key, required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [color.withValues(alpha: 0.55), color.withValues(alpha: 0)]),
          ),
        ),
      );
}

/// Avatar with a colour chosen from the name, so each family member keeps the same colour.
class HallyAvatar extends StatelessWidget {
  const HallyAvatar({super.key, required this.name, this.size = 44, this.ring = false, this.look});

  final String name;
  final double size;
  final bool ring;

  /// The person's "Profil görünümü" look; when null, the one the family chose for [name] (see [HallyLooks.byName]),
  /// else the initial.
  final String? look;

  static Color colorFor(String name) => HallyColors.avatars[name.runes.fold<int>(7, (a, r) => (a * 31 + r) & 0x7fffffff) % HallyColors.avatars.length];

  @override
  Widget build(BuildContext context) {
    if (look != null) return _drawn(context, look) ?? _initial(context);
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: HallyLooks.byName,
      builder: (context, looks, _) => _drawn(context, looks[name]) ?? _initial(context),
    );
  }

  Widget? _drawn(BuildContext context, String? look) {
    final face = HallyLooks.face(look);
    if (face == null) return null;
    return Semantics(
      label: name,
      image: true,
      child: HallyFaceAvatar(key: const Key('avatar.drawn'), face: face, size: size, ring: ring),
    );
  }

  Widget _initial(BuildContext context) {
    final color = colorFor(name);
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: HallyColors.softOf(color, Theme.of(context).brightness),
        border: ring ? Border.all(color: Theme.of(context).colorScheme.surface, width: 2.5) : null,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          fontFamily: HallyFonts.display,
          fontWeight: FontWeight.w700,
          color: HallyColors.readableOn(color, Theme.of(context).brightness),
          fontSize: size * 0.42,
        ),
      ),
    );
  }
}

/// Empty state that always teaches the next action.
/// The hand-drawn cherry scenes for empty screens (assets/illustrations/scene_*.webp, drawn for Hally).
enum HallyScene {
  rest,
  chat,
  basket,
  book,
  moon,
  care,
  jar,
  calendar,
  party;

  String get asset => 'assets/illustrations/scene_$name.webp';

  /// The scene that fits an empty screen's icon; null keeps the icon (errors, locks, broken links).
  static HallyScene? forIcon(IconData icon) => _byIcon[icon];

  static final _byIcon = <IconData, HallyScene>{
    HallyIcons.sun: rest,
    HallyIcons.checkCircle: rest,
    HallyIcons.bell: rest,
    HallyIcons.hand: rest,
    HallyIcons.sparkle: rest,
    HallyIcons.chartLineUp: rest,
    HallyIcons.timer: rest,
    HallyIcons.squaresFour: rest,
    HallyIcons.images: rest,
    HallyIcons.baby: rest,
    HallyIcons.magnifyingGlass: rest,
    HallyIcons.chatCircle: chat,
    HallyIcons.basket: basket,
    HallyIcons.backpack: book,
    HallyIcons.notePencil: book,
    HallyIcons.bookOpen: book,
    HallyIcons.moon: moon,
    HallyIcons.fire: moon,
    HallyIcons.heart: care,
    HallyIcons.pill: care,
    HallyIcons.heartbeat: care,
    HallyIcons.firstAidKit: care,
    HallyIcons.forkKnife: care,
    HallyIcons.star: jar,
    HallyIcons.flag: jar,
    HallyIcons.cake: calendar,
    HallyIcons.calendarCheck: calendar,
    HallyIcons.calendarDots: calendar,
    HallyIcons.confetti: party,
  };
}

class HallyEmptyState extends StatelessWidget {
  const HallyEmptyState({super.key, required this.icon, required this.title, required this.body, this.action, this.color, this.scene});

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;
  final Color? color;

  /// The drawing to show; by default the one that fits [icon] ([HallyScene.forIcon]), else the icon in circles.
  final HallyScene? scene;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = color ?? HallyColors.cherry;
    final brightness = theme.brightness;
    final drawing = scene ?? HallyScene.forIcon(icon);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(HallySpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.6, end: 1),
              duration: HallyMotion.slow,
              curve: Curves.easeOutBack,
              builder: (_, s, child) => Transform.scale(scale: s, child: child),
              child: drawing != null
                  ? ExcludeSemantics(
                      child: Image.asset(drawing.asset, key: Key('emptyState.scene.${drawing.name}'), width: 220, height: 165, fit: BoxFit.contain),
                    )
                  : SizedBox(
                      width: 132,
                      height: 132,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(decoration: BoxDecoration(shape: BoxShape.circle, color: HallyColors.softOf(accent, brightness).withValues(alpha: 0.55))),
                          Container(
                            width: 96,
                            height: 96,
                            decoration: BoxDecoration(shape: BoxShape.circle, color: HallyColors.softOf(accent, brightness)),
                          ),
                          Container(
                            width: 60,
                            height: 60,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface,
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: HallyShadows.soft(brightness),
                            ),
                            child: Icon(icon, color: HallyColors.readableOn(accent, brightness), size: 30),
                          ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: HallySpace.lg),
            Text(title, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            if (body.isNotEmpty) ...[
              const SizedBox(height: HallySpace.sm),
              Text(body, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant), textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: HallySpace.lg), action!],
          ],
        ),
      ),
    );
  }
}

class HallyErrorState extends StatelessWidget {
  const HallyErrorState({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return HallyEmptyState(
      icon: HallyIcons.cloudSlash,
      color: HallyColors.apricot,
      title: l10n.errorGeneric,
      body: '',
      action: OutlinedButton.icon(onPressed: onRetry, icon: const Icon(HallyIcons.arrowClockwise), label: Text(l10n.retry)),
    );
  }
}

class HallyLoading extends StatelessWidget {
  const HallyLoading({super.key});

  @override
  Widget build(BuildContext context) => const Center(child: CircularProgressIndicator(strokeCap: StrokeCap.round));
}

/// One card holding even [HallyModuleRow]s separated by thin lines: the "alan defteri" list for module entries.
class HallyListCard extends StatelessWidget {
  const HallyListCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final line = Theme.of(context).brightness == Brightness.dark ? HallyColors.lineDark : HallyColors.line;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: HallySpace.md + 40 + HallySpace.md, color: line),
            c,
          ],
        ],
      ),
    );
  }
}

/// A module entry: pastel icon badge, name, a short line under it, a value on the right and a caret.
/// [warn] turns the value and line warm orange (never red).
class HallyModuleRow extends StatelessWidget {
  const HallyModuleRow({super.key, required this.icon, required this.color, required this.title, this.subtitle, this.value, this.warn = false, required this.onTap});

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final String? value;
  final bool warn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final warnColor = HallyColors.accent(HallyColors.error, b);
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm + 2),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: HallyColors.softOf(color, b), borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, size: 20, color: HallyColors.readableOn(color, b)),
              ),
              const SizedBox(width: HallySpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    if (subtitle != null)
                      Text(subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: warn && value == null ? warnColor : muted, fontWeight: warn && value == null ? FontWeight.w600 : null)),
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: HallySpace.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 120),
                  child: Text(value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: warn ? warnColor : null)),
                ),
              ],
              const SizedBox(width: HallySpace.xs),
              Icon(HallyIcons.caretRight, size: 16, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two-column grid whose rows grow with their content, so tiles never overflow with large text.
class HallyTileGrid extends StatelessWidget {
  const HallyTileGrid({super.key, required this.children, this.gap = HallySpace.sm + 2});

  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (var i = 0; i < children.length; i += 2)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: children[i]),
                    SizedBox(width: gap),
                    Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox()),
                  ],
                ),
              ),
            ),
        ],
      );
}
