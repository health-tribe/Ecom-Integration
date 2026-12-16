import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:http/http.dart' as http;

class ApiService {
  static final http.Client _client = http.Client();
  static const defaultBaseUrl = ApiConstants.apiBaseUrl;
  static const defaultApiKey = ApiConstants.apiKey;
  static const _maxSendAttempts = 3;
  static const _requestTimeout = Duration(seconds: 25);
  static const _retryBaseDelayMs = 350;
  static const _sensitiveLogKeys = {
    'authorization',
    'access_token',
    'accessToken',
    'auth_token',
    'refresh_token',
    'refreshToken',
    'jwt',
    'new_password',
    'newPassword',
    'otp',
    'password',
    'token',
  };

  static Future<String?> get accessToken async {
    final tokens = await TokenVault.instance.read();
    return tokens?.accessToken;
  }

  static Future<String?> get refreshToken async {
    final tokens = await TokenVault.instance.read();
    return tokens?.refreshToken;
  }

  static Future<String?> get userId async {
    final tokens = await TokenVault.instance.read();
    return tokens?.userId;
  }

  static Future<void> saveTokens(
    String access,
    String? refresh, {
    String? userId,
  }) async {
    final hasRefresh = refresh != null && refresh.isNotEmpty;
    final hasUserId = userId != null && userId.isNotEmpty;

    AuthTokens? currentTokens;
    if (!hasRefresh || !hasUserId) {
      currentTokens = await TokenVault.instance.read();
    }

    final finalRefresh = hasRefresh
        ? refresh
        : (currentTokens?.refreshToken ?? '');
    final finalUserId = hasUserId ? userId : (currentTokens?.userId ?? '');
    final tokens = AuthTokens.fromApi({
      'access_token': access,
      'refresh_token': finalRefresh,
      'user': {'id': finalUserId},
    });
    await TokenVault.instance.save(tokens);
  }

  static Future<void> clearTokens() async {
    await TokenVault.instance.clear();
  }

  static Future<void> clearSessionTokens() async {
    await TokenVault.instance.clear();
  }

  static Future<void> saveUserId(String userId) async {
    await TokenVault.instance.saveUserId(userId);
  }

  static Future<Map<String, String>> _headers({
    bool auth = false,
    String? apiKey,
  }) async {
    final resolvedApiKey = apiKey ?? defaultApiKey;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (resolvedApiKey.isNotEmpty) 'apikey': resolvedApiKey,
    };

    if (auth) {
      final token = await accessToken;
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      } else {
        debugPrint(
          '[ApiService] Authorization requested but accessToken is null or empty!',
        );
      }

