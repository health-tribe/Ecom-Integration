import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/env.dart';
import '../storage/token_vault.dart';
import '../../features/auth/domain/auth_controller.dart';
import 'api_environment_interceptor.dart';
import 'auth_interceptor.dart';
import 'cert_pinning.dart';

class ApiClient {
  ApiClient(this._dio);

  final Dio _dio;

  static String _normalizePath(String path) {
    final clean = path.startsWith('/') ? path : '/$path';
    return clean.startsWith('/api/') ? clean : '/api$clean';
  }

  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    final r = await _dio.get(_normalizePath(path), queryParameters: query);

    return _unwrap<T>(r);
  }

  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    final r = await _dio.post(
      _normalizePath(path),
      data: body,
      options: Options(extra: {'skipAuth': skipAuth}),
    );
    return _unwrap<T>(r);
  }

  Future<T> patch<T>(String path, {Object? body}) async {
    final r = await _dio.patch(_normalizePath(path), data: body);

    return _unwrap<T>(r);
  }

  Future<void> delete(String path) async {
    final r = await _dio.delete(_normalizePath(path));

    final statusCode = r.statusCode ?? 0;

    if (statusCode < 200 || statusCode >= 400) {
      final body = r.data;

      String message = 'Request failed';

      if (body is Map) {
        message =
            body['detail']?.toString() ??
            body['error']?['message']?.toString() ??
            message;
      }

      throw ApiException(
        code: 'HTTP_$statusCode',
        message: message,
        status: statusCode,
      );
    }
  }

  T _unwrap<T>(Response r) {
    final body = r.data;
    final statusCode = r.statusCode ?? 0;

    // Reject all error status responses (4xx, 5xx).
    if (statusCode < 200 || statusCode >= 400) {
      String message = 'Request failed';

      if (body is Map) {
        message =
            body['detail']?.toString() ??
            body['error']?['message']?.toString() ??
            message;
      }

      throw ApiException(
        code: 'HTTP_$statusCode',
        message: message,
        status: statusCode,
      );
    }

    // Handle API envelope failures.
    if (body is Map && body['success'] == false) {
      throw ApiException(
        code: body['error']?['code']?.toString() ?? 'UNKNOWN',
        message:
            body['error']?['message']?.toString() ?? 'Something went wrong',
        status: statusCode,
      );
    }

    dynamic result = body;

    // Unwrap {"data": ...} responses.
    if (body is Map && body.containsKey('data') && body['data'] != null) {
      result = body['data'];
    }

    if (result == null) {
      return null as T;
    }

    if (result is Map) {
      try {
        final map = Map<String, dynamic>.from(result);

        if (map is T) {
          return map as T;
        }
      } catch (_) {}
    }

    return result as T;
  }
}

class ApiException implements Exception {
  ApiException({
    required this.code,
    required this.message,
    required this.status,
  });

  final String code;
  final String message;
  final int status;

  @override
  String toString() {
    return 'ApiException($status $code): $message';
  }
}

/// Bare Dio used only for token refresh and request replay.
final rawDioProvider = Provider<Dio>((ref) {
  final d = Dio(
    BaseOptions(
      baseUrl: Env.apiBaseUrl,
      connectTimeout: Env.connectTimeout,
      receiveTimeout: Env.receiveTimeout,
      headers: {'Content-Type': 'application/json'},
      validateStatus: (s) => s != null && s < 500,
    ),
  );

  d.interceptors.add(ApiEnvironmentInterceptor());
  d.httpClientAdapter = buildPinnedAdapter();

  return d;
});

final dioProvider = Provider<Dio>((ref) {
  final d = Dio(
    BaseOptions(
      baseUrl: Env.apiBaseUrl,
      connectTimeout: Env.connectTimeout,
      receiveTimeout: Env.receiveTimeout,
      headers: {'Content-Type': 'application/json'},
      validateStatus: (s) => s != null && s < 500,
    ),
  );

  d.interceptors.add(ApiEnvironmentInterceptor());
  d.httpClientAdapter = buildPinnedAdapter();

  d.interceptors.add(
    AuthInterceptor(
      vault: ref.watch(tokenVaultProvider),
      refreshDio: ref.watch(rawDioProvider),
      onAuthFailure: (reason) async {
        await ref.read(authControllerProvider.notifier).forceLogout(reason);
      },
    ),
  );

  return d;
});

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(ref.watch(dioProvider));
});
