import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/locale/app_language.dart';
import '../../l10n/gen/app_localizations.dart';
import 'package:hally/core/design/icons.dart';
import 'package:hally/core/design/tokens.dart';

/// Language names are written in their own language so they can be found whatever the current language is.
String languageLabel(AppLocalizations l10n, AppLanguage language) => switch (language) {
      AppLanguage.system => l10n.languageSystem,
      AppLanguage.tr => 'Türkçe',
      AppLanguage.en => 'English',
      AppLanguage.de => 'Deutsch',
      AppLanguage.ja => '日本語',
      AppLanguage.ko => '한국어',
      AppLanguage.zh => '中文',
      AppLanguage.pt => 'Português (Brasil)',
      AppLanguage.hi => 'हिन्दी',
      AppLanguage.id => 'Bahasa Indonesia',
    };

/// A small "文A Türkçe ⌄" pill for the first-run screens, so someone whose phone is in another language (or who
/// wants Hally in another one) can switch before reading any setup text. It names the language actually shown,
/// also while the choice is "follow the phone", and opens the same sheet as Profile → Dil.
class LanguagePill extends ConsumerWidget {
  const LanguagePill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final chosen = ref.watch(languageProvider);
    final shown =
        chosen == AppLanguage.system ? AppLanguage.fromCode(Localizations.localeOf(context).languageCode) : chosen;
    final label = languageLabel(l10n, shown == AppLanguage.system ? AppLanguage.en : shown);
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      button: true,
      label: '${l10n.languageTitle}: $label',
      excludeSemantics: true,
      child: Material(
        color: theme.colorScheme.surface.withValues(alpha: 0.9),
        shape: StadiumBorder(side: BorderSide(color: dark ? HallyColors.lineDark : HallyColors.lineSoft)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showLanguageSheet(context),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(HallyIcons.translate, size: 18, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Text(label, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(width: 2),
                  Icon(HallyIcons.caretDown, size: 14, color: theme.colorScheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showLanguageSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (_) => const _LanguageSheet(),
    );

class _LanguageSheet extends ConsumerWidget {
  const _LanguageSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(languageProvider);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(l10n.languageTitle, style: Theme.of(context).textTheme.titleLarge),
          ),
          // Nine languages do not fit a short phone's sheet, so the list scrolls.
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final language in AppLanguage.values)
                  ListTile(
                    key: Key('language.${language.name}'),
                    title: Text(languageLabel(l10n, language)),
                    subtitle: language == AppLanguage.system ? Text(l10n.languageSystemBody) : null,
                    trailing: language == current
                        ? Icon(HallyIcons.check, color: Theme.of(context).colorScheme.primary)
                        : null,
                    selected: language == current,
                    onTap: () {
                      ref.read(languageProvider.notifier).set(language);
                      Navigator.of(context).pop();
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
