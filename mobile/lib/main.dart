import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'app.dart';
import 'core/api/api_client.dart';
import 'core/config/app_config.dart';
import 'core/design/app_theme_mode.dart';
import 'core/locale/app_language.dart';
import 'core/monitoring/error_scrubber.dart';
import 'core/session/app_session.dart';
import 'features/notifications/ios_background.dart';
import 'features/privacy/consents.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // iPhone widgets read what the app saves in the shared App Group.
  if (!kIsWeb && Platform.isIOS) await HomeWidget.setAppGroupId(iosAppGroup);
  final language = await SecureLanguageStorage().read();
  final themeChoice = await SecureThemeChoiceStorage().read();
  void run() => runApp(_SessionRoot(initialLanguage: language, initialTheme: themeChoice));

  // Crash and error reports only when a DSN is passed (--dart-define=SENTRY_DSN=...). Only the code error is sent:
  // no user identity, IP, request bodies, breadcrumbs, performance traces, screenshots or view hierarchy.
  if (AppConfig.sentryDsn.isEmpty) {
    run();
    return;
  }

  await SentryFlutter.init(
    (o) {
      o.dsn = AppConfig.sentryDsn;
      o.environment = AppConfig.environment;
      o.sendDefaultPii = false;
      o.attachScreenshot = false;
      o.attachViewHierarchy = false;
      o.maxBreadcrumbs = 0;
      // Tokens, e-mails, phone numbers, ids and locations are masked in what is sent (docs/logging.md).
      o.beforeSend = scrubEvent;
      o.beforeBreadcrumb = dropBreadcrumb;
    },
    appRunner: run,
  );
}

/// One ProviderScope per signed-in session: [AppSession.restart] replaces it, and the language is read again so a
/// choice made during the session is kept. The light/dark choice is read again the same way.
class _SessionRoot extends StatefulWidget {
  const _SessionRoot({required this.initialLanguage, required this.initialTheme});

  final AppLanguage initialLanguage;
  final AppThemeChoice initialTheme;

  @override
  State<_SessionRoot> createState() => _SessionRootState();
}

class _SessionRootState extends State<_SessionRoot> {
  late AppLanguage _language = widget.initialLanguage;
  late AppThemeChoice _theme = widget.initialTheme;
  int _generation = AppSession.generation.value;

  @override
  void initState() {
    super.initState();
    AppSession.generation.addListener(_restart);
  }

  @override
  void dispose() {
    AppSession.generation.removeListener(_restart);
    super.dispose();
  }

  Future<void> _restart() async {
    final language = await SecureLanguageStorage().read();
    final theme = await SecureThemeChoiceStorage().read();
    if (!mounted) return;
    setState(() {
      _language = language;
      _theme = theme;
      _generation = AppSession.generation.value;
    });
  }

  @override
  Widget build(BuildContext context) => ProviderScope(
        key: ValueKey(_generation),
        // Riverpod 3 retries failed providers by itself; Hally shows the error with its own retry button instead.
        retry: (retryCount, error) => null,
        overrides: [
          initialLanguageProvider.overrideWithValue(_language),
          initialThemeChoiceProvider.overrideWithValue(_theme),
          consentPromptProvider.overrideWith((ref) => (ask, bare) => promptConsent(ref, ask, bare)),
        ],
        child: const HallyApp(),
      );
}
