import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'api_environment_interceptor.dart';

/// A custom Dio HTTP Client configured with base options, automatic token authorization,
/// and an account-isolated Hive response cache interceptor.
class DioClient {
  DioClient._();
  static final DioClient instance = DioClient._();

  late final Dio dio;
  static const String _cacheBoxName = 'api_http_cache';
  static const String _cacheKeyVersion = 'v2';
  static const String _extraSessionEpoch = '_ht_session_epoch';
  static const String _extraResolvedCacheKey = '_ht_resolved_cache_key';
  static const String _extraCacheEligible = '_ht_cache_eligible';

  int _sessionEpoch = 0;
  String? _activeAccountId;
  Future<String?> Function()? _accountIdResolverOverride;
  @visibleForTesting
  Future<AuthTokens?> Function()? refreshTokensForTesting;

  int get sessionEpoch => _sessionEpoch;
  String? get activeAccountId => _activeAccountId;

  /// Updates the active authenticated session without invalidating same-account
  /// token refreshes. Increments [_sessionEpoch] on any account transition.
  void setAuthSession({String? accountId}) {
    final normalized = accountId?.trim();
    final nextAccount =
        (normalized != null && normalized.isNotEmpty) ? normalized : null;
    if (_activeAccountId != nextAccount) {
      _sessionEpoch++;
      _activeAccountId = nextAccount;
    }
  }

  /// Clears the active authenticated session, increments [_sessionEpoch] to
  /// invalidate in-flight writes, and clears the HTTP cache box.
  Future<void> clearAuthSession({bool clearCache = true}) async {
    _sessionEpoch++;
    _activeAccountId = null;
    if (clearCache) {
      await this.clearCache();
    }
  }

  @visibleForTesting
  void setAccountIdResolverForTesting(Future<String?> Function()? resolver) {
    _accountIdResolverOverride = resolver;
  }

  Future<String?> _resolveAccountId() async {
    if (_accountIdResolverOverride != null) {
      final id = await _accountIdResolverOverride!();
      return (id != null && id.trim().isNotEmpty) ? id.trim() : null;
    }
    if (_activeAccountId != null && _activeAccountId!.isNotEmpty) {
      return _activeAccountId;
    }
    try {
      final tokens = await TokenVault.instance.read();
      final uid = tokens?.userId.trim();
      if (uid != null && uid.isNotEmpty) {
        _activeAccountId = uid;
        return uid;
      }
    } catch (_) {}
    return null;
  }

  String _hashAccountScope(String accountId) {
    final digest = sha256.convert(utf8.encode(accountId)).toString();
    return 'acct:${digest.substring(0, 24)}';
  }

  /// Resolves a scoped cache key or returns `null` when caching is unsafe
  /// (e.g. unresolved authenticated identity or explicitly sensitive request).
  Future<String?> _buildScopedCacheKey(RequestOptions options) async {
    if (options.extra['sensitive'] == true ||
        options.extra['cachePolicy'] == 'never') {
      return null;
    }

    final cacheScope = options.extra['cacheScope']?.toString();
    final isPublic = cacheScope == 'public';
    final hasAuthHeader = options.headers.containsKey('Authorization') &&
        (options.headers['Authorization']?.toString().trim().isNotEmpty ?? false);
    final requiresAuth = options.extra['requiresAuth'] == true || hasAuthHeader;

    final String scopeSegment;
    if (isPublic) {
      scopeSegment = 'public';
    } else {
      final accountId = await _resolveAccountId();
      if (accountId != null) {
        scopeSegment = _hashAccountScope(accountId);
      } else if (requiresAuth) {
        // Authenticated identity is unresolved -> never read/write persistent cache.
        return null;
      } else {
        scopeSegment = 'anon';
      }
    }

    final accept = options.headers['Accept']?.toString() ?? '';
    final lang = options.headers['Accept-Language']?.toString() ?? '';
    return '$_cacheKeyVersion:$scopeSegment:${options.uri}|a:$accept|l:$lang';
  }

  static _CacheControlDirectives _parseCacheControl(Headers headers) {
    final rawValues = headers['cache-control'] ?? headers['Cache-Control'];
    if (rawValues == null || rawValues.isEmpty) {
      return const _CacheControlDirectives();
    }
    final combined = rawValues.join(',').toLowerCase();
    final noStore = combined.contains('no-store');
    final noCache = combined.contains('no-cache');
    Duration? maxAge;
    final match = RegExp(r'max-age\s*=\s*(\d+)').firstMatch(combined);
    if (match != null) {
      final seconds = int.tryParse(match.group(1)!);
      if (seconds != null) {
        maxAge = Duration(seconds: seconds);
      }
    }
    return _CacheControlDirectives(
      noStore: noStore,
      noCache: noCache,
      maxAge: maxAge,
    );
  }

