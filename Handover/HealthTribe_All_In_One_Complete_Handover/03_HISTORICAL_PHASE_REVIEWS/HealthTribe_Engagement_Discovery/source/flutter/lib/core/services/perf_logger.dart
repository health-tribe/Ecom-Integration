import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class PerfStep {
  final String step;
  final String status;
  final int elapsedMs;
  final String? error;
  final Map<String, dynamic>? meta;

  PerfStep({
    required this.step,
    required this.status,
    required this.elapsedMs,
    this.error,
    this.meta,
  });

  Map<String, dynamic> toJson() => {
        'step': step,
        'status': status,
        'elapsed_ms': elapsedMs,
        if (error != null) 'error': error,
        if (meta != null) 'meta': meta,
      };
}

class PerfSession {
  final String traceId;
  final String feature;
  final DateTime startedAt;
  final List<PerfStep> steps = [];
  final Stopwatch stopwatch;

  PerfSession({required this.traceId, required this.feature})
      : startedAt = DateTime.now(),
        stopwatch = Stopwatch()..start();
}

class PerfLogger {
  static final Map<String, PerfSession> _sessions = {};
  static File? _logFile;

  /// Retrieves the log file reference.
  static Future<File> get _file async {
    if (_logFile != null) return _logFile!;
    final dir = await getApplicationDocumentsDirectory();
    _logFile = File(p.join(dir.path, 'perf_logs.json'));
    return _logFile!;
  }

  /// Starts a new trace session for a feature.
  static void startSession(String feature, {String? traceId}) {
    final tId = traceId ??
        '${feature.toLowerCase().replaceAll(' ', '_')}_${DateTime.now().millisecondsSinceEpoch}';
    _sessions[feature] = PerfSession(traceId: tId, feature: feature);

    // Print visual CLI header log
    debugPrint(
      '\n🟢 [$feature] User tapped ${feature == 'Nutrition' ? 'Scanner' : 'Post Snapshot'}',
    );
  }

  /// Pauses the trace session stopwatch (e.g. during user interaction).
  static void pauseSession(String feature) {
    _sessions[feature]?.stopwatch.stop();
  }

  /// Resumes the trace session stopwatch.
  static void resumeSession(String feature) {
    _sessions[feature]?.stopwatch.start();
  }

  /// Logs a custom start marker.
  static void logStart(String feature, String message) {
    debugPrint('\n🟢 [$feature] $message');
  }

  /// Adds a step timing value directly to the active session.
  static void addStep(
    String feature,
    String step,
    int elapsedMs, {
    String status = 'SUCCESS',
    String? error,
    Map<String, dynamic>? meta,
  }) {
    final session = _sessions[feature];
    if (session != null) {
      session.steps.add(
        PerfStep(
          step: step,
          status: status,
          elapsedMs: elapsedMs,
          error: error,
          meta: meta,
        ),
      );
    }

    if (status == 'SUCCESS') {
      debugPrint('🟢 [$feature] ${step.padRight(25)} $elapsedMs ms');
    } else {
      debugPrint('🔴 [$feature] $step Failed');
      if (error != null) {
        debugPrint('      Reason: $error');
      }
    }
  }

  /// Tracks the execution time of an asynchronous action in the active session.
  static Future<T> track<T>(
    String feature,
    String step,
    Future<T> Function() action,
  ) async {
    final sw = Stopwatch()..start();
    final session = _sessions[feature];

    if (step == 'scanFood API') {
      debugPrint('🟢 [$feature] scanFood API START');
    }

    try {
      final res = await action();
      sw.stop();

      if (session != null) {
        session.steps.add(
          PerfStep(
            step: step,
            status: 'SUCCESS',
            elapsedMs: sw.elapsedMilliseconds,
          ),
        );
      }

      if (step == 'scanFood API') {
        debugPrint(
          '🟢 [$feature] scanFood API END          ${sw.elapsedMilliseconds} ms',
        );
      } else {
        debugPrint(
          '🟢 [$feature] ${step.padRight(25)} ${sw.elapsedMilliseconds} ms',
        );
      }

      return res;
    } catch (e) {
      sw.stop();
      final errorMsg = e.toString().replaceFirst('Exception: ', '').trim();

      if (session != null) {
        session.steps.add(
          PerfStep(
            step: step,
            status: 'FAILED',
            elapsedMs: sw.elapsedMilliseconds,
            error: errorMsg,
          ),
        );
      }

      if (step == 'scanFood API') {
        debugPrint('❌ [$feature] scanFood API FAILED       ${sw.elapsedMilliseconds} ms');
      } else {
        debugPrint('🔴 [$feature] $step Failed');
        debugPrint('      Reason: $errorMsg');
      }

      rethrow;
    }
  }

