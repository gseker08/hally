import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class StoredTokens {
  const StoredTokens({required this.accessToken, required this.refreshToken});

  final String accessToken;
  final String refreshToken;
}

/// Tokens live only in the platform keystore / keychain.
abstract interface class TokenStorage {
  Future<StoredTokens?> read();
  Future<void> write(StoredTokens tokens);
  Future<void> clear();
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _accessKey = 'hally.access_token';
  static const _refreshKey = 'hally.refresh_token';
  final FlutterSecureStorage _storage;

  @override
  Future<StoredTokens?> read() async {
    final access = await _storage.read(key: _accessKey);
    final refresh = await _storage.read(key: _refreshKey);
    if (access == null || refresh == null) return null;
    return StoredTokens(accessToken: access, refreshToken: refresh);
  }

  @override
  Future<void> write(StoredTokens tokens) async {
    await _storage.write(key: _accessKey, value: tokens.accessToken);
    await _storage.write(key: _refreshKey, value: tokens.refreshToken);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }
}

/// A sign-out the server has not heard of yet (no internet at that moment). It is sent at the next start or sign-in, so
/// the old session ends and this phone stops getting that person's notifications.
abstract interface class PendingSignOutStore {
  Future<({String refreshToken, String? deviceToken})?> read();
  Future<void> write(String refreshToken, String? deviceToken);
  Future<void> clear();
}

class SecurePendingSignOutStore implements PendingSignOutStore {
  SecurePendingSignOutStore([FlutterSecureStorage? storage]) : _storage = storage ?? hallySecureStorage;

  static const _sessionKey = 'hally.sign_out.session';
  static const _deviceKey = 'hally.sign_out.device';
  final FlutterSecureStorage _storage;

  @override
  Future<({String refreshToken, String? deviceToken})?> read() async {
    final refresh = await _storage.read(key: _sessionKey);
    return refresh == null ? null : (refreshToken: refresh, deviceToken: await _storage.read(key: _deviceKey));
  }

  @override
  Future<void> write(String refreshToken, String? deviceToken) async {
    await _storage.write(key: _deviceKey, value: deviceToken);
    await _storage.write(key: _sessionKey, value: refreshToken);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _sessionKey);
    await _storage.delete(key: _deviceKey);
  }
}

/// The keychain/keystore Hally uses. On iPhone the items stay readable after the first unlock since a restart, so
/// lock-screen buttons (Durdur, Verdim) and widgets can call the API while the phone is locked. They never leave
/// this device (no iCloud Keychain sync, not in backups restored to another phone).
const hallySecureStorage = FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device));

final tokenStorageProvider = Provider<TokenStorage>((ref) => SecureTokenStorage());