  /// Initializes the Dio instance with timeouts, auth token injection, and caching interceptor.
  void init() {
    dio = Dio(
      BaseOptions(
        baseUrl: Env.apiBaseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );

    dio.interceptors.add(ApiEnvironmentInterceptor());
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.extra['_ht_perf_id'] = PerfProbe.httpStart();
          final isRetried = options.extra['retried'] == true;
          final int requestEpoch;
          if (isRetried && options.extra[_extraSessionEpoch] is int) {
            requestEpoch = options.extra[_extraSessionEpoch] as int;
            if (requestEpoch != _sessionEpoch) {
              return handler.reject(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason: 'Session changed before retry',
                ),
              );
            }
          } else {
            requestEpoch = _sessionEpoch;
            options.extra[_extraSessionEpoch] = requestEpoch;
          }

          // Auto-inject Auth Token if available and not already provided
          if (!options.headers.containsKey('Authorization')) {
            try {
              var tokens = await TokenVault.instance.read();
              if (tokens != null) {
                if (tokens.isExpired) {
                  tokens = await (refreshTokensForTesting != null
                      ? refreshTokensForTesting!()
                      : TokenVault.instance.refreshTokens());
                }
                if (requestEpoch == _sessionEpoch &&
                    tokens != null &&
                    tokens.accessToken.isNotEmpty) {
                  options.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
                  if (tokens.userId.isNotEmpty) {
                    _activeAccountId ??= tokens.userId;
                  }
                }
              }
            } catch (e) {
              debugPrint('[DioClient] Failed to read token vault: $e');
            }
          }

          if (requestEpoch != _sessionEpoch) {
            options.extra[_extraCacheEligible] = false;
            return handler.reject(
              DioException.requestCancelled(
                requestOptions: options,
                reason: 'Session changed while preparing request',
              ),
            );
          }

          final isGet = options.method.toUpperCase() == 'GET';
          final useCache = options.extra['useCache'] == true;
          final cacheKey = isGet && useCache
              ? await _buildScopedCacheKey(options)
              : null;

          options.extra[_extraResolvedCacheKey] = cacheKey;
          options.extra[_extraCacheEligible] = cacheKey != null;

          // If request is GET, useCache is enabled, and a safe scoped key exists, check Hive cache
          if (cacheKey != null) {
            final cachedData = await HiveService.instance.getValidCache(_cacheBoxName, cacheKey);
            if (cachedData != null && requestEpoch == _sessionEpoch) {
              debugPrint('[DioClient] ⚡ Instant Cache Hit for: ${options.uri}');
              PerfProbe.httpEnd(
                options.extra['_ht_perf_id'] as int? ?? 0,
                method: options.method,
                url: options.uri.toString(),
                statusCode: 200,
                cacheHit: true,
                source: 'dio_cache',
              );
              return handler.resolve(
                Response(
                  requestOptions: options,
                  data: cachedData,
                  statusCode: 200,
                  statusMessage: 'OK (Cached)',
                ),
              );
            }
          }
          options.extra['_ht_request_sent_at'] = DateTime.now().toUtc();
          return handler.next(options);
        },
        onResponse: (response, handler) async {
          PerfProbe.httpEnd(
            response.requestOptions.extra['_ht_perf_id'] as int? ?? 0,
            method: response.requestOptions.method,
            url: response.requestOptions.uri.toString(),
            statusCode: response.statusCode,
            cacheHit: false,
            source: 'dio',
          );
          final reqEpoch = response.requestOptions.extra[_extraSessionEpoch] as int?;
          if (reqEpoch != null && reqEpoch != _sessionEpoch) {
            // Session changed while request was in flight; never persist stale data.
            return handler.next(response);
          }

          final dateHeader = response.headers.value('date');
          if (dateHeader != null) {
            final sentAt =
                response.requestOptions.extra['_ht_request_sent_at']
                    as DateTime?;
            TokenVault.updateDrift(
              dateHeader,
              requestSentAt: sentAt,
              responseReceivedAt: DateTime.now().toUtc(),
            );
          }

          final cc = _parseCacheControl(response.headers);
          final isCacheEligible =
              response.requestOptions.extra[_extraCacheEligible] == true;
          final cacheKey =
              response.requestOptions.extra[_extraResolvedCacheKey] as String?;

          if (response.requestOptions.method.toUpperCase() == 'GET' &&
              response.requestOptions.extra['useCache'] == true &&
              isCacheEligible &&
              cacheKey != null &&
              !cc.noStore &&
              !cc.noCache &&
              (cc.maxAge == null || cc.maxAge! > Duration.zero) &&
              response.statusCode == 200 &&
              response.data != null) {
            var ttl = response.requestOptions.extra['cacheTtl'] as Duration? ??
                const Duration(hours: 1);
            if (cc.maxAge != null && cc.maxAge! < ttl) {
              ttl = cc.maxAge!;
            }
            if (reqEpoch == _sessionEpoch) {
              await HiveService.instance.putCache(
                _cacheBoxName,
                cacheKey,
                response.data,
                ttl: ttl,
              );
              debugPrint('[DioClient] 💾 Saved response to Hive cache for: ${response.requestOptions.uri}');
            }
          }
          return handler.next(response);
        },
        onError: (DioException error, handler) async {
          final reqEpoch = error.requestOptions.extra[_extraSessionEpoch] as int?;
          final is401 = error.response?.statusCode == 401;
          final retried = error.requestOptions.extra['retried'] == true;

          if (is401 && !retried && reqEpoch == _sessionEpoch) {
            final capturedAccount = _activeAccountId;
            final tokens = await (refreshTokensForTesting != null
                ? refreshTokensForTesting!()
                : TokenVault.instance.refreshTokens());
            final accountMatches = capturedAccount == null ||
                (tokens != null && tokens.userId == capturedAccount);
            if (tokens != null && reqEpoch == _sessionEpoch && accountMatches) {
              final o = error.requestOptions
                ..extra['retried'] = true
                ..extra[_extraSessionEpoch] = reqEpoch
                ..headers['Authorization'] = 'Bearer ${tokens.accessToken}';
              try {
                final res = await dio.fetch(o);
                return handler.resolve(res);
              } on DioException catch (dioErr) {
                return handler.next(dioErr);
              }
            }
          }

          // Only serve offline fallback when caching was explicitly enabled, scoped,
          // and belongs to the current session epoch.
          if (error.requestOptions.method.toUpperCase() == 'GET' &&
              error.requestOptions.extra['useCache'] == true &&
              error.requestOptions.extra[_extraCacheEligible] == true &&
              reqEpoch == _sessionEpoch) {
            final cacheKey =
                error.requestOptions.extra[_extraResolvedCacheKey] as String?;
            if (cacheKey != null) {
              final Map? rawCache =
                  await HiveService.instance.get<Map>(_cacheBoxName, cacheKey);
              if (rawCache != null &&
                  rawCache['data'] != null &&
                  reqEpoch == _sessionEpoch) {
                debugPrint('[DioClient] 🌐 Network error! Falling back to offline cached payload for: ${error.requestOptions.uri}');
                PerfProbe.httpEnd(
                  error.requestOptions.extra['_ht_perf_id'] as int? ?? 0,
                  method: error.requestOptions.method,
                  url: error.requestOptions.uri.toString(),
                  statusCode: 200,
                  cacheHit: true,
                  source: 'dio_offline_cache',
                );
                return handler.resolve(
                  Response(
                    requestOptions: error.requestOptions,
                    data: rawCache['data'],
                    statusCode: 200,
                    statusMessage: 'OK (Offline Cache Fallback)',
                  ),
                );
              }
            }
          }
          PerfProbe.httpEnd(
            error.requestOptions.extra['_ht_perf_id'] as int? ?? 0,
            method: error.requestOptions.method,
            url: error.requestOptions.uri.toString(),
            statusCode: error.response?.statusCode,
            cacheHit: false,
            source: 'dio_error',
          );
          return handler.next(error);
        },
      ),
    );
  }

  /// Helper GET method with caching support.
  Future<Response> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    bool useCache = true,
    Duration cacheTtl = const Duration(hours: 1),
  }) async {
    final opts = options ?? Options();
    opts.extra = {
      ...opts.extra ?? {},
      'useCache': useCache,
      'cacheTtl': cacheTtl,
    };
    return await dio.get(path, queryParameters: queryParameters, options: opts);
  }

  /// Clears all cached HTTP responses from Hive.
  Future<void> clearCache() async {
    await HiveService.instance.clear(_cacheBoxName);
    debugPrint('[DioClient] API Cache cleared.');
  }

  /// Removes a specific cached endpoint for the current scope.
  Future<void> invalidateCache(String path) async {
    final uri = Uri.parse(path.startsWith('http') ? path : '${Env.apiBaseUrl}$path');
    await HiveService.instance.delete(_cacheBoxName, uri.toString());
    final accountId = await _resolveAccountId();
    if (accountId != null) {
      final scope = _hashAccountScope(accountId);
      await HiveService.instance.delete(
        _cacheBoxName,
        '$_cacheKeyVersion:$scope:$uri|a:application/json|l:',
      );
    }
    debugPrint('[DioClient] Invalidated cache for: $uri');
  }
}

class _CacheControlDirectives {
  final bool noStore;
  final bool noCache;
  final Duration? maxAge;

  const _CacheControlDirectives({
    this.noStore = false,
    this.noCache = false,
    this.maxAge,
  });
}

