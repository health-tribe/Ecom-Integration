import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'app_database.dart';

class SyncQueueStore {
  const SyncQueueStore._();

  static Future<void> enqueue({
    required String entityType,
    String? entityId,
    required String action,
    required Map<String, dynamic> payload,
    String? accountId,
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? await AppDatabase.instance;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert('sync_queue', <String, Object?>{
      'account_id': accountId,
      'entity_type': entityType,
      'entity_id': entityId,
      'action': action,
      'payload_json': jsonEncode(payload),
      'status': 'pending',
      'attempts': 0,
      'created_at': now,
      'updated_at': now,
    });
  }

  static Future<List<Map<String, dynamic>>> pending({
    int limit = 50,
    String? entityType,
    String? accountId,
  }) async {
    final db = await AppDatabase.instance;
    final conditions = <String>['status = ?'];
    final args = <Object?>['pending'];

    if (accountId != null && accountId.isNotEmpty) {
      conditions.add('account_id = ?');
      args.add(accountId);
    } else {
      // Quarantine legacy unassigned records (account_id IS NULL).
      // They are retained in the table but never dispatched without explicit verified ownership.
      conditions.add('account_id IS NOT NULL');
    }

    if (entityType != null) {
      conditions.add('entity_type = ?');
      args.add(entityType);
    }

    final rows = await db.query(
      'sync_queue',
      where: conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  static Future<void> markCompleted(int id) async {
    final db = await AppDatabase.instance;
    await db.delete('sync_queue', where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> markFailed(int id) async {
    final db = await AppDatabase.instance;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.rawUpdate(
      'UPDATE sync_queue SET attempts = attempts + 1, updated_at = ? WHERE id = ?',
      [now, id],
    );
  }

  static Future<void> removeForEntity({
    required String entityType,
    required String entityId,
    String? accountId,
  }) async {
    final db = await AppDatabase.instance;
    final conditions = <String>['entity_type = ?', 'entity_id = ?'];
    final args = <Object?>[entityType, entityId];
    if (accountId != null && accountId.isNotEmpty) {
      conditions.add('account_id = ?');
      args.add(accountId);
    }
    await db.delete(
      'sync_queue',
      where: conditions.join(' AND '),
      whereArgs: args,
    );
  }
}
