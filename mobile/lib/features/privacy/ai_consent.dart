import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/token_storage.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'consents.dart';
import 'privacy_repository.dart';
import 'package:hally/core/design/icons.dart';

/// Whether the user agreed that photos, text and assistant messages are sent to the AI provider.
///
/// App Store guideline 5.1.2(i) and KVKK ask for clear disclosure and permission before personal data
/// (here possibly about children) goes to a third-party AI service. The answer is recorded on the server (with the
/// text version, so it can be shown later) and cached on the device; it can be withdrawn on the privacy screen.
abstract interface class AiConsentStorage {
  Future<bool> read();
  Future<void> write(bool granted);
}

class SecureAiConsentStorage implements AiConsentStorage {
  SecureAiConsentStorage([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _key = 'hally.ai_consent';
  final FlutterSecureStorage _storage;

  @override
  Future<bool> read() async {
    try {
      return await _storage.read(key: _key) != null;
    } catch (_) {
      return false; // Unreadable: ask again rather than assume a yes.
    }
  }

  @override
  Future<void> write(bool granted) => granted
      ? _storage.write(key: _key, value: DateTime.now().toUtc().toIso8601String())
      : _storage.delete(key: _key);
}

/// The server's record is the truth; the phone's copy is used only when the server cannot be reached. An answer kept
/// only on the phone by an older version is asked once more, so the server has it too.
class ServerAiConsentStorage implements AiConsentStorage {
  ServerAiConsentStorage(this._local, this._server);

  final AiConsentStorage _local;
  final ConsentsRepository _server;

  @override
  Future<bool> read() async {
    try {
      final granted = (await _server.get()).ai != null;
      await _local.write(granted);
      return granted;
    } catch (_) {
      return _local.read();
    }
  }

  @override
  Future<void> write(bool granted) async {
    await _server.setAi(granted);
    await _local.write(granted);
  }
}

final aiConsentStorageProvider =
    Provider<AiConsentStorage>((ref) => ServerAiConsentStorage(SecureAiConsentStorage(), ref.watch(consentsRepositoryProvider)));

class AiConsentController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() => ref.watch(aiConsentStorageProvider).read();

  Future<void> set(bool granted) async {
    await ref.read(aiConsentStorageProvider).write(granted);
    state = AsyncData(granted);
  }
}

final aiConsentProvider = AsyncNotifierProvider<AiConsentController, bool>(AiConsentController.new);

/// Call before anything that sends the user's content to the AI provider. Returns true when the user already
/// agreed or agrees now; false means "do not send".
Future<bool> ensureAiConsent(BuildContext context, WidgetRef ref) async {
  if (await ref.read(aiConsentProvider.future)) return true;
  if (!context.mounted) return false;
  if (!await askAiConsent(context, ref.read)) return false;
  try {
    await ref.read(aiConsentProvider.notifier).set(true);
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiClient.toApiException(e).message)));
    return false;
  }
  return true;
}

/// Shows the AI consent sheet; true when the user agreed (nothing is saved here).
Future<bool> askAiConsent(BuildContext context, T Function<T>(ProviderListenable<T> provider) read) async {
  String? provider;
  try {
    provider = (await read(privacyInfoProvider.future)).aiProviderName;
  } catch (_) {
    // Offline: the sheet still explains what happens, just without the provider's name.
  }
  if (!context.mounted) return false;
  final agreed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => AiConsentSheet(providerName: provider),
  );
  return agreed == true;
}

class AiConsentSheet extends StatelessWidget {
  const AiConsentSheet({super.key, this.providerName});

  final String? providerName;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final points = [
      (HallyIcons.cloudArrowUp, providerName == null ? l10n.aiConsentWhat : l10n.aiConsentWhatNamed(providerName!)),
      (HallyIcons.baby, l10n.aiConsentChildren),
      (HallyIcons.prohibit, l10n.aiConsentNoAds),
      (HallyIcons.arrowCounterClockwise, l10n.aiConsentWithdraw),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.lg, HallySpace.lg, HallySpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.aiConsentTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: HallySpace.md),
          for (final (icon, text) in points)
            Padding(
              padding: const EdgeInsets.only(bottom: HallySpace.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HallyIconBadge(icon: icon, color: HallyColors.sky, size: 36),
                  const SizedBox(width: HallySpace.md),
                  Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
                ],
              ),
            ),
          const SizedBox(height: HallySpace.md),
          FilledButton(
            key: const Key('aiConsent.accept'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.aiConsentAccept),
          ),
          TextButton(
            key: const Key('aiConsent.decline'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.aiConsentDecline),
          ),
        ],
      ),
    );
  }
}
