import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/run_challenge_store.dart';

const runGreen = Color(0xFF12D86D);
const runSurface = Color(0xFFEDFCEF);
const runForest = Color(0xFF075632);
const runMapColor = Color(0xFFD9F5E3);

class RunRoutePreview extends StatelessWidget {
  const RunRoutePreview({
    super.key,
    this.route = const [],
    this.place,
    this.zone,
    this.height = 164,
    this.allowStreetMap = true,
    this.showMapGeography = true,
    this.cache,
  });
  final List<List<RunCoordinate>> route;
  final RunPlace? place;
  final RunPrivacyZone? zone;
  final double height;
  final bool allowStreetMap;
  final bool showMapGeography;
  final RunRouteCache? cache;

  @override
  Widget build(BuildContext context) {
    final nativeCenter = zone?.center ?? place?.coordinate;
    final canUseMap =
        showMapGeography &&
        allowStreetMap &&
        nativeCenter != null &&
        Theme.of(context).platform == TargetPlatform.iOS;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: SizedBox(
          width: double.infinity,
          height: height,
          child: ColoredBox(
            color: showMapGeography ? runMapColor : runSurface,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (canUseMap)
                  _NativeMap(
                    key: ValueKey(
                      '${nativeCenter.latitude}:${nativeCenter.longitude}:${zone?.radius}',
                    ),
                    center: nativeCenter,
                    radius: zone?.radius ?? 150,
                  ),
                CustomPaint(
                  painter: RunRoutePainter(
                    route,
                    place: place,
                    zone: zone,
                    cache: cache,
                  ),
                ),
                if (route.isEmpty && place == null && zone == null)
                  const Center(
                    child: Text(
                      'Your route appears after the run',
                      style: TextStyle(color: runForest),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NativeMap extends StatefulWidget {
  const _NativeMap({super.key, required this.center, required this.radius});
  final RunCoordinate center;
  final int radius;

  @override
  State<_NativeMap> createState() => _NativeMapState();
}

class _NativeMapState extends State<_NativeMap> {
  late final _image = _load();

  Future<Uint8List?> _load() async {
    try {
      return await const MethodChannel(
        'app.healthtribe/run_map',
      ).invokeMethod<Uint8List>('snapshot', {
        'latitude': widget.center.latitude,
        'longitude': widget.center.longitude,
        'meters': (widget.radius * 5).toDouble(),
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _image,
    builder: (context, result) {
      final bytes = result.data;
      return bytes == null
          ? const SizedBox.shrink()
          : Image.memory(bytes, fit: BoxFit.cover);
    },
  );
}

/// Freeze the geographic centre while exploring. Double tap to follow again.
class LiveRunMap extends StatefulWidget {
  const LiveRunMap(this.route, {super.key, this.showMapGeography = true});
  final List<List<RunCoordinate>> route;
  final bool showMapGeography;
  @override
  State<LiveRunMap> createState() => _LiveRunMapState();
}

class _LiveRunMapState extends State<LiveRunMap> {
  final _cache = RunRouteCache();

  @override
  void didUpdateWidget(covariant LiveRunMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showMapGeography != oldWidget.showMapGeography) {
      anchor = null;
      pan = Offset.zero;
      zoom = initial = 1;
    }
  }
  RunCoordinate? anchor;
  Offset pan = Offset.zero;
  double zoom = 1, initial = 1;
  @override
  Widget build(BuildContext context) {
    final legs = widget.route.where((leg) => leg.isNotEmpty).toList();
    if (legs.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: 'Live route. Drag or pinch to explore. Double tap to follow.',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: () => setState(() {
          anchor = null;
          pan = Offset.zero;
        }),
        onScaleStart: (_) {
          initial = zoom;
        },
        onScaleUpdate: (event) => setState(() {
          final next = (initial * event.scale).clamp(.02, 8.0);
          pan = pan * (next / zoom);
          zoom = next;
          if (event.pointerCount == 1) {
            anchor ??= legs.last.last;
            pan += event.focalPointDelta;
          }
        }),
        child: RepaintBoundary(
          child: ClipRect(
            child: CustomPaint(
              painter: RunRoutePainter(
                legs,
                center: widget.showMapGeography ? (anchor ?? legs.last.last) : null,
                pan: pan,
                zoom: zoom,
                cache: _cache,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bounded-window iterative Ramer-Douglas-Peucker display simplification.
/// Guarantees linear worst-case time O(N) even on 20,000+ oscillating fixes,
/// while preserving authoritative raw GPS coordinates untouched.
List<Offset> simplifyOffsetsRdp(List<Offset> points, double tolerance) {
  final n = points.length;
  if (n <= 2 || tolerance <= 0) return points;
  const chunkSize = 256;
  final result = <Offset>[];
  for (var base = 0; base < n; base += chunkSize - 1) {
    final limit = math.min(n, base + chunkSize);
    final chunk = points.sublist(base, limit);
    final simplified = _simplifyChunkRdp(chunk, tolerance);
    if (result.isNotEmpty && simplified.isNotEmpty) {
      result.addAll(simplified.skip(1));
    } else {
      result.addAll(simplified);
    }
    if (limit == n) break;
  }
  return result;
}

List<Offset> _simplifyChunkRdp(List<Offset> points, double tolerance) {
  final n = points.length;
  if (n <= 2) return points;
  final keep = List<bool>.filled(n, false);
  keep[0] = true;
  keep[n - 1] = true;
  final stack = <(int, int)>[(0, n - 1)];
  final tolSq = tolerance * tolerance;

  while (stack.isNotEmpty) {
    final (start, end) = stack.removeLast();
    if (end <= start + 1) continue;
    final a = points[start];
    final b = points[end];
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final lenSq = dx * dx + dy * dy;

    var maxDistSq = 0.0;
    var index = -1;
    for (var i = start + 1; i < end; i++) {
      final p = points[i];
      final double distSq;
      if (lenSq == 0) {
        final px = p.dx - a.dx;
        final py = p.dy - a.dy;
        distSq = px * px + py * py;
      } else {
        final t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / lenSq;
        final projX = a.dx + t * dx;
        final projY = a.dy + t * dy;
        final px = p.dx - projX;
        final py = p.dy - projY;
        distSq = px * px + py * py;
      }
      if (distSq > maxDistSq) {
        maxDistSq = distSq;
        index = i;
      }
    }
    if (index != -1 && maxDistSq > tolSq) {
      keep[index] = true;
      stack.add((start, index));
      stack.add((index, end));
    }
  }

  return [
    for (var i = 0; i < n; i++)
      if (keep[i]) points[i],
  ];
}

class CachedRoutePaths {
  const CachedRoutePaths({
    required this.segments,
    required this.start,
    required this.end,
    this.renderedVertexCount = 0,
  });
  final List<Path> segments;
  final Offset start;
  final Offset end;
  final int renderedVertexCount;
}

class RunRouteCache {
  int _legCount = -1;
  int _pointCount = -1;
  RunCoordinate? _firstPoint;
  RunCoordinate? _lastPoint;
  Size? _size;
  RunCoordinate? _center;
  Offset? _pan;
  double? _zoom;
  CachedRoutePaths? _paths;

  // World-space incremental geometry cache (meters relative to _firstPoint, y inverted for screen).
  final List<List<Offset>> _worldLegs = [];
  final List<List<Offset>> _simplifiedWorldLegs = [];
  final List<int> _simplifiedSourceLength = [];
  double? _simplifiedTolerance;
  double _worldMinX = 0;
  double _worldMaxX = 0;
  double _worldMinY = 0;
  double _worldMaxY = 0;

  @visibleForTesting
  int recomputeCount = 0;

  void _rebuildWorldAndSimplify(
    List<List<RunCoordinate>> route,
    RunCoordinate origin,
    double tolerance,
  ) {
    final canAppend =
        _firstPoint == origin &&
        _worldLegs.isNotEmpty &&
        route.where((l) => l.isNotEmpty).length >= _worldLegs.length;

    if (!canAppend) {
      _worldLegs.clear();
      _simplifiedWorldLegs.clear();
      _simplifiedSourceLength.clear();
      _worldMinX = double.infinity;
      _worldMaxX = -double.infinity;
      _worldMinY = double.infinity;
      _worldMaxY = -double.infinity;

      for (final leg in route) {
        if (leg.isEmpty) continue;
        final pts = <Offset>[];
        for (final p in leg) {
          final off = p.offsetFrom(origin);
          final w = Offset(off.x, -off.y);
          pts.add(w);
          if (w.dx < _worldMinX) _worldMinX = w.dx;
          if (w.dx > _worldMaxX) _worldMaxX = w.dx;
          if (w.dy < _worldMinY) _worldMinY = w.dy;
          if (w.dy > _worldMaxY) _worldMaxY = w.dy;
        }
        _worldLegs.add(pts);
        _simplifiedWorldLegs.add(
          pts.length > 150 ? simplifyOffsetsRdp(pts, tolerance) : pts,
        );
        _simplifiedSourceLength.add(pts.length);
      }
      _simplifiedTolerance = tolerance;
      return;
    }

    // Incremental append path: only project newly added legs/points!
    final nonEmptyLegs = [for (final l in route) if (l.isNotEmpty) l];
    final prevLegCount = _worldLegs.length;
    for (var l = prevLegCount - 1; l < nonEmptyLegs.length; l++) {
      final src = nonEmptyLegs[l];
      if (l >= _worldLegs.length) {
        final pts = <Offset>[];
        for (final p in src) {
          final off = p.offsetFrom(origin);
          final w = Offset(off.x, -off.y);
          pts.add(w);
          if (w.dx < _worldMinX) _worldMinX = w.dx;
          if (w.dx > _worldMaxX) _worldMaxX = w.dx;
          if (w.dy < _worldMinY) _worldMinY = w.dy;
          if (w.dy > _worldMaxY) _worldMaxY = w.dy;
        }
        _worldLegs.add(pts);
        _simplifiedWorldLegs.add(
          pts.length > 150 ? simplifyOffsetsRdp(pts, tolerance) : pts,
        );
        _simplifiedSourceLength.add(pts.length);
      } else {
        final dst = _worldLegs[l];
        final startIdx = dst.length;
        if (src.length > startIdx) {
          for (var i = startIdx; i < src.length; i++) {
            final off = src[i].offsetFrom(origin);
            final w = Offset(off.x, -off.y);
            dst.add(w);
            if (w.dx < _worldMinX) _worldMinX = w.dx;
            if (w.dx > _worldMaxX) _worldMaxX = w.dx;
            if (w.dy < _worldMinY) _worldMinY = w.dy;
            if (w.dy > _worldMaxY) _worldMaxY = w.dy;
          }
          if (dst.length <= 150) {
            _simplifiedWorldLegs[l] = dst;
            _simplifiedSourceLength[l] = dst.length;
          } else if (dst.length - _simplifiedSourceLength[l] >= 32) {
            _simplifiedWorldLegs[l] = simplifyOffsetsRdp(dst, tolerance);
            _simplifiedSourceLength[l] = dst.length;
          } else {
            // O(1) tail append between periodic RDP passes.
            final tail = _simplifiedWorldLegs[l];
            if (identical(tail, dst)) {
              _simplifiedWorldLegs[l] = simplifyOffsetsRdp(dst, tolerance);
              _simplifiedSourceLength[l] = dst.length;
            } else {
              for (var i = startIdx; i < dst.length; i++) {
                tail.add(dst[i]);
              }
            }
          }
        }
      }
    }
    if (_simplifiedTolerance != tolerance) {
      for (var i = 0; i < _worldLegs.length; i++) {
        _simplifiedWorldLegs[i] = _worldLegs[i].length > 150
            ? simplifyOffsetsRdp(_worldLegs[i], tolerance)
            : _worldLegs[i];
        _simplifiedSourceLength[i] = _worldLegs[i].length;
      }
      _simplifiedTolerance = tolerance;
    }
  }

  CachedRoutePaths? resolve(
    List<List<RunCoordinate>> route,
    Size size,
    RunCoordinate? center,
    Offset pan,
    double zoom,
  ) {
    var legCount = 0;
    var pointCount = 0;
    RunCoordinate? first;
    RunCoordinate? last;
    for (final leg in route) {
      if (leg.isEmpty) continue;
      legCount++;
      pointCount += leg.length;
      first ??= leg.first;
      last = leg.last;
    }
    if (pointCount < 2 || first == null || last == null) return null;

    if (_paths != null &&
        _legCount == legCount &&
        _pointCount == pointCount &&
        _firstPoint == first &&
        _lastPoint == last &&
        _size == size &&
        _center == center &&
        _pan == pan &&
        _zoom == zoom) {
      return _paths;
    }

    recomputeCount++;
    final tolerance = (2.0 / zoom.clamp(0.1, 8.0)).clamp(0.5, 12.0);
    _rebuildWorldAndSimplify(route, first, tolerance);

    late final Offset Function(Offset world) project;
    if (center != null) {
      final centerOff = center.offsetFrom(first);
      final centerWorld = Offset(centerOff.x, -centerOff.y);
      final screenCenter = size.center(pan);
      project = (Offset w) => screenCenter + (w - centerWorld) * zoom;
    } else {
      final scale = math.min(
        (size.width - 36) / math.max(1, _worldMaxX - _worldMinX),
        (size.height - 36) / math.max(1, _worldMaxY - _worldMinY),
      );
      final midX = (_worldMinX + _worldMaxX) / 2;
      final midY = (_worldMinY + _worldMaxY) / 2;
      final factor = scale * zoom;
      final halfW = size.width / 2 + pan.dx;
      final halfH = size.height / 2 + pan.dy;
      project = (Offset w) => Offset(
        halfW + (w.dx - midX) * factor,
        halfH + (w.dy - midY) * factor,
      );
    }

    final segments = <Path>[];
    var renderedVertices = 0;
    for (final leg in _simplifiedWorldLegs) {
      if (leg.length <= 1) continue;
      final startPt = project(leg.first);
      final path = Path()..moveTo(startPt.dx, startPt.dy);
      renderedVertices++;
      for (var i = 1; i < leg.length; i++) {
        final pixel = project(leg[i]);
        path.lineTo(pixel.dx, pixel.dy);
        renderedVertices++;
      }
      segments.add(path);
    }

    final lastWorld = _worldLegs.last.last;
    _legCount = legCount;
    _pointCount = pointCount;
    _firstPoint = first;
    _lastPoint = last;
    _size = size;
    _center = center;
    _pan = pan;
    _zoom = zoom;
    _paths = CachedRoutePaths(
      segments: segments,
      start: project(_worldLegs.first.first),
      end: project(lastWorld),
      renderedVertexCount: renderedVertices,
    );
    return _paths;
  }
}

class RunRoutePainter extends CustomPainter {
  const RunRoutePainter(
    this.route, {
    this.place,
    this.zone,
    this.center,
    this.pan = Offset.zero,
    this.zoom = 1,
    this.cache,
  });
  final RunCoordinate? center;
  final Offset pan;
  final double zoom;
  final List<List<RunCoordinate>> route;
  final RunPlace? place;
  final RunPrivacyZone? zone;
  final RunRouteCache? cache;

  @override
  void paint(Canvas canvas, Size size) {
    final activeCache = cache ?? RunRouteCache();
    final cached = activeCache.resolve(route, size, center, pan, zoom);
    if (cached == null) {
      if (place == null && zone == null) return;
      final middle = size.center(Offset.zero);
      final radius = math.min(size.width, size.height) * .2;
      canvas.drawCircle(
        middle,
        radius,
        Paint()..color = runGreen.withValues(alpha: .35),
      );
      canvas.drawCircle(
        middle,
        radius,
        Paint()
          ..color = runForest
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(middle, 4, Paint()..color = runForest);
      return;
    }

    final line = Paint()
      ..color = runForest
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final path in cached.segments) {
      canvas.drawPath(path, line);
    }
    canvas.drawCircle(cached.start, 5.5, Paint()..color = runGreen);
    canvas.drawCircle(cached.end, 5.5, Paint()..color = runForest);
  }

  @override
  bool shouldRepaint(covariant RunRoutePainter oldDelegate) =>
      oldDelegate.center != center ||
      oldDelegate.pan != pan ||
      oldDelegate.zoom != zoom ||
      oldDelegate.route != route ||
      oldDelegate.place != place ||
      oldDelegate.zone != zone;
}

/// Only the already-filtered share route is used to build this image.
Future<Uint8List> renderRunPost(
  RecordedRun run,
  List<List<RunCoordinate>> shared,
) async {
  const size = Size(600, 300);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = runSurface);
  void text(String value, Offset offset, double fontSize, {bool bold = false}) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: runForest,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 552);
    painter.paint(canvas, offset);
  }

  text('RUN YOUR WAY', const Offset(24, 19), 17, bold: true);
  text(runDistance(run.meters), const Offset(24, 44), 39, bold: true);
  text(
    '${runTime(run.elapsed)} duration  ·  ${runPace(run.meters, run.elapsed)} avg pace',
    const Offset(24, 98),
    20,
  );
  final panel = RRect.fromRectAndRadius(
    const Rect.fromLTWH(24, 136, 552, 141),
    const Radius.circular(12),
  );
  canvas.drawRRect(panel, Paint()..color = runMapColor);
  if (shared.isNotEmpty) {
    canvas.save();
    canvas.translate(24, 136);
    RunRoutePainter(shared).paint(canvas, const Size(552, 141));
    canvas.restore();
  } else {
    text('Route hidden for privacy', const Offset(44, 192), 22, bold: true);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(600, 300);
  picture.dispose();
  try {
    return (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}
