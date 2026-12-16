import 'dart:io';

import 'package:health_tribe_app/core/constants/api_endpoints.dart';

import '../storage/token_vault.dart';

class AuthenticatedMediaRequest {
  final String url;
  final Map<String, String>? headers;

  const AuthenticatedMediaRequest({
    required this.url,
    this.headers,
  });
}

class _CachedRedirectEntry {
  final String url;
  final DateTime expiresAt;

  const _CachedRedirectEntry({
    required this.url,
    required this.expiresAt,
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

final HttpClient _mediaClient = HttpClient()
  ..connectionTimeout = const Duration(seconds: 10)
  ..idleTimeout = const Duration(seconds: 30);

final Map<String, _CachedRedirectEntry> _resolvedMediaCache = {};

const int _maxResolvedMediaCacheEntries = 200;
const Duration _redirectCacheTtl = Duration(minutes: 5);

/// Returns true when [url] targets the configured HealthTribe API origin
/// (supporting both HTTPS in production and HTTP in local/LAN development).
bool isProtectedApiMediaUrl(String url) {
  final normalized = ApiConstants.normalizeMediaUrl(url);
  if (normalized.isEmpty) return false;

  final source = Uri.tryParse(normalized);
  final api = Uri.tryParse(ApiConstants.apiBaseUrl);
  if (source == null || api == null) return false;

  if (!source.hasScheme || (source.scheme != 'http' && source.scheme != 'https')) {
    return false;
  }

  final sourcePort = source.hasPort
      ? source.port
      : (source.scheme == 'https' ? 443 : 80);
  final apiPort = api.hasPort
      ? api.port
      : (api.scheme == 'https' ? 443 : 80);

  return source.scheme == api.scheme &&
      source.host == api.host &&
      sourcePort == apiPort &&
      source.path.startsWith('/api/');
}

Future<AuthTokens?> _getValidTokens({bool forceRefresh = false}) async {
  var tokens = await TokenVault.instance.read();
  if (tokens == null || tokens.accessToken.isEmpty) {
    return null;
  }

  if (forceRefresh || tokens.isExpired) {
    final refreshed = await TokenVault.instance.refreshTokens();
    if (refreshed != null && refreshed.accessToken.isNotEmpty) {
      tokens = refreshed;
    }
  }

  return tokens;
}

Future<AuthenticatedMediaRequest> resolveAuthenticatedMediaRequest(
  String url,
) async {
  final normalized = ApiConstants.normalizeMediaUrl(url);
  if (normalized.isEmpty || !normalized.startsWith('http')) {
    return AuthenticatedMediaRequest(url: normalized.isEmpty ? url : normalized);
  }

  if (!isProtectedApiMediaUrl(normalized)) {
    return AuthenticatedMediaRequest(url: normalized);
  }

  final cached = _resolvedMediaCache[normalized];
  if (cached != null && !cached.isExpired && cached.url.isNotEmpty) {
    return AuthenticatedMediaRequest(url: cached.url);
  }
  if (cached != null && cached.isExpired) {
    _resolvedMediaCache.remove(normalized);
  }

  var tokens = await _getValidTokens();
  if (tokens == null || tokens.accessToken.isEmpty) {
    return const AuthenticatedMediaRequest(url: '');
  }

  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      final sourceUri = Uri.parse(normalized);
      final request = await _mediaClient.getUrl(sourceUri);
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${tokens!.accessToken}',
      );

      final response = await request.close();
      try {
        if (response.statusCode == HttpStatus.unauthorized && attempt == 0) {
          final refreshed = await _getValidTokens(forceRefresh: true);
          if (refreshed != null && refreshed.accessToken.isNotEmpty) {
            tokens = refreshed;
            continue;
          }
        }

        if (response.statusCode >= 300 && response.statusCode < 400) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location != null && location.isNotEmpty) {
            final resolvedLocation = ApiConstants.normalizeMediaUrl(
              sourceUri.resolve(location).toString(),
            );
            final needsAuth = isProtectedApiMediaUrl(resolvedLocation);
            if (!needsAuth) {
              _cacheResolvedMediaUrl(normalized, resolvedLocation);
            }
            return AuthenticatedMediaRequest(
              url: resolvedLocation,
              headers: needsAuth
                  ? {HttpHeaders.authorizationHeader: 'Bearer ${tokens.accessToken}'}
                  : null,
            );
          }
        }

        if (response.statusCode >= 400) {
          return const AuthenticatedMediaRequest(url: '');
        }

        // Backend served the asset directly (e.g. 200 OK) instead of redirecting:
        // pass the Bearer token to the image/video loader for this API origin.
        return AuthenticatedMediaRequest(
          url: normalized,
          headers: {
            HttpHeaders.authorizationHeader: 'Bearer ${tokens.accessToken}',
          },
        );
      } finally {
        await response.drain<void>();
      }
    } catch (_) {
      return AuthenticatedMediaRequest(
        url: normalized,
        headers: {
          HttpHeaders.authorizationHeader: 'Bearer ${tokens!.accessToken}',
        },
      );
    }
  }

  return AuthenticatedMediaRequest(url: normalized);
}

Future<String> resolveAuthenticatedMediaUrl(String url) async {
  final resolved = await resolveAuthenticatedMediaRequest(url);
  return resolved.url;
}

void _cacheResolvedMediaUrl(String originalUrl, String resolvedUrl) {
  if (_resolvedMediaCache.length >= _maxResolvedMediaCacheEntries) {
    _resolvedMediaCache.remove(_resolvedMediaCache.keys.first);
  }

  _resolvedMediaCache[originalUrl] = _CachedRedirectEntry(
    url: resolvedUrl,
    expiresAt: DateTime.now().add(_redirectCacheTtl),
  );
}

void clearAuthenticatedMediaCache() {
  _resolvedMediaCache.clear();
}
