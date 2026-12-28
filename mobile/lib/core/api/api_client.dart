import 'dart:io' show HttpException, SocketException;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../auth/token_storage.dart';
import '../config/app_config.dart';
import '../security/parent_lock.dart';

/// Error carrying the RFC 9457 problem `code` returned by the API.
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message, {this.trigger, this.limit, this.resetsAt, this.noAnswer = false});

  final int? status;
  final String? code;
  final String message;

  /// Set on 402 answers: why the family needs Family Plus (scan_limit, adult_limit, share_link_limit, advanced_reminder).
  final String? trigger;

  /// Set on plan limits (402): the number the family reached.
  final int? limit;

  /// Set on `assistant.monthly_limit`: when this month's messages to Hally renew.
  final DateTime? resetsAt;

  bool get needsPlus => status == 402;

  /// No answer came back at all: no connection, or it was lost on the way.
  final bool noAnswer;

  /// Plus hidden monthly cap on messages to Hally. Not a paywall; Hally reopens on [resetsAt].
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

/// How every client talks to the API. Without a receive timeout a connection that dies halfway leaves the screen loading for ever.
/// Longer than the server waits for the AI service (60 s), so its own answer still arrives.
BaseOptions hallyApiOptions() => BaseOptions(
      baseUrl: AppConfig.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 75),
      // The server notes a child's iPad or iPhone, where the lock and the app and site controls don't run yet.
      headers: {if (!kIsWeb) 'X-Hally-Platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android'},
    );

/// Dio client: attaches the bearer token, adds Idempotency-Key to POSTs, refreshes once on 401.
class ApiClient {
  ApiClient(this._storage, {Dio? dio, this.onSessionExpired, this.guard, this.consentPrompt})
      : dio = dio ?? Dio(hallyApiOptions()) {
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
      final refresher = Dio(BaseOptions(
        baseUrl: dio.options.baseUrl,
        connectTimeout: dio.options.connectTimeout,
        receiveTimeout: dio.options.receiveTimeout,
      ))
        ..httpClientAdapter = dio.httpClientAdapter;
      final res = await refresher
          .post<Map<String, dynamic>>('/api/v1/auth/refresh', data: {'refreshToken': tokens.refreshToken});
      final body = res.data!;
      await _storage.write(StoredTokens(
        accessToken: body['accessToken'] as String,
        refreshToken: body['refreshToken'] as String,
      ));
      request.extra['retried'] = true;
      request.headers['Authorization'] = 'Bearer ${body['accessToken']}';
    } on DioException catch (refreshError) {
      // Only the server's own "no" ends the session. Without a connection, or while the server restarts, the person
      // stays signed in: the caller gets the connection error (not the 401, which would sign them out).
      if (refreshError.response?.statusCode != 401) {
        return handler.next(DioException(
          requestOptions: request,
          type: refreshError.type,
          response: refreshError.response,
          error: refreshError.error,
          message: refreshError.message,
        ));
      }
      await _storage.clear();
      onSessionExpired?.call();
      return handler.next(error);
    } catch (e) {
      return handler.next(DioException(requestOptions: request, error: e));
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
    } catch (e, stack) {
      // The original answer goes back to the screen; say why the consent sheet did not open.
      debugPrint('consent prompt failed: $e\n$stack');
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
      return ApiException(
        error.response?.statusCode,
        null,
        error.message ?? 'network error',
        noAnswer: switch (error.type) {
          DioExceptionType.connectionError || DioExceptionType.connectionTimeout || DioExceptionType.sendTimeout || DioExceptionType.receiveTimeout => true,
          // A connection that breaks halfway arrives as "unknown".
          DioExceptionType.unknown => error.error is SocketException || error.error is HttpException,
          _ => false,
        },
      );
    }
    return ApiException(null, null, error.toString());
  }
}

/// Set in main.dart (the consent sheets live in features/privacy); null in tests.
final consentPromptProvider = Provider<ConsentPrompt?>((ref) => null);

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(tokenStorageProvider),
    guard: ref.watch(parentLockProvider).allows, consentPrompt: ref.watch(consentPromptProvider)));
