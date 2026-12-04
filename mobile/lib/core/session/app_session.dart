import 'package:flutter/foundation.dart';

/// Signing out or switching accounts starts the app over with a fresh provider tree, so nothing the previous person
/// loaded (their family, the children a caregiver may see, cached lists) can show to the next one on the same phone.
/// main() keys the ProviderScope on [generation].
class AppSession {
  AppSession._();

  static final generation = ValueNotifier<int>(0);

  static void restart() => generation.value++;

  /// Whether going from [before] to [after] (signed-in user ids, null = signed out) needs a fresh start.
  static bool needsRestart(String? before, String? after) => before != null && before != after;
}
