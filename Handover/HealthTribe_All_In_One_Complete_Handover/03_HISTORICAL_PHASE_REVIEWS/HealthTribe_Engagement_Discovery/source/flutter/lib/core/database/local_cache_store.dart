import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'app_database.dart';

class LocalCacheStore {
  const LocalCacheStore._();

  static Future<Map<String, dynamic>?> readMap(String key) async {
    final db = await AppDatabase.instance;
    final rows = await db.query(
      'local_cache',
      columns: const ['payload_json'],
      where: 'cache_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final raw = rows.first['payload_json']?.toString();
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }

    return null;
  }

  static Future<void> deleteByPrefix(String prefix) async {
    final db = await AppDatabase.instance;

    await db.delete(
      'local_cache',
      where: 'cache_key LIKE ?',
      whereArgs: ['$prefix%'],
    );
  }

  static Future<void> writeMap(String key, Map<String, dynamic> payload) async {
    final db = await AppDatabase.instance;
    await db.insert('local_cache', <String, Object?>{
      'cache_key': key,
      'payload_json': jsonEncode(payload),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
