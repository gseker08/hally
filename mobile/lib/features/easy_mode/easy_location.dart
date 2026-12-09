import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../location/location.dart';
import '../location/location_screens.dart' show kidLocationReporterProvider;

const _easyText = TextStyle(fontFamily: HallyFonts.display, fontWeight: FontWeight.w800);

/// Kolay mod and the family map. The family can only ask; the relative decides here, on their own phone:
/// [ask] shows "Ailen seni haritada görmek istiyor" with "Evet, paylaş" / "Hayır" until answered, the other one shows
/// "Konumun ailenle paylaşılıyor" with "Durdur" while they share.
class EasyLocationCard extends ConsumerStatefulWidget {
  const EasyLocationCard({super.key, required this.ask});

  final bool ask;

  @override
  ConsumerState<EasyLocationCard> createState() => _EasyLocationCardState();
}

class _EasyLocationCardState extends ConsumerState<EasyLocationCard> {
  bool _busy = false;

  Future<void> _answer(bool share) async {
    setState(() => _busy = true);
    try {
      await ref.read(childLocationApiProvider).answer(share: share);
      ref.invalidate(childLocationProvider);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).errorGeneric, style: const TextStyle(fontSize: 18))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmStart() async {
    final l10n = AppLocalizations.of(context);
    final start = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(l10n.easyLocStartAsk, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 24, color: Theme.of(context).colorScheme.onSurface)),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.easyLocAskBody, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: HallySpace.lg),
              SizedBox(
                height: 72,
                child: FilledButton(
                  key: const Key('easy.location.startYes'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.easyLocYes, style: _easyText.copyWith(fontSize: 22)),
                ),
              ),
              const SizedBox(height: HallySpace.sm),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.easyLocCancel, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      ),
    );
    if (start == true) await _answer(true);
  }

  Future<void> _confirmStop() async {
    final l10n = AppLocalizations.of(context);
    final stop = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, HallySpace.lg),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(l10n.easyLocStopAsk, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 24, color: Theme.of(context).colorScheme.onSurface)),
              const SizedBox(height: HallySpace.lg),
              SizedBox(
                height: 72,
                child: FilledButton(
                  key: const Key('easy.location.stopYes'),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.easyLocStopYes, style: _easyText.copyWith(fontSize: 22)),
                ),
              ),
              const SizedBox(height: HallySpace.sm),
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(0, 56)),
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.easyLocKeep, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      ),
    );
    if (stop == true) await _answer(false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    // The phone sends its position only while the relative said yes; a no (or the family turning it off) stops it.
    ref.listen(childLocationProvider, (_, next) {
      final view = next.valueOrNull;
      if (view == null) return;
      final reporter = ref.read(kidLocationReporterProvider);
      view.sharing ? reporter?.start() : reporter?.stop();
    });
    final view = ref.watch(childLocationProvider).valueOrNull;
    if (view == null) return const SizedBox.shrink();

    if (widget.ask) {
      if (!view.ask) return const SizedBox.shrink();
      return Container(
        key: const Key('easy.location.ask'),
        margin: const EdgeInsets.only(bottom: HallySpace.md),
        padding: const EdgeInsets.all(HallySpace.md + 4),
        decoration: BoxDecoration(
          color: HallyColors.softOf(HallyColors.powder, b),
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          border: Border.all(color: HallyColors.accent(HallyColors.powder, b), width: 2),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(HallyIcons.mapPin, size: 36, color: HallyColors.readableOn(HallyColors.powder, b)),
            const SizedBox(width: HallySpace.sm + 4),
            Expanded(child: Text(l10n.easyLocAskTitle, style: _easyText.copyWith(fontSize: 22, color: theme.colorScheme.onSurface))),
          ]),
          const SizedBox(height: HallySpace.sm),
          Text(l10n.easyLocAskBody, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurface)),
          const SizedBox(height: HallySpace.md),
          Row(children: [
            Expanded(
              flex: 3,
              child: SizedBox(
                height: 64,
                child: FilledButton(
                  key: const Key('easy.location.yes'),
                  onPressed: _busy ? null : () => _answer(true),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(l10n.easyLocYes, style: _easyText.copyWith(fontSize: 21))),
                ),
              ),
            ),
            const SizedBox(width: HallySpace.sm),
            Expanded(
              flex: 2,
              child: SizedBox(
                height: 64,
                child: OutlinedButton(
                  key: const Key('easy.location.no'),
                  onPressed: _busy ? null : () => _answer(false),
                  child: Text(l10n.easyLocNo, style: _easyText.copyWith(fontSize: 21)),
                ),
              ),
            ),
          ]),
        ]),
      );
    }

    if (view.canStart) {
      // Never asked, or said no before: they can still start it themselves, quietly at the bottom.
      return Material(
        key: const Key('easy.location.start'),
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(HallyRadius.lg),
          onTap: _busy ? null : _confirmStart,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm + 2, HallySpace.sm, HallySpace.sm + 2),
            child: Row(children: [
              Icon(HallyIcons.mapPin, size: 28, color: HallyColors.accent(HallyColors.powder, b)),
              const SizedBox(width: HallySpace.sm),
              Expanded(child: Text(l10n.easyLocStart, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              Text(l10n.easyLocShare, style: _easyText.copyWith(fontSize: 18, color: theme.colorScheme.primary)),
              const SizedBox(width: HallySpace.sm),
            ]),
          ),
        ),
      ).withTopGap();
    }
    if (!view.sharing || !view.canStop) return const SizedBox.shrink();
    return Container(
      key: const Key('easy.location.sharing'),
      margin: const EdgeInsets.only(top: HallySpace.md),
      padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.sm, HallySpace.sm),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.powder, b), borderRadius: BorderRadius.circular(HallyRadius.lg)),
      child: Row(children: [
        Icon(HallyIcons.mapPin, size: 28, color: HallyColors.readableOn(HallyColors.powder, b)),
        const SizedBox(width: HallySpace.sm),
        Expanded(
          child: Text(l10n.easyLocSharing,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: HallyColors.readableOn(HallyColors.powder, b))),
        ),
        TextButton(
          key: const Key('easy.location.stop'),
          style: TextButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: _busy ? null : _confirmStop,
          child: Text(l10n.easyLocStop, style: _easyText.copyWith(fontSize: 18)),
        ),
      ]),
    );
  }
}

extension on Widget {
  Widget withTopGap() => Padding(padding: const EdgeInsets.only(top: HallySpace.md), child: this);
}
