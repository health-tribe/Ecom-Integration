import 'dart:convert';
import 'dart:math';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import '../config/env.dart';
import '../utils/perf_probe.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import 'secure_store.dart';

class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final String userId;
  final DateTime expiresAt; // always UTC

  /// Treat as expired 2 minutes early so a request never dies mid-flight and to handle app resume refresh proactively.
  bool get isExpired => DateTime.now()
      .toUtc()
      .add(TokenVault.drift)
      .isAfter(expiresAt.subtract(const Duration(minutes: 2)));

  Duration get timeToExpiry =>
      expiresAt.difference(DateTime.now().toUtc().add(TokenVault.drift));

  factory AuthTokens.fromApi(
    Map<String, dynamic> json, {
    String? fallbackRefreshToken,
  }) {
    final payload = (json['session'] is Map)
        ? Map<String, dynamic>.from(json['session'] as Map)
        : (json['data'] is Map)
        ? Map<String, dynamic>.from(json['data'] as Map)
        : json;

    final access =
        payload['access_token']?.toString() ??
        json['access_token']?.toString() ??
        '';

    DateTime exp;
    String userId;
    try {
      exp = JwtDecoder.getExpirationDate(access).toUtc();
    } catch (_) {
      exp = DateTime.now().toUtc().add(const Duration(days: 30));
    }

    try {
      final userObj =
          payload['user'] ??
          (json['data'] is Map ? (json['data'] as Map)['user'] : null) ??
          json['user'];
      if (userObj is Map) {
        userId = userObj['id']?.toString() ?? '';
      } else {
        userId =
            (access.isNotEmpty
                ? JwtDecoder.decode(access)['sub']?.toString()
                : null) ??
            '';
      }
    } catch (_) {
      userId = '';
    }

    final rawRefresh =
        payload['refresh_token']?.toString() ??
        json['refresh_token']?.toString() ??
        '';
    final refreshToken = rawRefresh.isNotEmpty
        ? rawRefresh
        : (fallbackRefreshToken ?? '');

    return AuthTokens(
      accessToken: access,
      refreshToken: refreshToken,
      userId: userId,
      expiresAt: exp,
    );
  }
}

class TokenVault {
  TokenVault(this._store);
  final SecureStore _store;

  /// Global static singleton instance for static context access.
  static final TokenVault instance = TokenVault(SecureStore.instance);

  static const kAccess = 'ht.access_token';
  static const kRefresh = 'ht.refresh_token';
  static const kUserId = 'ht.user_id';
  static const kExpires = 'ht.expires_at';
  static const kAuthBundle = 'ht.auth_bundle';
  static const kBiometric = 'ht.biometric_enabled';
  static const kDeviceId = 'ht.device_id';
  static const kEncryptionKey = 'ht.encryption_key';

  static Duration _drift = Duration.zero;
  static Duration? _bestRtt;
  static bool _hasDriftSample = false;
  static const Duration _driftJumpThreshold = Duration(seconds: 5);
  static Duration get drift => _drift;

  @visibleForTesting
  static void resetDriftForTesting() {
    _drift = Duration.zero;
    _bestRtt = null;
    _hasDriftSample = false;
  }

