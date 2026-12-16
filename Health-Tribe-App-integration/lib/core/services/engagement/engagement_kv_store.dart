import 'dart:async';
import 'dart:convert';

import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';

/// Account-scoped [KeyValuePort] backed by the existing [LocalCacheStore]
/// (`local_cache` SQLite table), avoiding new database tables or schema edits.
///
/// Serializes writes per key so concurrent updates never race, and allows an
/// in-memory fallback port in headless Flutter tests without SQLite plugins.
class HostEngagementKvStore implements KeyValuePort {
  HostEngagementKvStore({
    Future<Map<String, dynamic>?> Function(String key)? readMap,
    Future<void> Function(String key, Map<String, dynamic> payload)? writeMap,
    Future<void> Function(String prefix)? deletePrefix,
  })  : _readMap = readMap ?? LocalCacheStore.readMap,
        _writeMap = writeMap ?? LocalCacheStore.writeMap,
        _deletePrefix = deletePrefix ?? LocalCacheStore.deleteByPrefix;

  final Future<Map<String, dynamic>?> Function(String key) _readMap;
  final Future<void> Function(String key, Map<String, dynamic> payload) _writeMap;
  final Future<void> Function(String prefix) _deletePrefix;

  final Map<String, Future<void>> _keyLocks = {};
  static const String keyPrefix = 'engagement_v1_';

  String _storageKey(String key) => '$keyPrefix$key';

  Future<T> _synchronized<T>(String key, Future<T> Function() action) {
    final prev = _keyLocks[key] ?? Future<void>.value();
    final completer = Completer<void>();
    _keyLocks[key] = completer.future;
    return prev.then((_) => action()).whenComplete(() {
      if (!completer.isCompleted) completer.complete();
      if (identical(_keyLocks[key], completer.future)) {
        _keyLocks.remove(key);
      }
    });
  }

  @override
  Future<String?> read(String key) => _synchronized(key, () async {
        final payload = await _readMap(_storageKey(key));
        if (payload == null) return null;
        final raw = payload['value'];
        return raw is String ? raw : jsonEncode(raw);
      });

  @override
  Future<void> write(String key, String value) => _synchronized(key, () async {
        await _writeMap(_storageKey(key), <String, dynamic>{'value': value});
      });

  /// Deletes persisted profile, cart observer & reward context state for [accountId] on account deletion.
  Future<void> clearAccount(String accountId) async {
    final encoded = base64Url.encode(utf8.encode(accountId));
    await _deletePrefix('${keyPrefix}ht_engagement_v1_$encoded');
    await _deletePrefix('${keyPrefix}ht_engagement_cart_$encoded');
    await _deletePrefix('${keyPrefix}ht_engagement_reward_ctx_v1_$encoded');
  }
}

/// In-memory [KeyValuePort] for deterministic unit/integration tests and
/// graceful fallback when SQLite cannot be opened in headless test harnesses.
class MemoryEngagementKvStore implements KeyValuePort {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }
}
