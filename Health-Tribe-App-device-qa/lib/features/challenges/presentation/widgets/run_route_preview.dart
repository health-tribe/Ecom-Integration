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

class _CachedRoutePaths {
  const _CachedRoutePaths({
    required this.segments,
    required this.start,
    required this.end,
  });
  final List<Path> segments;
  final Offset start;
  final Offset end;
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
  _CachedRoutePaths? _paths;
  @visibleForTesting
  int recomputeCount = 0;

  _CachedRoutePaths? resolve(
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
    late final Offset Function(RunCoordinate) at;
    if (center != null) {
      at = (RunCoordinate point) {
        final delta = point.offsetFrom(center);
        return size.center(pan) + Offset(delta.x, -delta.y) * zoom;
      };
    } else {
      var minX = double.infinity;
      var maxX = -double.infinity;
      var minY = double.infinity;
      var maxY = -double.infinity;
      for (final leg in route) {
        for (final p in leg) {
          final off = p.offsetFrom(first);
          if (off.x < minX) minX = off.x;
          if (off.x > maxX) maxX = off.x;
          if (off.y < minY) minY = off.y;
          if (off.y > maxY) maxY = off.y;
        }
      }
      final scale = math.min(
        (size.width - 36) / math.max(1, maxX - minX),
        (size.height - 36) / math.max(1, maxY - minY),
      );
      final midX = (minX + maxX) / 2;
      final midY = (minY + maxY) / 2;
      at = (RunCoordinate point) {
        final p = point.offsetFrom(first!);
        return Offset(
          size.width / 2 + (p.x - midX) * scale * zoom + pan.dx,
          size.height / 2 - (p.y - midY) * scale * zoom + pan.dy,
        );
      };
    }

    final segments = <Path>[];
    for (final leg in route) {
      if (leg.length <= 1) continue;
      final startPt = at(leg.first);
      final path = Path()..moveTo(startPt.dx, startPt.dy);
      for (var i = 1; i < leg.length; i++) {
        final pixel = at(leg[i]);
        path.lineTo(pixel.dx, pixel.dy);
      }
      segments.add(path);
    }

    _legCount = legCount;
    _pointCount = pointCount;
    _firstPoint = first;
    _lastPoint = last;
    _size = size;
    _center = center;
    _pan = pan;
    _zoom = zoom;
    _paths = _CachedRoutePaths(
      segments: segments,
      start: at(first),
      end: at(last),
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
