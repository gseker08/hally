import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/auth/token_storage.dart';

class _Tokens implements TokenStorage {
  StoredTokens? tokens = const StoredTokens(accessToken: 'a', refreshToken: 'r1');

  @override
  Future<StoredTokens?> read() async => tokens;
  @override
  Future<void> write(StoredTokens t) async => tokens = t;
  @override
  Future<void> clear() async => tokens = null;
}

class _Pending implements PendingSignOutStore {
  ({String refreshToken, String? deviceToken})? value;

  @override
  Future<({String refreshToken, String? deviceToken})?> read() async => value;
  @override
  Future<void> write(String refreshToken, String? deviceToken) async => value = (refreshToken: refreshToken, deviceToken: deviceToken);
  @override
  Future<void> clear() async => value = null;
}

class _Server implements HttpClientAdapter {
  var online = true;
  final calls = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (!online) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    calls.add('${options.path} ${jsonEncode(options.data)}');
    final body = options.path.endsWith('/dev') ? {'tokens': {'accessToken': 'b', 'refreshToken': 'r2'}} : <String, dynamic>{};
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late _Tokens tokens;
  late _Pending pending;
  late _Server server;
  late AuthRepository auth;

  setUp(() {
    tokens = _Tokens();
    pending = _Pending();
    server = _Server();
    final api = ApiClient(tokens);
    api.dio.httpClientAdapter = server;
    auth = AuthRepository(api, tokens, pending);
  });

  const signOut = '/api/v1/auth/sign-out {"refreshToken":"r1","deviceToken":"phone"}';

  test('signing out ends the session on the server too', () async {
    await auth.signOut(deviceToken: 'phone');
    expect(tokens.tokens, isNull);
    expect(server.calls, [signOut]);
    expect(pending.value, isNull);
  });

  test('without internet the phone signs out at once and the server hears at the next start', () async {
    server.online = false;
    await auth.signOut(deviceToken: 'phone');
    expect(tokens.tokens, isNull);
    expect(pending.value?.refreshToken, 'r1');

    server.online = true;
    expect(await auth.currentUser(), isNull);
    await pumpEventQueue();
    expect(server.calls, [signOut]);
    expect(pending.value, isNull);
  });

  test('a waiting sign-out is sent before the next sign-in, so the new session keeps its notifications', () async {
    server.online = false;
    await auth.signOut(deviceToken: 'phone');
    server.online = true;
    await auth.signInWithDev('anne@test.hally', 'Anne', 'tr');
    expect(server.calls.first, signOut);
    expect(server.calls, hasLength(2));
    expect(tokens.tokens?.refreshToken, 'r2');
  });
}
