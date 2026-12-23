import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Runs before every test file: the keystore is an empty one in memory, so pages that read it (child mode) don't wait for
/// a plugin that isn't there.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  FlutterSecureStorage.setMockInitialValues({});
  await testMain();
}
