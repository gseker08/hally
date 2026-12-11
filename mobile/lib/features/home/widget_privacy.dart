import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/token_storage.dart';

/// "Widget'ta çocuk adlarını gizle": the home screen widgets (and the iPhone Live Activities, which read the same
/// data) show a child's initial instead of the name. Per phone, off unless turned on; kept in the platform keystore.
class WidgetHideNamesController extends Notifier<bool> {
  static const _key = 'hally.widget.hideNames';

  FlutterSecureStorage get _storage => ref.read(widgetPrivacyStorageProvider);

  @override
  bool build() {
    _load();
    return false;
  }

  Future<void> _load() async {
    try {
      if (await _storage.read(key: _key) == '1') state = true;
    } catch (_) {
      // Unreadable: names stay as they were.
    }
  }

  Future<void> set(bool on) async {
    state = on;
    try {
      on ? await _storage.write(key: _key, value: '1') : await _storage.delete(key: _key);
    } catch (_) {}
  }
}

final widgetPrivacyStorageProvider = Provider<FlutterSecureStorage>((ref) => hallySecureStorage);
final widgetHideNamesProvider = NotifierProvider<WidgetHideNamesController, bool>(WidgetHideNamesController.new);

/// [text] with every child's first name (whole word, any case) turned into its initial: "Ela'yı al" → "E.'yı al".
String hideChildNames(String text, Iterable<String> names) {
  var out = text;
  for (final name in names.where((n) => n.trim().isNotEmpty)) {
    final initial = '${name.characters.first.toUpperCase()}.';
    out = out.replaceAllMapped(RegExp('(?<![\\p{L}])${RegExp.escape(name)}(?![\\p{L}])', caseSensitive: false, unicode: true), (_) => initial);
  }
  return out;
}
