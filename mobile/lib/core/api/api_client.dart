import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../auth/token_storage.dart';
import '../config/app_config.dart';
import '../security/parent_lock.dart';

/// Error carrying the RFC 9457 problem `code` returned by the API.
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message, {this.trigger, this.limit, this.resetsAt});

  final int? status;
  final String? code;
  final String message;

  /// Set on 402 answers: why the family needs Family Plus (scan_limit, adult_limit, share_link_limit, advanced_reminder).
  final String? trigger;

  /// Set on plan limits (402) and on the monthly fair use (429): the number the family reached.
  final int? limit;

  /// Set on `assistant.monthly_limit`: when this month's messages to Hally renew.
  final DateTime? resetsAt;

  bool get needsPlus => status == 402;

  /// Plus fair use: this month's messages to Hally are used. Not a paywall; they renew on [resetsAt].
  bool get monthlyLimitReached => code == 'assistant.monthly_limit';

  /// The parent lock check was cancelled on this phone; nothing was sent, so screens stay quiet.
  bool get parentLockCancelled => code == ParentLockCancelled.code;

  @override
  String toString() => 'ApiException($status, $code, $message)';
}

/// The server needs a consent first: `health.consent_required` / `health.consent_declined` (409, for [childId]) or
/// `ai.consent_required` (403).
class ConsentAsk {
  const ConsentAsk(this.code, this.childId);

  final String code;
  final String? childId;

  static bool matches(int? status, Object? code) =>
      (status == 409 && (code == 'health.consent_required' || code == 'health.consent_declined')) ||
      (status == 403 && code == 'ai.consent_required');
}

/// Shows the consent sheet for [ask] and saves the answer through [bare] (a client outside the interceptors, so a
/// failure there cannot wait on this one). True means "send the request again".
typedef ConsentPrompt = Future<bool> Function(ConsentAsk ask, Dio bare);

/// Dio client: attaches the bearer token, adds Idempotency-Key to POSTs, refreshes once on 401.
class ApiClient {
  ApiClient(this._storage, {Dio? dio, this.onSessionExpired, this.guard, this.consentPrompt})
      : dio = dio ?? Dio(BaseOptions(baseUrl: AppConfig.apiBaseUrl, connectTimeout: const Duration(seconds: 15))) {
    this.dio.interceptors.add(QueuedInterceptorsWrapper(onRequest: _onRequest, onError: _onError));
  }

  final Dio dio;
  final TokenStorage _storage;
  final void Function()? onSessionExpired;

  /// Ebeveyn kilidi: false stops the request before it leaves the phone (see [ParentLock.allows]).
  final Future<bool> Function(RequestOptions options)? guard;

  /// Asks for a missing consent and retries once (see [ConsentAsk]).
  final ConsentPrompt? consentPrompt;
  static const _uuid = Uuid();

  Future<void> _onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final guard = this.guard;
    if (guard != null && options.extra['retried'] != true) {
      bool allowed;
      try {
        allowed = await guard(options);
      } catch (_) {
        allowed = false;
      }
      if (!allowed) {
        return handler.reject(DioException(requestOptions: options, type: DioExceptionType.cancel, error: const ParentLockCancelled()));
      }
    }
    final tokens = await _storage.read();
    if (tokens != null && options.extra['anonymous'] != true) {
      options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
    }
    if (options.method == 'POST') {
      options.headers.putIfAbsent('Idempotency-Key', () => _uuid.v4());
    }
    handler.next(options);
  }

  Future<void> _onError(DioException error, ErrorInterceptorHandler handler) async {
    final request = error.requestOptions;
    final data = error.response?.data;
    final prompt = consentPrompt;
    if (prompt != null && data is Map && request.extra['consentAsked'] != true && ConsentAsk.matches(error.response?.statusCode, data['code'])) {
      return _askConsent(prompt, ConsentAsk(data['code'] as String, data['childId'] as String?), error, handler);
    }
    final isAuthCall = request.path.startsWith('/api/v1/auth/');
    if (error.response?.statusCode != 401 || isAuthCall || request.extra['retried'] == true) {
      return handler.next(error);
    }

    final tokens = await _storage.read();
    if (tokens == null) return handler.next(error);

    try {
      // A bare Dio (no interceptors, so no refresh loop) on the same transport.
      final refresher = Dio(BaseOptions(baseUrl: dio.options.baseUrl))..httpClientAdapter = dio.httpClientAdapter;
      final res = await refresher
          .post<Map<String, dynamic>>('/api/v1/auth/refresh', data: {'refreshToken': tokens.refreshToken});
      final body = res.data!;
      await _storage.write(StoredTokens(
        accessToken: body['accessToken'] as String,
        refreshToken: body['refreshToken'] as String,
      ));
      request.extra['retried'] = true;
      request.headers['Authorization'] = 'Bearer ${body['accessToken']}';
    } on DioException {
      await _storage.clear();
      onSessionExpired?.call();
      return handler.next(error);
    }

    // A multipart body can only be sent once: retry with a fresh copy.
    final body = request.data;
    if (body is FormData) request.data = body.clone();
    try {
      handler.resolve(await dio.fetch<dynamic>(request));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (e) {
      // Never leave the queued interceptor without an answer, or the caller waits forever.
      handler.next(DioException(requestOptions: request, error: e));
    }
  }

  Future<void> _askConsent(ConsentPrompt prompt, ConsentAsk ask, DioException error, ErrorInterceptorHandler handler) async {
    final request = error.requestOptions;
    request.extra['consentAsked'] = true;
    final bare = Dio(BaseOptions(baseUrl: dio.options.baseUrl, headers: {
      if (request.headers['Authorization'] != null) 'Authorization': request.headers['Authorization'],
    }))
      ..httpClientAdapter = dio.httpClientAdapter;
    bool again;
    try {
      again = await prompt(ask, bare);
    } catch (_) {
      again = false;
    }
    if (!again) return handler.next(error);
    final body = request.data;
    if (body is FormData) request.data = body.clone();
    try {
      handler.resolve(await dio.fetch<dynamic>(request));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (e) {
      handler.next(DioException(requestOptions: request, error: e));
    }
  }

  static ApiException toApiException(Object error) {
    if (error is DioException) {
      if (error.error is ParentLockCancelled) return ApiException(null, ParentLockCancelled.code, ParentLockCancelled.code);
      final data = error.response?.data;
      if (data is Map) {
        return ApiException(
          error.response?.statusCode,
          data['code'] as String?,
          (data['title'] ?? error.message ?? '').toString(),
          trigger: data['trigger'] as String?,
          limit: (data['limit'] as num?)?.toInt(),
          resetsAt: DateTime.tryParse(data['resetsAt']?.toString() ?? '')?.toLocal(),
        );
      }
      return ApiException(error.response?.statusCode, null, error.message ?? 'network error');
    }
    return ApiException(null, null, error.toString());
  }
}

/// Set in main.dart (the consent sheets live in features/privacy); null in tests.
final consentPromptProvider = Provider<ConsentPrompt?>((ref) => null);

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(tokenStorageProvider),
    guard: ref.watch(parentLockProvider).allows, consentPrompt: ref.watch(consentPromptProvider)));