  static void updateDrift(
    String? dateHeader, {
    DateTime? requestSentAt,
    DateTime? responseReceivedAt,
  }) {
    if (dateHeader == null) return;
    try {
      final serverTime = HttpDate.parse(dateHeader).toUtc();
      final receivedAt = (responseReceivedAt ?? DateTime.now()).toUtc();
      final sentAt = requestSentAt?.toUtc();

      final Duration? rtt;
      final DateTime referenceTime;
      if (sentAt != null && !receivedAt.isBefore(sentAt)) {
        rtt = receivedAt.difference(sentAt);
        referenceTime = sentAt.add(
          Duration(microseconds: rtt.inMicroseconds ~/ 2),
        );
      } else {
        rtt = null;
        referenceTime = receivedAt;
      }

      final newDrift = serverTime.difference(referenceTime);
      if (_hasDriftSample) {
        final delta = (newDrift - _drift).abs();
        final isLowerRtt =
            rtt != null && (_bestRtt == null || rtt < _bestRtt!);
        if (delta < _driftJumpThreshold && !isLowerRtt) {
          return;
        }
      }

      _drift = newDrift;
      _hasDriftSample = true;
      if (rtt != null && (_bestRtt == null || rtt < _bestRtt!)) {
        _bestRtt = rtt;
      }

      if (kDebugMode) {
        debugPrint(
          '[TokenVault] Clock drift updated: '
          '${_drift.inMilliseconds}ms'
          '${rtt != null ? ' (rtt: ${rtt.inMilliseconds}ms)' : ''}',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[TokenVault] Failed to parse date header: $e');
      }
    }
  }

  AuthTokens? _cache; // avoids Keychain hit on every request
  Future<AuthTokens?>? _inFlightRead;
  int _sessionEpoch = 0;
  int _lastRejectedEpoch = -1;
  static Completer<AuthTokens?>? _refreshInFlight;
  static DateTime? _lastRefreshFailure;

  int get sessionEpoch => _sessionEpoch;

  bool consumeRejectedEpoch(int epoch) {
    if (_lastRejectedEpoch == epoch) {
      _lastRejectedEpoch = -1;
      return true;
    }
    return false;
  }

  void invalidateSessionEpoch() {
    _sessionEpoch++;
    _inFlightRead = null;
  }

  Future<AuthTokens?> refreshTokens({Dio? dio}) async {
    if (_refreshInFlight != null) {
      return _refreshInFlight!.future;
    }

    final completer = Completer<AuthTokens?>();
    _refreshInFlight = completer;

    try {
      if (_lastRefreshFailure != null &&
          DateTime.now().difference(_lastRefreshFailure!) <
              const Duration(seconds: 30)) {
        debugPrint(
          '[TokenVault] Skipping refresh ? cooldown active '
          '(failed ${DateTime.now().difference(_lastRefreshFailure!).inSeconds}s ago)',
        );
        completer.complete(null);
        return null;
      }

      final startEpoch = _sessionEpoch;
      final current = await read();
      if (current == null ||
          current.refreshToken.isEmpty ||
          _sessionEpoch != startEpoch) {
        completer.complete(null);
        return null;
      }
      final startUserId = current.userId;

      final client = dio ?? Dio(BaseOptions(validateStatus: (_) => true));

      Response? res;
      final perfId = PerfProbe.httpStart();
      try {
        res = await client.post(
          '${Env.apiBaseUrl}/api/auth/refresh',
          data: {'refresh_token': current.refreshToken},
          options: Options(
            extra: {'skipAuth': true},
            headers: {'Content-Type': 'application/json'},
          ),
        );
      } catch (e) {
        debugPrint('[TokenVault] /api/auth/refresh request error: $e');
      } finally {
        PerfProbe.httpEnd(
          perfId,
          method: 'POST',
          url: '${Env.apiBaseUrl}/api/auth/refresh',
          statusCode: res?.statusCode,
          cacheHit: false,
          source: 'token_vault',
        );
      }

      if (res != null && (res.statusCode == 401 || res.statusCode == 403)) {
        if (_sessionEpoch != startEpoch) {
          completer.complete(null);
          return null;
        }
        debugPrint(
          '[TokenVault] Refresh token rejected by HealthTribe backend',
        );
        _lastRejectedEpoch = startEpoch;
        await clear();
        completer.complete(null);
        return null;
      }

      if (res != null && (res.statusCode ?? 0) == 200 && res.data != null) {
        final dateHeader = res.headers.value('date');
        if (dateHeader != null) {
          updateDrift(dateHeader);
        }

        final body = res.data;
        if (body is Map) {
          final rawMap = Map<String, dynamic>.from(body);
          Map<String, dynamic> dataMap = rawMap;

          if (rawMap.containsKey('success') && rawMap['data'] is Map) {
            dataMap = Map<String, dynamic>.from(rawMap['data'] as Map);
          }

          final tokens = AuthTokens.fromApi(
            dataMap,
            fallbackRefreshToken: current.refreshToken,
          );

          if (_sessionEpoch != startEpoch) {
            completer.complete(null);
            return null;
          }

          if (tokens.accessToken.isNotEmpty) {
            await save(tokens);
            completer.complete(tokens);
            return tokens;
          }
        }
      }

      if (_sessionEpoch != startEpoch) {
        completer.complete(null);
        return null;
      }

      // Preserve the existing session on transient network/server failures.
      _lastRefreshFailure = DateTime.now();
      debugPrint(
        '[TokenVault] Backend refresh failed transiently ? '
        'cooldown activated for 30s',
      );

      // Avoid repeatedly attempting refresh on every API call while offline.
      if (_sessionEpoch == startEpoch &&
          _cache != null &&
          _cache!.userId == startUserId) {
        _cache = AuthTokens(
          accessToken: _cache!.accessToken,
          refreshToken: _cache!.refreshToken,
          userId: _cache!.userId,
          expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 5)),
        );
      }

      completer.complete(null);
      return null;
    } catch (e) {
      debugPrint('[TokenVault] Refresh failure: $e');
      completer.complete(null);
      return null;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<void> save(AuthTokens t) async {
    if (_cache?.userId != t.userId) {
      _sessionEpoch++;
    }
    final writeEpoch = _sessionEpoch;
    _cache = t;

    final payload = jsonEncode({
      'access_token': t.accessToken,
      'refresh_token': t.refreshToken,
      'user_id': t.userId,
      'expires_at': t.expiresAt.toIso8601String(),
    });

    await _store.write(kAuthBundle, payload);
    if (_sessionEpoch != writeEpoch) {
      if (_cache == t) {
        _cache = null;
      }
      await _store.delete(kAuthBundle);
      return;
    }

    _lastRefreshFailure = null;
    _lastRejectedEpoch = -1;
  }

  Future<AuthTokens?> read() {
    // Fast path: avoid secure storage when tokens are already in memory.
    if (_cache != null) {
      return Future<AuthTokens?>.value(_cache);
    }
    final existing = _inFlightRead;
    if (existing != null) {
      return existing;
    }
    final readEpoch = _sessionEpoch;
    final future = _readFromStore(readEpoch).whenComplete(() {
      if (identical(_inFlightRead, existing) || _sessionEpoch == readEpoch) {
        _inFlightRead = null;
      }
    });
    _inFlightRead = future;
    return future;
  }

  Future<AuthTokens?> _readFromStore(int readEpoch) async {
    // New combined secure-storage format.
    final bundleRaw = await _store.read(kAuthBundle);
    if (_sessionEpoch != readEpoch) return null;

    if (bundleRaw != null && bundleRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(bundleRaw);

        if (decoded is Map) {
          final bundle = Map<String, dynamic>.from(decoded);

          final access = bundle['access_token']?.toString();
          final refresh = bundle['refresh_token']?.toString();
          final userId = bundle['user_id']?.toString();
          final expiresRaw = bundle['expires_at']?.toString();

          if (access != null &&
              access.isNotEmpty &&
              refresh != null &&
              userId != null &&
              userId.isNotEmpty &&
              expiresRaw != null &&
              expiresRaw.isNotEmpty) {
            final parsedExpiry = DateTime.tryParse(expiresRaw);

            if (parsedExpiry != null) {
              _cache = AuthTokens(
                accessToken: access,
                refreshToken: refresh,
                userId: userId,
                expiresAt: parsedExpiry.toUtc(),
              );

              return _cache;
            }
          }
        }
      } catch (e) {
        debugPrint('[TokenVault] Failed to read auth bundle: $e');
      }
    }

    // Legacy storage fallback for users upgrading from the old app format.
    final access = await _store.read(kAccess);
    final refresh = await _store.read(kRefresh);
    final userId = await _store.read(kUserId);
    final expiresRaw = await _store.read(kExpires);

    if (access == null ||
        refresh == null ||
        userId == null ||
        expiresRaw == null) {
      return null;
    }

    final parsedExpiry = DateTime.tryParse(expiresRaw);

    if (parsedExpiry == null) {
      return null;
    }

    final legacyTokens = AuthTokens(
      accessToken: access,
      refreshToken: refresh,
      userId: userId,
      expiresAt: parsedExpiry.toUtc(),
    );

    _cache = legacyTokens;

    // Upgrade legacy storage without delaying the current auth operation.
    unawaited(_migrateLegacyTokens(legacyTokens));

    return _cache;
  }

