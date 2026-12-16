import 'package:sqflite/sqflite.dart';

import 'app_database.dart';

class GardenSessionRow {
  final int id;
  final String date;
  final String context;
  final String emotion;
  final List<String> thoughts;

  const GardenSessionRow({
    required this.id,
    required this.date,
    required this.context,
    required this.emotion,
    required this.thoughts,
  });
}

class GardenStatsLocalStore {
  const GardenStatsLocalStore._();

  static Future<void> saveSession({
    required int id,
    required String date,
    required String context,
    required String emotion,
    required List<String> thoughts,
  }) async {
    final db = await AppDatabase.instance;
    final createdAt = DateTime.fromMillisecondsSinceEpoch(
      id,
    ).toUtc().toIso8601String();

    await db.transaction((txn) async {
      await txn.insert('garden_sessions', <String, Object?>{
        'id': id,
        'date': date,
        'context': context,
        'emotion': emotion,
        'created_at': createdAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      await txn.delete(
        'garden_session_thoughts',
        where: 'session_id = ?',
        whereArgs: [id],
      );

      for (var i = 0; i < thoughts.length; i++) {
        await txn.insert('garden_session_thoughts', <String, Object?>{
          'session_id': id,
          'thought': thoughts[i],
          'position': i,
        });
      }
    });
  }

  static Future<List<GardenSessionRow>> loadSessions({int? limit}) async {
    final db = await AppDatabase.instance;
    final sessionRows = await db.query(
      'garden_sessions',
      orderBy: 'id DESC',
      limit: limit,
    );

    final sessions = <GardenSessionRow>[];
    for (final row in sessionRows) {
      final sessionId = _intValue(row['id']);
      final thoughtRows = await db.query(
        'garden_session_thoughts',
        columns: const ['thought'],
        where: 'session_id = ?',
        whereArgs: [sessionId],
        orderBy: 'position ASC, id ASC',
      );

      sessions.add(
        GardenSessionRow(
          id: sessionId,
          date: _stringValue(row['date']),
          context: _stringValue(row['context']),
          emotion: _stringValue(row['emotion']),
          thoughts: thoughtRows
              .map((thoughtRow) => _stringValue(thoughtRow['thought']))
              .toList(growable: false),
        ),
      );
    }

    return sessions;
  }

  static Future<int> countSessions() async {
    final db = await AppDatabase.instance;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM garden_sessions',
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  static Future<int> countThoughts() async {
    final db = await AppDatabase.instance;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM garden_session_thoughts',
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  static Future<List<String>> loadSessionDates() async {
    final db = await AppDatabase.instance;
    final rows = await db.query(
      'garden_sessions',
      columns: const ['date'],
      orderBy: 'date DESC',
    );

    return rows
        .map((row) => _stringValue(row['date']))
        .where((date) => date.isNotEmpty)
        .toList(growable: false);
  }
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}