  /// Tracks the execution time of a synchronous action in the active session.
  static T trackSync<T>(String feature, String step, T Function() action) {
    final sw = Stopwatch()..start();
    final session = _sessions[feature];
    try {
      final res = action();
      sw.stop();

      if (session != null) {
        session.steps.add(
          PerfStep(
            step: step,
            status: 'SUCCESS',
            elapsedMs: sw.elapsedMilliseconds,
          ),
        );
      }

      debugPrint(
        '🟢 [$feature] ${step.padRight(25)} ${sw.elapsedMilliseconds} ms',
      );
      return res;
    } catch (e) {
      sw.stop();
      final errorMsg = e.toString().replaceFirst('Exception: ', '').trim();

      if (session != null) {
        session.steps.add(
          PerfStep(
            step: step,
            status: 'FAILED',
            elapsedMs: sw.elapsedMilliseconds,
            error: errorMsg,
          ),
        );
      }

      debugPrint('🔴 [$feature] $step Failed');
      debugPrint('      Reason: $errorMsg');
      rethrow;
    }
  }

  /// Logs a manual trace event timing.
  static void log(String feature, String step, int elapsedMs) {
    final session = _sessions[feature];
    if (session != null) {
      session.steps.add(
        PerfStep(step: step, status: 'SUCCESS', elapsedMs: elapsedMs),
      );
    }

    debugPrint('🟢 [$feature] ${step.padRight(25)} $elapsedMs ms');
  }

  /// Ends the active session and writes the final trace JSON object to the log file.
  static Future<void> endSession(
    String feature, {
    String status = 'SUCCESS',
    String? errorStep,
    String? error,
  }) async {
    final session = _sessions[feature];
    if (session == null) return;

    session.stopwatch.stop();
    final totalMs = session.stopwatch.elapsedMilliseconds;

    final endedAt = DateTime.now();
    final traceObj = {
      'trace_id': session.traceId,
      'feature': feature,
      'status': status,
      'started_at': session.startedAt.toUtc().toIso8601String(),
      'ended_at': endedAt.toUtc().toIso8601String(),
      'total_elapsed_ms': totalMs,
      if (errorStep != null) 'failed_step': errorStep,
      if (error != null) 'error': error,
      'steps': session.steps.map((s) => s.toJson()).toList(),
    };

    // Console visual output
    if (status == 'SUCCESS') {
      debugPrint('✅ [$feature] TOTAL FLOW               $totalMs ms\n');
    } else {
      if (errorStep != null) {
        debugPrint('🔴 [$feature] $errorStep Failed');
      }
      if (error != null) {
        debugPrint('      Reason: $error');
      }
      debugPrint('❌ [$feature] TOTAL FLOW FAILED        $totalMs ms\n');
    }

    // Save trace object to perf_logs.json
    try {
      final file = await _file;
      await file.writeAsString(
        '${jsonEncode(traceObj)}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (e) {
      debugPrint('[PERF_LOGGER] Error writing log file: $e');
    }

    // Clear active session
    _sessions.remove(feature);
  }

  /// Reads and parses all the logged entries from the JSON log file.
  static Future<List<Map<String, dynamic>>> getLogs() async {
    try {
      final file = await _file;
      if (!await file.exists()) return [];

      final lines = await file.readAsLines();
      return lines
          .map((line) {
            try {
              if (line.trim().isEmpty) return null;
              return jsonDecode(line) as Map<String, dynamic>;
            } catch (_) {
              return null;
            }
          })
          .whereType<Map<String, dynamic>>()
          .toList();
    } catch (e) {
      debugPrint('[PERF_LOGGER] Error reading log file: $e');
      return [];
    }
  }

  /// Retrieves the exact path of the log file on the device.
  static Future<String> getLogPath() async {
    final file = await _file;
    return file.path;
  }

  /// Clears all logs from the file.
  static Future<void> clearLogs() async {
    try {
      final file = await _file;
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('[PERF_LOGGER] Error clearing logs: $e');
    }
  }
}
