import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/token_storage.dart';

/// Light or dark look the user picked in Profile. [system] follows the phone (the default).
enum AppThemeChoice {
  system(ThemeMode.system),
  light(ThemeMode.light),
  dark(ThemeMode.dark);

  const AppThemeChoice(this.mode);

  final ThemeMode mode;

  static AppThemeChoice fromName(String? name) =>
      AppThemeChoice.values.firstWhere((c) => c.name == name, orElse: () => AppThemeChoice.system);
}

/// Where the choice is kept between launches: on this phone only, next to the language choice.
abstract interface class ThemeChoiceStorage {
  Future<AppThemeChoice> read();
  Future<void> write(AppThemeChoice choice);
}

class SecureThemeChoiceStorage implements ThemeChoiceStorage {
  SecureThemeChoiceStorage([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _key = 'hally.theme';
  final FlutterSecureStorage _storage;

  @override
  Future<AppThemeChoice> read() async {
    try {
      return AppThemeChoice.fromName(await _storage.read(key: _key));
    } catch (_) {
      return AppThemeChoice.system; // An unreadable value must never block app start.
    }
  }

  @override
  Future<void> write(AppThemeChoice choice) =>
      choice == AppThemeChoice.system ? _storage.delete(key: _key) : _storage.write(key: _key, value: choice.name);
}

final themeChoiceStorageProvider = Provider<ThemeChoiceStorage>((ref) => SecureThemeChoiceStorage());

/// The stored choice, read once in main() before the first frame so the app never flashes the wrong theme.
final initialThemeChoiceProvider = Provider<AppThemeChoice>((ref) => AppThemeChoice.system);

class ThemeChoiceController extends Notifier<AppThemeChoice> {
  @override
  AppThemeChoice build() => ref.watch(initialThemeChoiceProvider);

  /// Applies at once and is saved for the next launch.
  Future<void> set(AppThemeChoice choice) async {
    state = choice;
    await ref.read(themeChoiceStorageProvider).write(choice);
  }
}

final themeChoiceProvider = NotifierProvider<ThemeChoiceController, AppThemeChoice>(ThemeChoiceController.new);
