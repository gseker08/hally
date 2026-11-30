import '../../l10n/gen/app_localizations.dart';
import 'api_client.dart';

/// The snackbar text for a failed call: a cancelled parent lock check says so instead of "something went wrong".
String apiErrorText(AppLocalizations l10n, Object error) =>
    error is ApiException && error.parentLockCancelled ? l10n.parentLockCancelled : l10n.errorGeneric;
