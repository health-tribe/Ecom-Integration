import 'dart:developer' as dev;
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Minimal, strictly [kProfileMode]-gated performance probe for Phase 9/9A
/// physical-device benchmarking. Compiles to no-ops in release and test modes.
class PerfProbe {
  PerfProbe._();

  static final Stopwatch _sw = Stopwatch();
  static bool _initialized = false;
  static bool _timingsInstalled = false;
  static bool _firstRasterLogged = false;
  static final Set<String> _markedOnce = <String>{};

  static int _httpSeq = 0;
  static int _inflight = 0;
  static int _peakInflight = 0;
  static final Map<int, _HttpSpan> _activeHttp = <int, _HttpSpan>{};

  static final List<double> _uiMs = <double>[];
  static final List<double> _rasterMs = <double>[];
  static int _uiMissed16 = 0;
  static int _rasterMissed16 = 0;
  static int _totalMissed16 = 0;

  static int get elapsedMs => kProfileMode ? _sw.elapsedMilliseconds : 0;

  static void init() {
    if (!kProfileMode || _initialized) return;
    _initialized = true;
    _sw.start();
    mark('main_start');
  }

  static void installFrameTimings() {
    if (!kProfileMode || _timingsInstalled) return;
    _timingsInstalled = true;
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
  }

  static void _onFrameTimings(List<FrameTiming> timings) {
    if (!kProfileMode) return;
    for (final t in timings) {
      if (!_firstRasterLogged) {
        _firstRasterLogged = true;
        final buildMs = t.buildDuration.inMicroseconds / 1000.0;
        final rasterMs = t.rasterDuration.inMicroseconds / 1000.0;
        final totalMs = t.totalSpan.inMicroseconds / 1000.0;
        mark(
          'first_raster_frame',
          'build=${buildMs.toStringAsFixed(2)}ms raster=${rasterMs.toStringAsFixed(2)}ms total=${totalMs.toStringAsFixed(2)}ms',
        );
      }
      final ui = t.buildDuration.inMicroseconds / 1000.0;
      final raster = t.rasterDuration.inMicroseconds / 1000.0;
      final total = t.totalSpan.inMicroseconds / 1000.0;
      _uiMs.add(ui);
      _rasterMs.add(raster);
      if (ui > 16.67) _uiMissed16++;
      if (raster > 16.67) _rasterMissed16++;
      if (total > 16.67) _totalMissed16++;
      if (_uiMs.length >= 60) {
        flushFrames();
      }
    }
  }

  static void flushFrames() {
    if (!kProfileMode || _uiMs.isEmpty) return;
    final uiSorted = List<double>.from(_uiMs)..sort();
    final rasterSorted = List<double>.from(_rasterMs)..sort();
    final n = uiSorted.length;
    final uiP50 = _percentile(uiSorted, 0.50);
    final uiP90 = _percentile(uiSorted, 0.90);
    final uiMax = uiSorted.last;
    final rP50 = _percentile(rasterSorted, 0.50);
    final rP90 = _percentile(rasterSorted, 0.90);
    final rMax = rasterSorted.last;
    debugPrint(
      '[HT_PERF] FRAME_BATCH n=$n '
      'ui_p50=${uiP50.toStringAsFixed(2)} ui_p90=${uiP90.toStringAsFixed(2)} ui_max=${uiMax.toStringAsFixed(2)} '
      'raster_p50=${rP50.toStringAsFixed(2)} raster_p90=${rP90.toStringAsFixed(2)} raster_max=${rMax.toStringAsFixed(2)} '
      'ui_missed16=$_uiMissed16 raster_missed16=$_rasterMissed16 total_missed16=$_totalMissed16 t=${_sw.elapsedMilliseconds}ms',
    );
    _uiMs.clear();
    _rasterMs.clear();
    _uiMissed16 = 0;
    _rasterMissed16 = 0;
    _totalMissed16 = 0;
  }

  static double _percentile(List<double> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final idx = math.min(sorted.length - 1, math.max(0, (p * (sorted.length - 1)).round()));
    return sorted[idx];
  }

  static void mark(String milestone, [String? detail]) {
    if (!kProfileMode) return;
    if (!_sw.isRunning) _sw.start();
    dev.Timeline.instantSync('HT:$milestone');
    final wall = DateTime.now().millisecondsSinceEpoch;
    final suffix = (detail != null && detail.isNotEmpty) ? ' $detail' : '';
    debugPrint(
      '[HT_PERF] MILESTONE $milestone t=${_sw.elapsedMilliseconds}ms wall=$wall$suffix',
    );
  }

  static void markOnce(String milestone, [String? detail]) {
    if (!kProfileMode) return;
    if (_markedOnce.add(milestone)) {
      mark(milestone, detail);
    }
  }

  static int httpStart() {
    if (!kProfileMode) return 0;
    if (!_sw.isRunning) _sw.start();
    final id = ++_httpSeq;
    _inflight++;
    if (_inflight > _peakInflight) {
      _peakInflight = _inflight;
    }
    _activeHttp[id] = _HttpSpan(
      startMs: _sw.elapsedMilliseconds,
      inflightAtStart: _inflight,
    );
    return id;
  }

  static void httpEnd(
    int id, {
    required String method,
    required String url,
    required int? statusCode,
    required bool cacheHit,
    required String source,
  }) {
    if (!kProfileMode || id == 0) return;
    final span = _activeHttp.remove(id);
    if (span == null) return; // Already ended (prevents double-decrement).
    if (_inflight > 0) _inflight--;
    final startMs = span.startMs;
    final durMs = _sw.elapsedMilliseconds - startMs;
    final path = _sanitizePath(url);
    debugPrint(
      '[HT_PERF] HTTP id=$id method=${method.toUpperCase()} path=$path '
      'start=${startMs}ms dur=${durMs}ms status=${statusCode ?? -1} '
      'cache=$cacheHit source=$source inflight=${span.inflightAtStart} peak=$_peakInflight',
    );
  }

  static String _sanitizePath(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return 'invalid_uri';
    return uri.path.isEmpty ? '/' : uri.path;
  }
}

class _HttpSpan {
  final int startMs;
  final int inflightAtStart;
  const _HttpSpan({required this.startMs, required this.inflightAtStart});
}