  Future<void> _migrateLegacyTokens(AuthTokens tokens) async {
    try {
      final payload = jsonEncode({
        'access_token': tokens.accessToken,
        'refresh_token': tokens.refreshToken,
        'user_id': tokens.userId,
        'expires_at': tokens.expiresAt.toIso8601String(),
      });

      await _store.write(kAuthBundle, payload);

      await Future.wait([
        _store.delete(kAccess),
        _store.delete(kRefresh),
        _store.delete(kUserId),
        _store.delete(kExpires),
      ]);
    } catch (e) {
      debugPrint('[TokenVault] Legacy token migration failed: $e');
    }
  }

  Future<void> clear() async {
    _sessionEpoch++;
    _cache = null;
    _lastRefreshFailure = null;

    await Future.wait([
      _store.delete(kAuthBundle),

      // Remove legacy token keys during migration period.
      _store.delete(kAccess),
      _store.delete(kRefresh),
      _store.delete(kUserId),
      _store.delete(kExpires),
    ]);

    // Device ID and biometric preference intentionally survive logout.
  }

  Future<bool> get biometricEnabled async =>
      (await _store.read(kBiometric)) == 'true';

  Future<void> setBiometricEnabled(bool v) =>
      _store.write(kBiometric, v.toString());

  Future<void> saveUserId(String uid) async {
    await _store.write(kUserId, uid);
    if (_cache != null) {
      _cache = AuthTokens(
        accessToken: _cache!.accessToken,
        refreshToken: _cache!.refreshToken,
        userId: uid,
        expiresAt: _cache!.expiresAt,
      );
    }
  }

