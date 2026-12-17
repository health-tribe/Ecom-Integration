import 'dart:async';
import 'package:dio/dio.dart';
import '../storage/token_vault.dart';

typedef OnAuthFailure = Future<void> Function(String reason);

class AuthInterceptor extends QueuedInterceptor {
  AuthInterceptor({
    required this.vault,
    required this.refreshDio,
    required this.onAuthFailure,
  });

  final TokenVault vault;
  final Dio refreshDio; // plain Dio: no interceptor, no recursion
  final OnAuthFailure onAuthFailure;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra['skipAuth'] == true) return handler.next(options);

    final requestEpoch = vault.sessionEpoch;
    var tokens = await vault.read();
    if (tokens == null || vault.sessionEpoch != requestEpoch) {
      return handler.reject(
        DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
          error: 'NO_SESSION',
        ),
      );
    }

    final requestUserId = tokens.userId;
    options.extra['_authSessionEpoch'] = requestEpoch;
    options.extra['_authUserId'] = requestUserId;

    // Proactive refresh: renew before the request rather than after a 401.
    if (tokens.isExpired) {
      final refreshed = await vault.refreshTokens(dio: refreshDio);
      if (refreshed == null) {
        final wasRejected = vault.consumeRejectedEpoch(requestEpoch);
        final stillHasTokens = await vault.read();
        if (wasRejected && stillHasTokens == null) {
          await onAuthFailure('REFRESH_REJECTED');
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: 'SESSION_EXPIRED',
            ),
          );
        }
        if (vault.sessionEpoch != requestEpoch) {
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: 'SESSION_CHANGED',
            ),
          );
        }
        if (stillHasTokens == null) {
          await onAuthFailure('REFRESH_REJECTED');
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: 'SESSION_EXPIRED',
            ),
          );
        }
        // Network error: let the request proceed with the existing expired token.
        // It will fail naturally with a connection error or a 401, but won't force logout.
      } else {
        if (vault.sessionEpoch != requestEpoch) {
          return handler.reject(
            DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              error: 'SESSION_CHANGED',
            ),
          );
        }
        tokens = refreshed;
      }
    }

    if (vault.sessionEpoch != requestEpoch || tokens.userId != requestUserId) {
      return handler.reject(
        DioException(
          requestOptions: options,
          type: DioExceptionType.cancel,
          error: 'SESSION_CHANGED',
        ),
      );
    }

    options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
    options.headers['X-Client'] = 'ios-flutter';
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final is401 = err.response?.statusCode == 401;
    final retried = err.requestOptions.extra['retried'] == true;

    if (!is401 || retried || err.requestOptions.extra['skipAuth'] == true) {
      return handler.next(err);
    }

    final requestEpoch = err.requestOptions.extra['_authSessionEpoch'] as int?;
    final requestUserId = err.requestOptions.extra['_authUserId'] as String?;
    if (requestEpoch == null || vault.sessionEpoch != requestEpoch) {
      return handler.next(err);
    }

    final tokens = await vault.refreshTokens(dio: refreshDio);
    if (tokens == null) {
      final wasRejected = vault.consumeRejectedEpoch(requestEpoch);
      final stillHasTokens = await vault.read();
      if ((wasRejected || vault.sessionEpoch == requestEpoch) &&
          stillHasTokens == null) {
        await onAuthFailure('REFRESH_REJECTED');
      }
      return handler.next(err);
    }

    if (tokens.userId != requestUserId || vault.sessionEpoch != requestEpoch) {
      return handler.next(err);
    }

    // Replay the original request once with the new token.
    final o = err.requestOptions
      ..extra['retried'] = true
      ..headers['Authorization'] = 'Bearer ${tokens.accessToken}';

    try {
      final res = await refreshDio.fetch(o);
      return handler.resolve(res);
    } on DioException catch (dioErr) {
      return handler.next(dioErr);
    }
  }
}
