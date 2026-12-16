import 'package:hive_flutter/hive_flutter.dart';

/// A service that manages Hive local database boxes and operations.
class HiveService {
  HiveService._();

  /// The singleton instance of [HiveService].
  static final HiveService instance = HiveService._();

  // Cache open boxes to avoid reopening them on every request
  final Map<String, Box> _openBoxes = {};
  final Map<String, Future<Box>> _openingBoxes = {};

  /// Initializes the Hive database.
  /// This should be called in `main.dart` before `runApp`.
  static Future<void> init() async {
    await Hive.initFlutter();
  }

  /// Retrieves an already open box or opens a new one.
  Future<Box> getBox(String boxName) async {
    final existing = _openBoxes[boxName];
    if (existing != null && existing.isOpen) {
      return existing;
    }
    if (Hive.isBoxOpen(boxName)) {
      final box = Hive.box(boxName);
      if (box.isOpen) {
        _openBoxes[boxName] = box;
        return box;
      }
    }
    final inFlight = _openingBoxes[boxName];
    if (inFlight != null) {
      return inFlight;
    }
    final future = Hive.openBox(boxName).then((box) {
      _openBoxes[boxName] = box;
      return box;
    }).whenComplete(() {
      _openingBoxes.remove(boxName);
    });
    _openingBoxes[boxName] = future;
    return future;
  }

  /// Writes a key-value pair to a specific box.
  Future<void> put(String boxName, String key, dynamic value) async {
    final box = await getBox(boxName);
    await box.put(key, value);
  }

  /// Reads a value from a specific box by key.
  Future<T?> get<T>(String boxName, String key, {T? defaultValue}) async {
    final box = await getBox(boxName);
    final value = box.get(key, defaultValue: defaultValue);
    if (value is T) return value;
    if (value == null) return defaultValue;
    try {
      return value as T;
    } catch (_) {
      return defaultValue;
    }
  }

  /// Deletes a key and its value from a specific box.
  Future<void> delete(String boxName, String key) async {
    final box = await getBox(boxName);
    await box.delete(key);
  }

  /// Clears all keys and values from a specific box.
  Future<void> clear(String boxName) async {
    final box = await getBox(boxName);
    await box.clear();
  }

  /// Closes a specific box and removes it from the memory cache.
  Future<void> closeBox(String boxName) async {
    final box = _openBoxes.remove(boxName);
    if (box != null && box.isOpen) {
      await box.close();
    }
  }

  /// Closes all open boxes.
  Future<void> closeAll() async {
    final pendingOpens = _openingBoxes.values.toList();
    _openingBoxes.clear();
    for (final opening in pendingOpens) {
      try {
        await opening;
      } catch (_) {}
    }
    final names = _openBoxes.keys.toList();
    for (final boxName in names) {
      await closeBox(boxName);
    }
  }

  /// Writes a value with an associated TTL (Time To Live).
  Future<void> putCache(
    String boxName,
    String key,
    dynamic value, {
    Duration ttl = const Duration(hours: 24),
  }) async {
    final expiryTimestamp = DateTime.now().add(ttl).millisecondsSinceEpoch;
    final payload = {'data': value, 'expiresAt': expiryTimestamp};
    await put(boxName, key, payload);
  }

  /// Reads a cached value if it has not expired yet. Returns null if expired or missing.
  Future<dynamic> getValidCache(String boxName, String key) async {
    final dynamic payload = await get(boxName, key);
    if (payload == null || payload is! Map) return null;
    final int? expiresAt = payload['expiresAt'] as int?;
    if (expiresAt == null ||
        DateTime.now().millisecondsSinceEpoch > expiresAt) {
      await delete(boxName, key);
      return null;
    }
    return payload['data'];
  }
}