  /// Retrieves or generates once a unique device ID (UUID v4).
  Future<String> get deviceId async {
    String? id = await _store.read(kDeviceId);
    if (id == null || id.isEmpty) {
      id = _generateUuidV4();
      await _store.write(kDeviceId, id);
    }
    return id;
  }

  /// Retrieves or generates once a base64 encoded 32-byte encryption key.
  Future<String> get encryptionKey async {
    String? key = await _store.read(kEncryptionKey);
    if (key == null || key.isEmpty) {
      final random = Random.secure();
      final bytes = List<int>.generate(32, (i) => random.nextInt(256));
      key = base64Url.encode(bytes);
      await _store.write(kEncryptionKey, key);
    }
    return key;
  }

  static String _generateUuidV4() {
    final random = Random.secure();
    final values = List<int>.generate(16, (i) => random.nextInt(256));
    values[6] = (values[6] & 0x0f) | 0x40; // Version 4
    values[8] = (values[8] & 0x3f) | 0x80; // Variant 10xx
    final hex = values
        .map((val) => val.toRadixString(16).padLeft(2, '0'))
        .toList();
    return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-${hex.sublist(10, 16).join()}';
  }
}

final tokenVaultProvider = Provider<TokenVault>((ref) {
  return TokenVault.instance;
});

final deviceIdProvider = FutureProvider<String>((ref) async {
  return ref.watch(tokenVaultProvider).deviceId;
});