      final uid = await userId;
      if (uid != null && uid.isNotEmpty) {
        headers['x-user-id'] = uid;
      }
    }

    return headers;
  }

  static Uri _buildUri(
    String path, {
    Map<String, String>? params,
    String? baseUrl,
  }) {
    final normalizedBase = (baseUrl ?? defaultBaseUrl).replaceAll(
      RegExp(r'/$'),
      '',
    );
    final normalizedPath = path.replaceFirst(RegExp(r'^/'), '');
    final uri = Uri.parse(
      '$normalizedBase/$normalizedPath',
    ).replace(queryParameters: params?.isEmpty ?? true ? null : params);
    Env.requireApiOrigin(uri);
    return uri;
  }

  static bool _shouldAttemptRefresh(String? baseUrl) {
    if (baseUrl == null) return true;
    return baseUrl.replaceAll(RegExp(r'/$'), '') == defaultBaseUrl;
  }

  static bool _isRedirectStatus(int statusCode) =>
      statusCode == 307 || statusCode == 308;

  static Uri? _resolveRedirectUri(Uri currentUri, String? location) {
    if (location == null || location.trim().isEmpty) return null;

    final resolved = currentUri.resolve(location);
    final shouldPreserveHttps =
        currentUri.scheme == 'https' &&
        resolved.scheme == 'http' &&
        resolved.host == currentUri.host;

    if (!shouldPreserveHttps) return resolved;

    return resolved.replace(
      scheme: 'https',
      port: currentUri.hasPort ? currentUri.port : 443,
    );
  }

  static Future<http.Response> _send(
    String method,
    String path, {
    Map<String, String>? params,
    Map<String, dynamic>? body,
    bool auth = false,
    String? baseUrl,
    String? apiKey,
    Duration? timeout,
  }) async {
    if (auth && _shouldAttemptRefresh(baseUrl)) {
      final tokens = await TokenVault.instance.read();
      if (tokens != null && tokens.isExpired) {
        debugPrint(
          '[ApiService] Token is expired, proactively refreshing before $method $path...',
        );
        // Fire-and-forget: don't block the API call waiting for refresh.
        // The server still accepts the token, so proceed immediately.
        unawaited(refreshAccessToken());
      }
    }

    final headers = await _headers(auth: auth, apiKey: apiKey);
    var uri = _buildUri(path, params: params, baseUrl: baseUrl);
    final encodedBody = body == null ? null : jsonEncode(body);
    Object? lastNetworkError;

    for (var attempt = 0; attempt < _maxSendAttempts; attempt++) {
      _logRequest(method, uri, body, attempt: attempt + 1);
      final request = http.Request(method, uri)
        ..followRedirects = false
        ..headers.addAll(headers);

      if (encodedBody != null) {
        request.body = encodedBody;
      }

      final perfId = PerfProbe.httpStart();
      int? perfStatus;
      try {
        final effectiveTimeout = timeout ?? _requestTimeout;
        final sentAt = DateTime.now().toUtc();
        final streamed = await _client.send(request).timeout(effectiveTimeout);
        final response = await http.Response.fromStream(
          streamed,
        ).timeout(effectiveTimeout);
        perfStatus = response.statusCode;
        PerfProbe.httpEnd(
          perfId,
          method: method,
          url: uri.toString(),
          statusCode: perfStatus,
          cacheHit: false,
          source: 'api_service',
        );
        _logResponse(method, uri, response, attempt: attempt + 1);
        final dateHeader = response.headers['date'];
        if (dateHeader != null) {
          TokenVault.updateDrift(
            dateHeader,
            requestSentAt: sentAt,
            responseReceivedAt: DateTime.now().toUtc(),
          );
        }
        final redirectUri = _resolveRedirectUri(
          uri,
          response.headers['location'],
        );

        if (_isRedirectStatus(response.statusCode) && redirectUri != null) {
          Env.requireApiOrigin(redirectUri);
          uri = redirectUri;
          continue;
        }

        return response;
      } on SocketException catch (error) {
        lastNetworkError = error;
        _logError(method, uri, error, attempt: attempt + 1);
      } on TimeoutException catch (error) {
        lastNetworkError = error;
        _logError(method, uri, error, attempt: attempt + 1);
      } on http.ClientException catch (error) {
        lastNetworkError = error;
        _logError(method, uri, error, attempt: attempt + 1);
      } finally {
        PerfProbe.httpEnd(
          perfId,
          method: method,
          url: uri.toString(),
          statusCode: perfStatus,
          cacheHit: false,
          source: 'api_service',
        );
      }

      if (attempt < _maxSendAttempts - 1) {
        final retryDelayMs = _retryBaseDelayMs * (attempt + 1);
        await Future.delayed(Duration(milliseconds: retryDelayMs));
      }
    }

    if (lastNetworkError != null) {
      return _networkFailureResponse(lastNetworkError);
    }

    return http.Response(
      'Redirect loop detected while contacting the server.',
      508,
    );
  }

  static void _logRequest(
    String method,
    Uri uri,
    Map<String, dynamic>? body, {
    required int attempt,
  }) {
    if (!kDebugMode) return;
    _debugLog('[API REQUEST] $method $uri attempt=$attempt');
    if (body != null) {
      _debugLog('Payload: ${jsonEncode(_redactSensitive(body))}');
    }
  }

  static void _logResponse(
    String method,
    Uri uri,
    http.Response response, {
    required int attempt,
  }) {
    if (!kDebugMode) return;
    final label = response.statusCode >= 400 ? 'API ERROR' : 'API RESPONSE';
    _debugLog(
      '[$label] $method $uri attempt=$attempt status=${response.statusCode}',
    );
    if (response.body.trim().isNotEmpty) {
      _debugLog('Body: ${_redactBody(response.body)}');
    }
  }

  static void _logError(
    String method,
    Uri uri,
    Object error, {
    required int attempt,
  }) {
    if (!kDebugMode) return;
    _debugLog('[API ERROR] $method $uri attempt=$attempt error=$error');
  }

  static String _redactBody(String body) {
    try {
      return jsonEncode(_redactSensitive(jsonDecode(body)));
    } catch (_) {
      return body;
    }
  }

  static dynamic _redactSensitive(dynamic value) {
    if (value is Map) {
      return value.map((key, entryValue) {
        final keyText = key.toString();
        if (_sensitiveLogKeys.contains(keyText) ||
            _sensitiveLogKeys.contains(keyText.toLowerCase())) {
          return MapEntry(key, '***');
        }
        return MapEntry(key, _redactSensitive(entryValue));
      });
    }

    if (value is List) {
      return value.map(_redactSensitive).toList();
    }

    return value;
  }

  static void _debugLog(String message) {
    if (message.length <= 800) {
      debugPrint(message);
      return;
    }

    var start = 0;
    while (start < message.length) {
      var end = start + 800;
      if (end >= message.length) {
        end = message.length;
      } else {
        final codeUnit = message.codeUnitAt(end - 1);
        if (codeUnit >= 0xD800 && codeUnit <= 0xDBFF) {
          end--;
        }
      }
      debugPrint(message.substring(start, end));
      start = end;
    }
  }

  static http.Response _networkFailureResponse(Object error) {
    final message = _formatNetworkError(error);
    return http.Response(
      jsonEncode({'error': message, 'detail': message}),
      503,
      headers: {'content-type': 'application/json'},
    );
  }

  static String _formatNetworkError(Object error) {
    if (error is TimeoutException) {
      return 'Request timed out while contacting the server. Please try again.';
    }

    if (error is SocketException) {
      return 'Unable to reach the server. Please check your internet connection and try again.';
    }

    if (error is http.ClientException) {
      final details = error.message.trim();
      if (details.isEmpty) {
        return 'Network error while contacting the server. Please try again.';
      }

      return 'Network error while contacting the server: $details';
    }

    return 'Network error while contacting the server. Please try again.';
  }

  static Future<ApiResponse> get(
    String path, {
    bool auth = false,
    Map<String, String>? params,
    String? baseUrl,
    String? apiKey,
    Duration? timeout,
  }) async {
    final response = await _send(
      'GET',
      path,
      auth: auth,
      params: params,
      baseUrl: baseUrl,
      apiKey: apiKey,
      timeout: timeout,
    );
    return _handle(response);
  }

  static Future<ApiResponse> post(
    String path, {
    Map<String, dynamic>? body,
    bool auth = false,
    String? baseUrl,
    String? apiKey,
    Duration? timeout,
  }) async {
    final response = await _send(
      'POST',
      path,
      auth: auth,
      baseUrl: baseUrl,
      apiKey: apiKey,
      body: body,
    );
    return _handle(response);
  }

  static Future<ApiResponse> put(
    String path, {
    Map<String, dynamic>? body,
    bool auth = false,
    String? baseUrl,
    String? apiKey,
    Duration? timeout,
  }) async {
    final response = await _send(
      'PUT',
      path,
      auth: auth,
      baseUrl: baseUrl,
      apiKey: apiKey,
      body: body,
    );
    return _handle(response);
  }

  static Future<ApiResponse> patch(
    String path, {
    Map<String, dynamic>? body,
    bool auth = false,
    String? baseUrl,
    String? apiKey,
    Duration? timeout,
  }) async {
    final response = await _send(
      'PATCH',
      path,
      auth: auth,
      baseUrl: baseUrl,
      apiKey: apiKey,
      body: body,
    );
    return _handle(response);
  }

  static Future<ApiResponse> delete(
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    String? baseUrl,
    String? apiKey,
  }) async {
    final response = await _send(
      'DELETE',
      path,
      auth: auth,
      baseUrl: baseUrl,
      apiKey: apiKey,
      body: body,
    );
    return _handle(response);
  }

  static ApiResponse _handle(http.Response response) {
    final body = _decodeBody(response.body);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return ApiResponse(success: true, data: body);
    }

    return ApiResponse(
      success: false,
      data: body,
      error: _extractError(body, response.body, response.statusCode),
      statusCode: response.statusCode,
    );
  }

  static dynamic _decodeBody(String body) {
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return body;
    }
  }

  static String _extractError(dynamic body, String rawBody, int statusCode) {
    if (body is Map<String, dynamic>) {
      final detail = body['detail'];
      if (detail is String && detail.isNotEmpty) return detail;
      if (detail is List && detail.isNotEmpty) {
        return detail.map((e) {
          if (e is Map && e['msg'] != null) return e['msg'].toString();
          return e.toString();
        }).join(', ');
      }

      final errors = body['errors'];
      if (errors is List && errors.isNotEmpty) {
        return errors.map((item) => item.toString()).join(', ');
      }

      final error = body['error'];
      if (error is String && error.isNotEmpty) return error;
      if (error is Map<String, dynamic>) {
        final nestedMessage = error['message'];
        if (nestedMessage is String && nestedMessage.isNotEmpty) {
          return nestedMessage;
        }

        final nestedDetail = error['detail'];
        if (nestedDetail is String && nestedDetail.isNotEmpty) {
          return nestedDetail;
        }
      }

      final message = body['message'];
      if (message is String && message.isNotEmpty) return message;
    }

    if (rawBody.trim().isNotEmpty) return rawBody;

    switch (statusCode) {
      case 400:
        return 'The request was invalid.';
      case 401:
        return 'Your session has expired. Please log in again.';
      case 403:
        return 'You do not have permission to perform this action.';
      case 404:
        return 'The requested resource was not found.';
      case 409:
        return 'This item already exists or conflicts with existing data.';
      case 422:
        return 'The submitted data was invalid.';
      case 503:
        return 'Unable to reach the server right now. Please try again.';
      default:
        if (statusCode >= 500) {
          return 'The server failed to process the request.';
        }
        return 'Request failed ($statusCode)';
    }
  }

  static Completer<bool>? _refreshGuard;

  static Future<bool> refreshAccessToken() async {
    // Coalesce concurrent refresh calls so only one network round-trip runs.
    if (_refreshGuard != null) {
      return _refreshGuard!.future;
    }
    final completer = Completer<bool>();
    _refreshGuard = completer;
    try {
      final tokens = await TokenVault.instance.refreshTokens();
      final success = tokens != null;
      completer.complete(success);
      return success;
    } catch (e) {
      completer.complete(false);
      return false;
    } finally {
      _refreshGuard = null;
    }
  }

  static final StreamController<void> _sessionExpiredController =
      StreamController<void>.broadcast();
  static Stream<void> get onSessionExpired => _sessionExpiredController.stream;

  static Future<ApiResponse> _handleAuthRetry(
    ApiResponse response,
    Future<ApiResponse> Function() retry,
    String? baseUrl,
  ) async {
    if (response.statusCode != 401 || !_shouldAttemptRefresh(baseUrl)) {
      return response;
    }

    final refreshed = await refreshAccessToken();
    if (refreshed) {
      return retry();
    }

    // Only force logout if the refresh token has actually been cleared/invalidated.
    // If the token is still in the vault, the failure was likely a network exception.
    final tokens = await TokenVault.instance.read();
    if (tokens == null || tokens.refreshToken.isEmpty) {
      _sessionExpiredController.add(null);
    }

    return ApiResponse(
      success: false,
      data: response.data,
      error: 'Your session has expired. Please log in again.',
      statusCode: 401,
    );
  }

  static Future<ApiResponse> authGet(
    String path, {
    Map<String, String>? params,
    String? baseUrl,
    String? apiKey,
    Duration? timeout,
  }) async {
    var res = await get(
      path,
      auth: true,
      params: params,
      baseUrl: baseUrl,
      apiKey: apiKey,
      timeout: timeout,
    );
    res = await _handleAuthRetry(
      res,
      () => get(
        path,
        auth: true,
        params: params,
        baseUrl: baseUrl,
        apiKey: apiKey,
        timeout: timeout,
      ),
      baseUrl,
    );
    return res;
  }

  static Future<ApiResponse> authPost(
    String path, {
    Map<String, dynamic>? body,
    String? baseUrl,
    String? apiKey,
  }) async {
    var res = await post(
      path,
      body: body,
      auth: true,
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
    res = await _handleAuthRetry(
      res,
      () =>
          post(path, body: body, auth: true, baseUrl: baseUrl, apiKey: apiKey),
      baseUrl,
    );
    return res;
  }

  static Future<ApiResponse> authPut(
    String path, {
    Map<String, dynamic>? body,
    String? baseUrl,
    String? apiKey,
  }) async {
    var res = await put(
      path,
      body: body,
      auth: true,
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
    res = await _handleAuthRetry(
      res,
      () => put(path, body: body, auth: true, baseUrl: baseUrl, apiKey: apiKey),
      baseUrl,
    );
    return res;
  }

  static Future<ApiResponse> authPatch(
    String path, {
    Map<String, dynamic>? body,
    String? baseUrl,
    String? apiKey,
  }) async {
    var res = await patch(
      path,
      body: body,
      auth: true,
      baseUrl: baseUrl,
      apiKey: apiKey,
    );
    res = await _handleAuthRetry(
      res,
      () =>
          patch(path, body: body, auth: true, baseUrl: baseUrl, apiKey: apiKey),
      baseUrl,
    );
    return res;
  }

  static Future<ApiResponse> authDelete(
    String path, {
    Map<String, dynamic>? body,
    String? baseUrl,
    String? apiKey,
  }) async {
    var res = await delete(path, body: body, baseUrl: baseUrl, apiKey: apiKey);
    res = await _handleAuthRetry(
      res,
      () => delete(path, body: body, baseUrl: baseUrl, apiKey: apiKey),
      baseUrl,
    );
    return res;
  }
}

class ApiResponse {
  final bool success;
  final dynamic data;
  final String? error;
  final int? statusCode;

  ApiResponse({required this.success, this.data, this.error, this.statusCode});
}
