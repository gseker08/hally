import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/auth/token_storage.dart';

class _MemoryTokens implements TokenStorage {
  StoredTokens? tokens = const StoredTokens(accessToken: 'old', refreshToken: 'r1');
  var cleared = false;

  @override
  Future<StoredTokens?> read() async => tokens;

  @override
  Future<void> write(StoredTokens t) async => tokens = t;

  @override
  Future<void> clear() async {
    cleared = true;
    tokens = null;
  }
}

/// Answers 401 to the first upload, then 201 once the refreshed token is sent.
/// Reads the whole request body like a real transport, so a finalized FormData would fail.
class _Adapter implements HttpClientAdapter {
  final uploads = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (requestStream != null) await requestStream.drain<void>();
    ResponseBody json(int status, Object body) =>
        ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

    if (options.path == '/api/v1/auth/refresh') return json(200, {'accessToken': 'new', 'refreshToken': 'r2'});
    final auth = options.headers['Authorization'] as String?;
    uploads.add(auth ?? '');
    return auth == 'Bearer new' ? json(201, {'id': 'c1'}) : json(401, {'code': 'auth.unauthorized'});
  }

  @override
  void close({bool force = false}) {}
}

/// The access token ran out; the refresh answers with [refresh].
class _RefreshAdapter implements HttpClientAdapter {
  _RefreshAdapter(this.refresh);

  final ResponseBody Function(RequestOptions options) refresh;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async =>
      options.path == '/api/v1/auth/refresh' ? refresh(options) : _status(401);

  @override
  void close({bool force = false}) {}
}

ResponseBody _status(int status) =>
    ResponseBody.fromString(jsonEncode({'title': 'x'}), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

void main() {
  final outages = <String, ResponseBody Function(RequestOptions)>{
    'no connection': (o) => throw DioException.connectionError(requestOptions: o, reason: 'offline'),
    'a connection that dies halfway': (o) => throw DioException.receiveTimeout(timeout: const Duration(seconds: 60), requestOptions: o),
    'a server that restarts': (_) => _status(502),
    'a busy server': (_) => _status(429),
  };
  for (final MapEntry(key: name, value: refresh) in outages.entries) {
    test('$name during the token refresh does not sign the person out', () async {
      final tokens = _MemoryTokens();
      var expired = 0;
      final client = ApiClient(tokens,
          dio: Dio(BaseOptions(baseUrl: 'http://api.test'))..httpClientAdapter = _RefreshAdapter(refresh), onSessionExpired: () => expired++);

      // The same call the app makes on every start.
      await expectLater(
        AuthRepository(client, tokens).currentUser().timeout(const Duration(seconds: 5)),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', isNot(401))),
      );
      expect(tokens.cleared, isFalse);
      expect(tokens.tokens?.refreshToken, 'r1');
      expect(expired, 0);
    });
  }

  test('a refused refresh token still signs the person out', () async {
    final tokens = _MemoryTokens();
    var expired = 0;
    final client = ApiClient(tokens,
        dio: Dio(BaseOptions(baseUrl: 'http://api.test'))..httpClientAdapter = _RefreshAdapter((_) => _status(401)), onSessionExpired: () => expired++);
    expect(await AuthRepository(client, tokens).currentUser().timeout(const Duration(seconds: 5)), isNull);
    expect(tokens.cleared, isTrue);
    expect(expired, 1);
  });

  test('every client gives up on a connection that dies halfway', () {
    expect(hallyApiOptions().connectTimeout, isNotNull);
    expect(hallyApiOptions().receiveTimeout, isNotNull);
  });

  test('a multipart upload that gets 401 is retried with a fresh body after the token refresh', () async {
    final tokens = _MemoryTokens();
    final adapter = _Adapter();
    final client = ApiClient(tokens, dio: Dio(BaseOptions(baseUrl: 'http://api.test'))..httpClientAdapter = adapter);

    final res = await client.dio
        .post<Map<String, dynamic>>(
          '/api/v1/families/f1/captures',
          data: FormData.fromMap({'source': 'Gallery', 'file': MultipartFile.fromBytes([1, 2, 3], filename: 'a.png')}),
        )
        .timeout(const Duration(seconds: 5));

    expect(res.statusCode, 201);
    expect(adapter.uploads, ['Bearer old', 'Bearer new']);
    expect(tokens.tokens?.refreshToken, 'r2');
    expect(tokens.cleared, isFalse);
  });
}
