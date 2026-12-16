import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/database/sync_queue_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_repository.dart';
import 'package:health_tribe_app/features/challenges/models/challenge_model.dart';

class FakeDatabaseExecutor implements DatabaseExecutor {
  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, List<Map<String, Object?>>> tableInfo;

  FakeDatabaseExecutor(this.tables, this.tableInfo);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Database get database => throw UnimplementedError();

  @override
  Future<QueryCursor> queryCursor(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
    int? bufferSize,
  }) => throw UnimplementedError();

  @override
  Future<QueryCursor> rawQueryCursor(
    String sql,
    List<Object?>? arguments, {
    int? bufferSize,
  }) => throw UnimplementedError();

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    final trimmed = sql.trim().toUpperCase();
    if (trimmed.startsWith('PRAGMA FOREIGN_KEYS')) {
      return;
    }

    if (trimmed.startsWith('ALTER TABLE SYNC_QUEUE ADD COLUMN ACCOUNT_ID TEXT')) {
      tableInfo['sync_queue'] ??= [];
      if (!tableInfo['sync_queue']!.any((c) => c['name'] == 'account_id')) {
        tableInfo['sync_queue']!.add({'name': 'account_id', 'type': 'TEXT'});
      }
      return;
    }

    if (trimmed.startsWith('CREATE TABLE IF NOT EXISTS CHALLENGE_MEAL_COMPLETIONS') ||
        trimmed.startsWith('CREATE TABLE CHALLENGE_MEAL_COMPLETIONS')) {
      tables.putIfAbsent('challenge_meal_completions', () => []);
      tableInfo['challenge_meal_completions'] = [
        {'name': 'id', 'type': 'INTEGER'},
        {'name': 'save_group_id', 'type': 'TEXT'},
        {'name': 'account_id', 'type': 'TEXT'},
        {'name': 'enrollment_id', 'type': 'TEXT'},
        {'name': 'challenge_id', 'type': 'TEXT'},
        {'name': 'meal_date', 'type': 'TEXT'},
        {'name': 'source', 'type': 'TEXT'},
        {'name': 'diary_entry_ids', 'type': 'TEXT'},
        {'name': 'created_at', 'type': 'TEXT'},
      ];
      return;
    }

    if (trimmed.startsWith('CREATE TABLE CHALLENGE_MEAL_COMPLETIONS_V4')) {
      tables.putIfAbsent('challenge_meal_completions_v4', () => []);
      tableInfo['challenge_meal_completions_v4'] = [
        {'name': 'id', 'type': 'INTEGER'},
        {'name': 'save_group_id', 'type': 'TEXT'},
        {'name': 'account_id', 'type': 'TEXT'},
        {'name': 'enrollment_id', 'type': 'TEXT'},
        {'name': 'challenge_id', 'type': 'TEXT'},
        {'name': 'meal_date', 'type': 'TEXT'},
        {'name': 'source', 'type': 'TEXT'},
        {'name': 'diary_entry_ids', 'type': 'TEXT'},
        {'name': 'created_at', 'type': 'TEXT'},
      ];
      return;
    }

    if (trimmed.startsWith('INSERT OR IGNORE INTO CHALLENGE_MEAL_COMPLETIONS_V4')) {
      final oldRows = tables['challenge_meal_completions'] ?? [];
      final newRows = tables.putIfAbsent('challenge_meal_completions_v4', () => []);
      for (final r in oldRows) {
        newRows.add({
          ...r,
          'enrollment_id': 'legacy_unassigned',
        });
      }
      return;
    }

    if (trimmed.startsWith('DROP TABLE CHALLENGE_MEAL_COMPLETIONS')) {
      tables.remove('challenge_meal_completions');
      tableInfo.remove('challenge_meal_completions');
      return;
    }

    if (trimmed.startsWith('ALTER TABLE CHALLENGE_MEAL_COMPLETIONS_V4 RENAME TO CHALLENGE_MEAL_COMPLETIONS')) {
      tables['challenge_meal_completions'] = tables.remove('challenge_meal_completions_v4') ?? [];
      tableInfo['challenge_meal_completions'] = tableInfo.remove('challenge_meal_completions_v4') ?? [];
      return;
    }

    if (trimmed.startsWith('CREATE TABLE LOCAL_CACHE') || trimmed.startsWith('CREATE TABLE IF NOT EXISTS LOCAL_CACHE')) {
      tables.putIfAbsent('local_cache', () => []);
      tableInfo['local_cache'] = [
        {'name': 'cache_key', 'type': 'TEXT'},
        {'name': 'payload_json', 'type': 'TEXT'},
        {'name': 'updated_at', 'type': 'TEXT'},
      ];
      return;
    }

    if (trimmed.startsWith('CREATE TABLE SYNC_QUEUE') || trimmed.startsWith('CREATE TABLE IF NOT EXISTS SYNC_QUEUE')) {
      tables.putIfAbsent('sync_queue', () => []);
      tableInfo['sync_queue'] = [
        {'name': 'id', 'type': 'INTEGER'},
        {'name': 'account_id', 'type': 'TEXT'},
        {'name': 'entity_type', 'type': 'TEXT'},
        {'name': 'entity_id', 'type': 'TEXT'},
        {'name': 'action', 'type': 'TEXT'},
        {'name': 'payload_json', 'type': 'TEXT'},
        {'name': 'status', 'type': 'TEXT'},
        {'name': 'attempts', 'type': 'INTEGER'},
        {'name': 'created_at', 'type': 'TEXT'},
        {'name': 'updated_at', 'type': 'TEXT'},
      ];
      return;
    }

    if (trimmed.startsWith('CREATE INDEX') || trimmed.startsWith('CREATE TABLE IF NOT EXISTS GARDEN')) {
      return;
    }
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) async {
    final trimmed = sql.trim().toUpperCase();
    if (trimmed.startsWith('PRAGMA TABLE_INFO(SYNC_QUEUE)')) {
      return tableInfo['sync_queue'] ?? [];
    }
    if (trimmed.startsWith('PRAGMA TABLE_INFO(CHALLENGE_MEAL_COMPLETIONS)')) {
      return tableInfo['challenge_meal_completions'] ?? [];
    }
    if (trimmed.contains("FROM SQLITE_MASTER WHERE TYPE = 'TABLE' AND NAME = 'CHALLENGE_MEAL_COMPLETIONS'")) {
      if (tables.containsKey('challenge_meal_completions')) {
        return [{'name': 'challenge_meal_completions'}];
      }
      return [];
    }
    return [];
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final list = tables.putIfAbsent(table, () => []);
    final row = Map<String, Object?>.from(values);

    if (table == 'local_cache') {
      final key = row['cache_key'];
      list.removeWhere((r) => r['cache_key'] == key);
      list.add(row);
      return 1;
    }

    if (table == 'challenge_meal_completions') {
      final acc = row['account_id'];
      final enr = row['enrollment_id'];
      final date = row['meal_date'];
      final exists = list.any((r) =>
          r['account_id'] == acc &&
          r['enrollment_id'] == enr &&
          r['meal_date'] == date);
      if (exists) {
        if (conflictAlgorithm == ConflictAlgorithm.ignore) {
          return 0;
        }
        throw StateError('UNIQUE constraint failed on challenge_meal_completions');
      }
      row['id'] = list.length + 1;
      list.add(row);
      return row['id'] as int;
    }

    if (table == 'sync_queue') {
      row['id'] = list.length + 1;
      list.add(row);
      return row['id'] as int;
    }

    list.add(row);
    return list.length;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final list = tables[table] ?? [];
    var results = list.map((r) => Map<String, Object?>.from(r)).toList();

    if (where != null) {
      if (where == 'cache_key = ?' && whereArgs != null && whereArgs.isNotEmpty) {
        results = results.where((r) => r['cache_key'] == whereArgs.first).toList();
      } else if (table == 'sync_queue') {
        // e.g. status = ? AND account_id = ?
        if (whereArgs != null && whereArgs.isNotEmpty) {
          final status = whereArgs[0];
          results = results.where((r) => r['status'] == status).toList();
          if (where.contains('account_id = ?') && whereArgs.length >= 2) {
            final acc = whereArgs[1];
            results = results.where((r) => r['account_id'] == acc).toList();
          } else if (where.contains('account_id IS NOT NULL')) {
            results = results.where((r) => r['account_id'] != null).toList();
          }
        }
      } else if (table == 'challenge_meal_completions') {
        if (whereArgs != null) {
          if (where.contains('account_id = ?') && whereArgs.isNotEmpty) {
            results = results.where((r) => r['account_id'] == whereArgs[0]).toList();
          }
          if (where.contains('challenge_id = ?') && whereArgs.length >= 2) {
            results = results.where((r) => r['challenge_id'] == whereArgs[1]).toList();
          }
          if (where.contains('enrollment_id = ?')) {
            final idx = where.contains('challenge_id = ?') ? 2 : 1;
            if (whereArgs.length > idx) {
              results = results.where((r) => r['enrollment_id'] == whereArgs[idx]).toList();
            }
          }
        }
      }
    }

    if (limit != null && results.length > limit) {
      results = results.sublist(0, limit);
    }

    return results;
  }

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) async {
    final list = tables[table];
    if (list == null) return 0;
    final initialCount = list.length;
    if (where == null) {
      list.clear();
      return initialCount;
    }
    if (where == 'id = ?' && whereArgs != null && whereArgs.isNotEmpty) {
      list.removeWhere((r) => r['id'] == whereArgs.first);
    }
    return initialCount - list.length;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    return 0;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    return 1;
  }

  @override
  Batch batch() => throw UnimplementedError();

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) => throw UnimplementedError();

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) => throw UnimplementedError();
}

