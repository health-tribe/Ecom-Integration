import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  AppDatabase._();

  static const String _databaseName = 'health_tribe.db';
  static const int _databaseVersion = 4;

  static Database? _database;

  @visibleForTesting
  static void setDatabaseForTesting(Database? db) {
    _database = db;
  }

  static Future<Database> get instance async {
    final existing = _database;
    if (existing != null) return existing;

    final databasePath = await getDatabasesPath();
    final fullPath = path.join(databasePath, _databaseName);
    return _database = await openDatabase(
      fullPath,
      version: _databaseVersion,
      onConfigure: configure,
      onCreate: create,
      onUpgrade: upgrade,
    );
  }

  static Future<void> configure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  static Future<void> create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE local_cache (
        cache_key TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id TEXT,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        action TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        attempts INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_sync_queue_account_status
      ON sync_queue (account_id, status)
    ''');

    await createGardenTables(db);
    await createChallengeTables(db);
  }

  static Future<void> upgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await createGardenTables(db);
    }
    if (oldVersion < 3) {
      await createChallengeTables(db);
    }
    if (oldVersion < 4) {
      await upgradeToVersion4(db);
    }
  }

  static Future<void> createGardenTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS garden_sessions (
        id INTEGER PRIMARY KEY,
        date TEXT NOT NULL,
        context TEXT NOT NULL,
        emotion TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS garden_session_thoughts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        thought TEXT NOT NULL,
        position INTEGER NOT NULL,
        FOREIGN KEY (session_id)
          REFERENCES garden_sessions (id)
          ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_garden_session_thoughts_session_id
      ON garden_session_thoughts (session_id)
    ''');
  }

  static Future<void> createChallengeTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS challenge_meal_completions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        save_group_id TEXT NOT NULL,
        account_id TEXT NOT NULL,
        enrollment_id TEXT NOT NULL,
        challenge_id TEXT NOT NULL,
        meal_date TEXT NOT NULL,
        source TEXT NOT NULL,
        diary_entry_ids TEXT NOT NULL,
        created_at TEXT NOT NULL,
        UNIQUE (account_id, enrollment_id, meal_date)
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_challenge_meal_completions_account
      ON challenge_meal_completions (account_id)
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_challenge_meal_completions_enrollment
      ON challenge_meal_completions (account_id, enrollment_id)
    ''');
  }

  static Future<void> upgradeToVersion4(Database db) async {
    // 1. Upgrade sync_queue table with account_id column if missing
    final syncQueueInfo = await db.rawQuery('PRAGMA table_info(sync_queue)');
    final hasAccountId = syncQueueInfo.any((col) => col['name'] == 'account_id');
    if (!hasAccountId) {
      await db.execute('ALTER TABLE sync_queue ADD COLUMN account_id TEXT');
      await db.execute('''
        CREATE INDEX IF NOT EXISTS idx_sync_queue_account_status
        ON sync_queue (account_id, status)
      ''');
    }

    // 2. Upgrade challenge_meal_completions table to include enrollment_id and updated unique constraint
    final tableCheck = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'challenge_meal_completions'",
    );
    if (tableCheck.isNotEmpty) {
      final completionsInfo = await db.rawQuery('PRAGMA table_info(challenge_meal_completions)');
      final hasEnrollmentId = completionsInfo.any((col) => col['name'] == 'enrollment_id');
      if (!hasEnrollmentId) {
        await db.execute('''
          CREATE TABLE challenge_meal_completions_v4 (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            save_group_id TEXT NOT NULL,
            account_id TEXT NOT NULL,
            enrollment_id TEXT NOT NULL,
            challenge_id TEXT NOT NULL,
            meal_date TEXT NOT NULL,
            source TEXT NOT NULL,
            diary_entry_ids TEXT NOT NULL,
            created_at TEXT NOT NULL,
            UNIQUE (account_id, enrollment_id, meal_date)
          )
        ''');

        await db.execute('''
          INSERT OR IGNORE INTO challenge_meal_completions_v4 (
            id, save_group_id, account_id, enrollment_id, challenge_id, meal_date, source, diary_entry_ids, created_at
          )
          SELECT id, save_group_id, account_id, 'legacy_unassigned', challenge_id, meal_date, source, diary_entry_ids, created_at
          FROM challenge_meal_completions
        ''');

        await db.execute('DROP TABLE challenge_meal_completions');
        await db.execute('ALTER TABLE challenge_meal_completions_v4 RENAME TO challenge_meal_completions');
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_challenge_meal_completions_account
          ON challenge_meal_completions (account_id)
        ''');
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_challenge_meal_completions_enrollment
          ON challenge_meal_completions (account_id, enrollment_id)
        ''');
      }
    } else {
      await createChallengeTables(db);
    }
  }
}
