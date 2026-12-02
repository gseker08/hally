import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Runs [onResume] each time the app comes back to the front, and stops when the provider is disposed.
/// A "Durdur" tapped on a notification is handled by a background engine: the live event can be missed while
/// it starts, so what the screens show is re-read from the server on return.
void refreshOnResume(Ref ref, VoidCallback onResume) {
  final listener = AppLifecycleListener(onResume: onResume);
  ref.onDispose(listener.dispose);
}