class FakeTransaction extends FakeDatabaseExecutor implements Transaction {
  final FakeDatabase _parentDb;
  FakeTransaction(this._parentDb, super.tables, super.tableInfo);

  @override
  Database get database => _parentDb;
}

class FakeDatabase extends FakeDatabaseExecutor implements Database {
  FakeDatabase() : super({}, {});

  @override
  Database get database => this;

  @override
  Future<T> readTransaction<T>(Future<T> Function(Transaction txn) action) => transaction(action);

  @override
  Future<T> devInvokeMethod<T>(String method, [Object? arguments]) => throw UnimplementedError();

  @override
  Future<T> devInvokeSqlMethod<T>(String method, String sql, [List<Object?>? arguments]) => throw UnimplementedError();

  @override
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action, {bool? exclusive}) async {
    // Take a snapshot for transaction rollback testing
    final snapshotTables = <String, List<Map<String, Object?>>>{
      for (final e in tables.entries)
        e.key: e.value.map((row) => Map<String, Object?>.from(row)).toList(),
    };
    final snapshotInfo = <String, List<Map<String, Object?>>>{
      for (final e in tableInfo.entries)
        e.key: e.value.map((col) => Map<String, Object?>.from(col)).toList(),
    };

    final txn = FakeTransaction(this, tables, tableInfo);
    try {
      return await action(txn);
    } catch (e) {
      // Rollback on failure
      tables.clear();
      tables.addAll(snapshotTables);
      tableInfo.clear();
      tableInfo.addAll(snapshotInfo);
      rethrow;
    }
  }

  @override
  Future<void> close() async {}

  @override
  bool get isOpen => true;

  @override
  String get path => ':memory:';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Klik Challenge Persistence - Migrations & Atomicity', () {
    late FakeDatabase fakeDb;

    setUp(() {
      fakeDb = FakeDatabase();
      AppDatabase.setDatabaseForTesting(fakeDb);
    });

    tearDown(() {
      AppDatabase.setDatabaseForTesting(null);
    });

    test('1. Fresh Install Schema Creation (v4)', () async {
      await AppDatabase.create(fakeDb, 4);

      // sync_queue must contain account_id
      final syncQueueInfo = await fakeDb.rawQuery('PRAGMA table_info(sync_queue)');
      expect(syncQueueInfo.any((col) => col['name'] == 'account_id'), isTrue);

      // challenge_meal_completions must contain enrollment_id
      final completionsInfo = await fakeDb.rawQuery('PRAGMA table_info(challenge_meal_completions)');
      expect(completionsInfo.any((col) => col['name'] == 'enrollment_id'), isTrue);
    });

    test('2. Forward Migration from v3 to v4 preserves data and quarantines unassigned', () async {
      // Setup v3 schema: sync_queue without account_id, challenge_meal_completions without enrollment_id
      fakeDb.tables['sync_queue'] = [
        {
          'id': 1,
          'entity_type': 'nutrition_diary',
          'action': 'create',
          'payload_json': '{}',
          'status': 'pending',
          'account_id': null,
        }
      ];
      fakeDb.tableInfo['sync_queue'] = [
        {'name': 'id', 'type': 'INTEGER'},
        {'name': 'entity_type', 'type': 'TEXT'},
        {'name': 'action', 'type': 'TEXT'},
        {'name': 'payload_json', 'type': 'TEXT'},
        {'name': 'status', 'type': 'TEXT'},
      ];

      fakeDb.tables['challenge_meal_completions'] = [
        {
          'id': 1,
          'save_group_id': 'grp_legacy_1',
          'account_id': 'legacy_user',
          'challenge_id': 'challenge_snap_meal',
          'meal_date': '2026-11-01',
          'source': 'ai_scan',
          'diary_entry_ids': '["item_1"]',
          'created_at': '2026-11-01T12:00:00Z',
        }
      ];
      fakeDb.tableInfo['challenge_meal_completions'] = [
        {'name': 'id', 'type': 'INTEGER'},
        {'name': 'save_group_id', 'type': 'TEXT'},
        {'name': 'account_id', 'type': 'TEXT'},
        {'name': 'challenge_id', 'type': 'TEXT'},
        {'name': 'meal_date', 'type': 'TEXT'},
        {'name': 'source', 'type': 'TEXT'},
        {'name': 'diary_entry_ids', 'type': 'TEXT'},
        {'name': 'created_at', 'type': 'TEXT'},
      ];

      // Perform forward migration to v4
      await AppDatabase.upgrade(fakeDb, 3, 4);

      // Check sync_queue column added
      final syncQueueInfo = await fakeDb.rawQuery('PRAGMA table_info(sync_queue)');
      expect(syncQueueInfo.any((col) => col['name'] == 'account_id'), isTrue);

      // Check challenge_meal_completions migrated with 'legacy_unassigned'
      final completions = fakeDb.tables['challenge_meal_completions']!;
      expect(completions.length, 1);
      expect(completions.first['enrollment_id'], 'legacy_unassigned');
      expect(completions.first['account_id'], 'legacy_user');

      // Check upgrade is idempotent
      await AppDatabase.upgradeToVersion4(fakeDb);
      expect(fakeDb.tables['challenge_meal_completions']!.length, 1);
    });

    test('3. Atomic SQLite Transaction & Rollback on Failure in saveCompleteMeal', () async {
      await AppDatabase.create(fakeDb, 4);

      final date = DateTime.now();
      final dateFormatted =
          "${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
      final dateKey = 'nutrition_diary:$dateFormatted';

      // Seed corrupted local_cache to trigger FormatException inside transaction
      fakeDb.tables['local_cache'] = [
        {
          'cache_key': dateKey,
          'payload_json': 'NOT_A_VALID_JSON_OBJECT',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }
      ];

      // Call saveCompleteMeal with corrupted cache - must throw FormatException
      await expectLater(
        NutritionLocalStore.saveCompleteMeal(
          date: date,
          mealType: NutritionMealType.lunch,
          foodItems: const [
            NutritionFoodItem(name: 'Apple', calories: 95, protein: 0.5, carbs: 25, fat: 0.3, fiber: 4.4)
          ],
          entryIds: const ['entry_fail_1'],
          source: 'ai_scan',
          saveGroupId: 'grp_fail',
          accountId: 'user_alpha',
          challengeId: 'challenge_snap_meal',
          enrollmentId: 'enr_fail_1',
        ),
        throwsA(isA<FormatException>()),
      );

      // Verify that sync_queue and challenge_meal_completions were completely rolled back
      expect(fakeDb.tables['sync_queue']?.isEmpty ?? true, isTrue);
      expect(fakeDb.tables['challenge_meal_completions']?.isEmpty ?? true, isTrue);
      expect(fakeDb.tables['local_cache']!.first['payload_json'], 'NOT_A_VALID_JSON_OBJECT');
    });

    test('4. Atomic Commit & Retry Durability: Same Save Group Reuses IDs and Prevents Duplicates', () async {
      await AppDatabase.create(fakeDb, 4);

      final date = DateTime.now();
      const saveGroupId = 'grp_durable_100';
      const entryIds = ['grp_durable_100_item_0'];
      const food = NutritionFoodItem(name: 'Oats Bowl', calories: 200, protein: 7, carbs: 35, fat: 3, fiber: 5);

      // First save
      await NutritionLocalStore.saveCompleteMeal(
        date: date,
        mealType: NutritionMealType.breakfast,
        foodItems: const [food],
        entryIds: entryIds,
        source: 'ai_scan',
        saveGroupId: saveGroupId,
        accountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: 'enr_alpha_1',
      );

      // Verify 1 entry in local_cache, 1 in challenge_meal_completions, 1 in sync_queue
      expect(fakeDb.tables['challenge_meal_completions']!.length, 1);
      expect(fakeDb.tables['sync_queue']!.length, 1);
      expect(fakeDb.tables['sync_queue']!.first['account_id'], 'user_alpha');
      expect(fakeDb.tables['sync_queue']!.first['entity_id'], 'grp_durable_100_item_0');

      // Retry the exact same save operation (same saveGroupId & item IDs)
      await NutritionLocalStore.saveCompleteMeal(
        date: date,
        mealType: NutritionMealType.breakfast,
        foodItems: const [food],
        entryIds: entryIds,
        source: 'ai_scan',
        saveGroupId: saveGroupId,
        accountId: 'user_alpha',
        challengeId: 'challenge_snap_meal',
        enrollmentId: 'enr_alpha_1',
      );

      // challenge_meal_completions must NOT duplicate (still 1 row)
      expect(fakeDb.tables['challenge_meal_completions']!.length, 1);

      // Local diary cache must not duplicate the item
      final diary = await NutritionLocalStore.getDiary(date);
      expect(diary[NutritionMealType.breakfast]!.length, 1);
    });

    test('5. Cross-Account Isolation: Pending Sync Records Quarantined and Partitioned', () async {
      await AppDatabase.create(fakeDb, 4);

      // Enqueue sync records for user_A
      await SyncQueueStore.enqueue(
        entityType: 'nutrition_diary',
        action: 'create',
        accountId: 'user_A',
        payload: {'food': 'Salad'},
      );

      // Enqueue sync records for user_B
      await SyncQueueStore.enqueue(
        entityType: 'nutrition_diary',
        action: 'create',
        accountId: 'user_B',
        payload: {'food': 'Steak'},
      );

      // Simulate a quarantined legacy record (account_id = null)
      fakeDb.tables['sync_queue']!.add({
        'id': 99,
        'account_id': null,
        'entity_type': 'nutrition_diary',
        'action': 'create',
        'payload_json': '{"food": "Legacy"}',
        'status': 'pending',
      });

      // Reading pending for user_A returns only user_A
      final userAPending = await SyncQueueStore.pending(accountId: 'user_A');
      expect(userAPending.length, 1);
      expect(userAPending.first['account_id'], 'user_A');

      // Reading pending for user_B returns only user_B
      final userBPending = await SyncQueueStore.pending(accountId: 'user_B');
      expect(userBPending.length, 1);
      expect(userBPending.first['account_id'], 'user_B');

      // General pending query excludes legacy quarantined record (account_id IS NOT NULL)
      final nonNullPending = await SyncQueueStore.pending();
      expect(nonNullPending.any((r) => r['id'] == 99), isFalse);
    });

    test('6. Challenge Evidence Scope: Un-enrolled Saves Never Generate Completion Evidence', () async {
      await AppDatabase.create(fakeDb, 4);

      final date = DateTime.now();

      // Meal saved when user is NOT enrolled in challenge_snap_meal (enrollmentId == null)
      await NutritionLocalStore.saveCompleteMeal(
        date: date,
        mealType: NutritionMealType.dinner,
        foodItems: const [
          NutritionFoodItem(name: 'Soup', calories: 120, protein: 4, carbs: 15, fat: 2, fiber: 2)
        ],
        entryIds: const ['grp_unenrolled_item_0'],
        source: 'ai_scan',
        saveGroupId: 'grp_unenrolled',
        accountId: 'user_alpha',
        challengeId: null,
        enrollmentId: null,
      );

      // No row must exist in challenge_meal_completions
      expect(fakeDb.tables['challenge_meal_completions']?.isEmpty ?? true, isTrue);

      // Reading completions for user_alpha must be empty
      final completions = await NutritionLocalStore.getChallengeMealCompletions('user_alpha');
      expect(completions.isEmpty, isTrue);
    });

    test('7. Restart Recovery: Reconciles Only Active Account and Enrollment Evidence', () async {
      await AppDatabase.create(fakeDb, 4);

      const targetAccountId = 'user_alpha';
      const activeEnrollmentId = 'enr_active_777';

      // Insert confirmed completions:
      // 1. Valid row: matching account and enrollment
      await fakeDb.insert('challenge_meal_completions', {
        'save_group_id': 'grp_today',
        'account_id': targetAccountId,
        'enrollment_id': activeEnrollmentId,
        'challenge_id': 'challenge_snap_meal',
        'meal_date': '2026-11-05',
        'source': 'ai_scan',
        'diary_entry_ids': '["item_today"]',
        'created_at': '2026-11-05T08:00:00Z',
      });

      // 2. Legacy unassigned row (from v3 migration)
      await fakeDb.insert('challenge_meal_completions', {
        'save_group_id': 'grp_legacy',
        'account_id': targetAccountId,
        'enrollment_id': 'legacy_unassigned',
        'challenge_id': 'challenge_snap_meal',
        'meal_date': '2026-11-04',
        'source': 'ai_scan',
        'diary_entry_ids': '["item_legacy"]',
        'created_at': '2026-11-04T08:00:00Z',
      });

      // 3. Row from a different account
      await fakeDb.insert('challenge_meal_completions', {
        'save_group_id': 'grp_other',
        'account_id': 'user_other',
        'enrollment_id': 'enr_other_999',
        'challenge_id': 'challenge_snap_meal',
        'meal_date': '2026-11-05',
        'source': 'ai_scan',
        'diary_entry_ids': '["item_other"]',
        'created_at': '2026-11-05T08:00:00Z',
      });

      // Querying with active account and enrollment must return ONLY the 1 matching record
      final matchingCompletions = await NutritionLocalStore.getChallengeMealCompletions(
        targetAccountId,
        challengeId: 'challenge_snap_meal',
        enrollmentId: activeEnrollmentId,
      );

      expect(matchingCompletions.length, 1);
      expect(matchingCompletions.first['enrollment_id'], activeEnrollmentId);
      expect(matchingCompletions.first['meal_date'], '2026-11-05');
    });
  });
}
