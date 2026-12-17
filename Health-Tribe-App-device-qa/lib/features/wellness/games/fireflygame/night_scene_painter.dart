import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Renders the complete night firefly meditation scene.
///
/// [breathProgress] – 0.0..1.0 position in the 16.8s breathing cycle
/// [fireflyFloatOffsets] – list of float animation values for each firefly
/// [isPlaying] – whether the breathing animation is active
class NightScenePainter extends CustomPainter {
  final double breathProgress;
  final List<double> fireflyFloatOffsets;
  final bool isPlaying;

  NightScenePainter({
    required this.breathProgress,
    required this.fireflyFloatOffsets,
    required this.isPlaying,
  });

  // The original SVG viewBox is -100,-75 to 900,675
  // We map everything into that coordinate space then scale to canvas.
  static const double _vbX = -100;
  static const double _vbY = -75;
  static const double _vbW = 1000;
  static const double _vbH = 750;

  @override
  void paint(Canvas canvas, Size size) {
    // Strictly clip drawing to screen bounds so elements never bleed onto previous route during back swipe
    canvas.clipRect(Offset.zero & size);

    // Fill entire screen bounds with deep night color
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF05050A),
    );

    // Compute scale/translate with a softer cover fit so tall phones do not
    // crop the side fireflies too aggressively.
    final scaleX = size.width / _vbW;
    final scaleY = size.height / _vbH;
    final coverScale = max(scaleX, scaleY);
    final containScale = min(scaleX, scaleY);
    final scale = coverScale - ((coverScale - containScale) * 0.35);
    final dx = (size.width - _vbW * scale) / 2 - _vbX * scale;
    final dy = (size.height - _vbH * scale) * 0.9 - _vbY * scale;

    canvas.save();
    canvas.translate(dx, dy);
    canvas.scale(scale);

    _drawSky(canvas);
    _drawStars(canvas);
    _drawDistantHills(canvas);
    _drawMoon(canvas);
    _drawBackgroundGrass(canvas);
    _drawMasonJar(canvas);
    _drawMidgroundGrass(canvas);
    _drawFreeFireflies(canvas);
    _drawForegroundGrass(canvas);
    _drawFrontGrass(canvas);
    _drawBottomShadow(canvas);
    if (isPlaying) _drawBreathText(canvas);

    canvas.restore();
  }

  // ───────── SKY ─────────
  void _drawSky(Canvas canvas) {
    const topExtension = 180.0;
    final rect = Rect.fromLTWH(
      _vbX,
      _vbY - 25 - topExtension,
      _vbW,
      _vbH + 100 + topExtension,
    );
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Color(0xFF0B0D26), Color(0xFF141740), Color(0xFF1D225E)],
    );
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
  }

  // ───────── STARS ─────────
  static const List<_Star> _cachedStars = [
    _Star(100, 80, 1.5, 0.8),
    _Star(250, 40, 1.0, 0.5),
    _Star(320, 150, 2.0, 0.7),
    _Star(500, 90, 1.0, 0.4),
    _Star(650, 180, 1.5, 0.6),
    _Star(80, 220, 1.0, 0.9),
    _Star(720, 70, 2.0, 0.8),
    _Star(410, 30, 1.0, 0.5),
    _Star(-50, 50, 1.5, 0.6),
    _Star(-20, -20, 1.0, 0.8),
    _Star(850, 100, 2.0, 0.5),
    _Star(900, 10, 1.0, 0.9),
    _Star(400, -40, 1.5, 0.7),
  ];

  void _drawStars(Canvas canvas) {
    for (final s in _cachedStars) {
      canvas.drawCircle(
        Offset(s.x, s.y),
        s.r,
        Paint()..color = Colors.white.withOpacity(s.opacity),
      );
    }
  }

  // ───────── DISTANT HILLS ─────────
  static List<Path> _buildDistantHills() {
    return [
      Path()
        ..moveTo(-150, 180)
        ..quadraticBezierTo(-100, 140, -50, 160)
        ..quadraticBezierTo(0, 130, 50, 150)
        ..lineTo(50, 200)
        ..lineTo(-150, 200)
        ..close(),
      Path()
        ..moveTo(-30, 160)
        ..quadraticBezierTo(20, 120, 70, 140)
        ..quadraticBezierTo(120, 90, 180, 120)
        ..quadraticBezierTo(240, 100, 280, 150)
        ..quadraticBezierTo(290, 180, 280, 200)
        ..lineTo(-30, 200)
        ..close(),
      Path()
        ..moveTo(520, 200)
        ..quadraticBezierTo(550, 150, 620, 170)
        ..quadraticBezierTo(680, 130, 750, 160)
        ..quadraticBezierTo(800, 140, 840, 180)
        ..lineTo(840, 200)
        ..close(),
      Path()
        ..moveTo(800, 190)
        ..quadraticBezierTo(850, 150, 900, 170)
        ..lineTo(900, 200)
        ..lineTo(800, 200)
        ..close(),
    ];
  }

  static Path _buildDistantPeak() {
    return Path()
      ..moveTo(620, 90)
      ..quadraticBezierTo(660, 50, 710, 70)
      ..quadraticBezierTo(760, 30, 810, 60)
      ..quadraticBezierTo(840, 50, 860, 90)
      ..close();
  }

  static final List<Path> _cachedDistantHills = _buildDistantHills();
  static final Path _cachedDistantPeak = _buildDistantPeak();

  void _drawDistantHills(Canvas canvas) {
    final paint = Paint()..color = const Color(0xFF1A1C40).withOpacity(0.9);
    for (final path in _cachedDistantHills) {
      canvas.drawPath(path, paint);
    }
    final peakPaint = Paint()..color = const Color(0xFF1A1C40).withOpacity(0.54);
    canvas.drawPath(_cachedDistantPeak, peakPaint);
  }

  // ───────── MOON ─────────
  void _drawMoon(Canvas canvas) {
    canvas.save();
    canvas.translate(750, 50);

    // Outer glow
    final glowPaint = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas.drawCircle(
      Offset.zero,
      50,
      glowPaint..color = const Color(0xFFFFFCE0).withOpacity(0.3),
    );

    // Moon body
    canvas.drawCircle(
      Offset.zero,
      40,
      Paint()..color = const Color(0xFFFFFCE0),
    );

    // Craters
    canvas.drawCircle(
      const Offset(-12, -8),
      7,
      Paint()..color = const Color(0xFFE6E3C1).withOpacity(0.7),
    );
    canvas.drawCircle(
      const Offset(8, 12),
      10,
      Paint()..color = const Color(0xFFE6E3C1).withOpacity(0.6),
    );
    canvas.drawCircle(
      const Offset(-4, 18),
      4,
      Paint()..color = const Color(0xFFE6E3C1).withOpacity(0.5),
    );
    canvas.drawCircle(
      const Offset(16, -4),
      6,
      Paint()..color = const Color(0xFFE6E3C1).withOpacity(0.8),
    );

    canvas.restore();
  }

  // ───────── MASON JAR WITH FIREFLIES ─────────
  void _drawMasonJar(Canvas canvas) {
    canvas.save();
    // Match the original SVG transform: translate(400,325) rotate(-12)
    canvas.translate(400, 325);
    canvas.rotate(-12 * pi / 180);
    canvas.translate(-400, -325);

    // Jar body (subtle glass tint)
    final jarPath = Path()
      ..moveTo(305, 180)
      ..lineTo(495, 180)
      ..cubicTo(495, 200, 530, 220, 530, 260)
      ..lineTo(520, 450)
      ..cubicTo(515, 480, 480, 490, 400, 490)
      ..cubicTo(320, 490, 285, 480, 280, 450)
      ..lineTo(270, 260)
      ..cubicTo(270, 220, 305, 200, 305, 180)
      ..close();

    canvas.drawPath(
      jarPath,
      Paint()..color = const Color(0x0D96B4FF), // rgba(150,180,255,0.05)
    );
    canvas.drawPath(
      jarPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xFF7382A6)
        ..strokeWidth = 2,
    );

    // Draw fireflies inside jar (4 inside jar)
    final jarFireflies = <_JarFirefly>[
      _JarFirefly(320, 420, 0.7, 0), // glow-seq-1
      _JarFirefly(450, 360, 0.75, 1), // glow-seq-2
      _JarFirefly(350, 270, 0.8, 2), // glow-seq-3
      _JarFirefly(440, 230, 0.85, 3), // glow-seq-4
    ];

    for (int i = 0; i < jarFireflies.length; i++) {
      final ff = jarFireflies[i];
      final floatIdx = i % fireflyFloatOffsets.length;
      final floatOff = fireflyFloatOffsets[floatIdx];
      _drawFirefly(
        canvas,
        ff.x,
        ff.y + floatOff * 15,
        ff.scale,
        _getGlowOpacity(ff.glowIndex),
      );
    }

    // Jar glass reflections (streaks)
    final streakPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    // Left edge highlight
    streakPaint
      ..color = const Color(0x80C8DCFF)
      ..strokeWidth = 6;
    final leftStreak = Path()
      ..moveTo(285, 270)
      ..cubicTo(290, 350, 295, 430, 310, 470);
    canvas.drawPath(leftStreak, streakPaint);

    // Right edge highlight
    streakPaint
      ..color = const Color(0x4DC8DCFF)
      ..strokeWidth = 4;
    final rightStreak = Path()
      ..moveTo(515, 270)
      ..cubicTo(510, 350, 505, 430, 490, 470);
    canvas.drawPath(rightStreak, streakPaint);

    // Bottom curve highlight
    streakPaint
      ..color = const Color(0x66C8DCFF)
      ..strokeWidth = 3;
    final bottomStreak = Path()
      ..moveTo(315, 475)
      ..cubicTo(360, 485, 440, 485, 480, 475);
    canvas.drawPath(bottomStreak, streakPaint);

    // ── Jar lid ──
    final lidPaint = Paint()..color = const Color(0xFF4D4C6B);
    final lidStroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xFF373654)
      ..strokeWidth = 3;

    // Main lid rect
    canvas.drawRRect(
      RRect.fromLTRBR(285, 130, 515, 180, const Radius.circular(6)),
      lidPaint,
    );
    canvas.drawRRect(
      RRect.fromLTRBR(285, 130, 515, 180, const Radius.circular(6)),
      lidStroke,
    );

    // Lid grooves
    canvas.drawLine(const Offset(285, 145), const Offset(515, 145), lidStroke);
    canvas.drawLine(const Offset(285, 160), const Offset(515, 160), lidStroke);

    // Lid band (where it meets the jar)
    final bandPaint = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0xFF7382A6)
      ..strokeWidth = 3;
    canvas.drawLine(const Offset(305, 185), const Offset(495, 190), bandPaint);
    canvas.drawLine(const Offset(305, 195), const Offset(495, 200), bandPaint);
    canvas.drawLine(const Offset(305, 185), const Offset(305, 200), bandPaint);
    canvas.drawLine(const Offset(495, 185), const Offset(495, 200), bandPaint);

    // Lid shine
    canvas.drawLine(
      const Offset(300, 135),
      const Offset(400, 135),
      Paint()
        ..color = Colors.white.withOpacity(0.3)
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );

    canvas.restore();
  }

  // ───────── FIREFLY RENDERING ─────────
  void _drawFirefly(
    Canvas canvas,
    double x,
    double y,
    double scale,
    double glowOpacity,
  ) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(scale);

    // Outer glow
    if (glowOpacity > 0.01) {
      final outerGlow = Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          60,
          [
            Colors.white.withOpacity(glowOpacity),
            const Color(0xFFD9FF00).withOpacity(glowOpacity * 0.9),
            const Color(0xFF8CFF00).withOpacity(glowOpacity * 0.6),
            const Color(0xFF3CFF00).withOpacity(glowOpacity * 0.2),
            const Color(0xFF0A2900).withOpacity(0),
          ],
          [0, 0.15, 0.4, 0.7, 1.0],
        );
      canvas.drawCircle(Offset.zero, 60, outerGlow);

      // Inner bright core
      final innerGlow = Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          18,
          [
            Colors.white.withOpacity(glowOpacity),
            const Color(0xFFF5FFCC).withOpacity(glowOpacity * 0.9),
            const Color(0xFFCCFF00).withOpacity(0),
          ],
          [0, 0.4, 1.0],
        );
      canvas.drawCircle(Offset.zero, 18, innerGlow);
    }

    // Body (always visible)
    final bodyPaint = Paint()..color = const Color(0xFF1A1A1A);
    canvas.save();
    canvas.translate(-4, -2);
    canvas.rotate(15 * pi / 180);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 10, height: 16),
      bodyPaint,
    );
    canvas.restore();

    // Head
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(-4, -8), width: 6, height: 8),
      Paint()..color = Colors.black,
    );

    // Wings
    final wingPaint = Paint()..color = Colors.white.withOpacity(0.4);

    canvas.save();
    canvas.translate(-12, -8);
    canvas.rotate(-35 * pi / 180);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 20, height: 8),
      wingPaint,
    );
    canvas.restore();

    canvas.save();
    canvas.translate(4, -10);
    canvas.rotate(35 * pi / 180);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 20, height: 8),
      wingPaint,
    );
    canvas.restore();

    canvas.restore();
  }

  /// Compute glow opacity for a firefly based on its sequence index (0-5)
  /// and the current breath progress.
  ///
  /// The cycle is 14 steps of 1.2s each = 16.8s total.
  /// Steps 0-5: inhale (fireflies light up sequentially)
  /// Step 6: apex hold
  /// Steps 7-12: exhale (fireflies dim in reverse)
  /// Step 13: trough hold
  double _getGlowOpacity(int seqIndex) {
    if (!isPlaying) return 0.0;

    // Convert breathProgress (0..1) to step (0..13)
    final step = breathProgress * 14.0;

    // Each firefly (seqIndex 0-5) lights at its step and dims at mirror step
    final lightOnStep = seqIndex.toDouble();
    final lightOffStep = 12.0 - seqIndex.toDouble();

    // Fade in over ~1 step
    double opacity = 0;
    if (step >= lightOnStep && step <= lightOffStep + 1) {
      // Fade in
      if (step < lightOnStep + 1) {
        opacity = (step - lightOnStep).clamp(0, 1);
      }
      // Fade out
      else if (step > lightOffStep) {
        opacity = 1.0 - (step - lightOffStep).clamp(0, 1);
      } else {
        opacity = 1.0;
      }
    }

    return (opacity * 1.3).clamp(0, 1);
  }

  // ───────── GRASS HELPERS ─────────
  static Path _makeGrassLeft(double ox, double oy, double sx, double sy) {
    final p = Path()
      ..moveTo(0, 100)
      ..lineTo(-15, 20)
      ..lineTo(10, 100)
      ..lineTo(-5, 10)
      ..lineTo(25, 100)
      ..lineTo(15, 30)
      ..lineTo(40, 100)
      ..lineTo(25, 15)
      ..lineTo(55, 100)
      ..lineTo(40, 35)
      ..lineTo(70, 100)
      ..lineTo(55, 20)
      ..lineTo(85, 100)
      ..lineTo(75, 40)
      ..lineTo(100, 100)
      ..close();
    return p.transform(
      (Matrix4.identity()
            ..translate(ox, oy)
            ..scale(sx, sy))
          .storage,
    );
  }

  static Path _makeGrassRight(double ox, double oy, double sx, double sy) {
    final p = Path()
      ..moveTo(0, 100)
      ..lineTo(25, 40)
      ..lineTo(15, 100)
      ..lineTo(45, 20)
      ..lineTo(30, 100)
      ..lineTo(60, 35)
      ..lineTo(45, 100)
      ..lineTo(75, 15)
      ..lineTo(60, 100)
      ..lineTo(90, 30)
      ..lineTo(75, 100)
      ..lineTo(105, 10)
      ..lineTo(90, 100)
      ..lineTo(115, 20)
      ..lineTo(100, 100)
      ..close();
    return p.transform(
      (Matrix4.identity()
            ..translate(ox, oy)
            ..scale(sx, sy))
          .storage,
    );
  }

  static Path _makeGrassStraight(double ox, double oy, double sx, double sy) {
    final p = Path()
      ..moveTo(0, 100)
      ..lineTo(5, 10)
      ..lineTo(15, 100)
      ..lineTo(20, 25)
      ..lineTo(30, 100)
      ..lineTo(35, 5)
      ..lineTo(45, 100)
      ..lineTo(50, 30)
      ..lineTo(60, 100)
      ..lineTo(65, 15)
      ..lineTo(75, 100)
      ..lineTo(80, 10)
      ..lineTo(90, 100)
      ..lineTo(95, 35)
      ..lineTo(100, 100)
      ..close();
    return p.transform(
      (Matrix4.identity()
            ..translate(ox, oy)
            ..scale(sx, sy))
          .storage,
    );
  }

  static final List<Path> _cachedBackgroundGrass = [
    _makeGrassStraight(-250, 330, 2.4, 3.5),
    _makeGrassLeft(-50, 320, 2.5, 3.5),
    _makeGrassRight(150, 340, 2.2, 3.2),
    _makeGrassStraight(350, 310, 2.6, 3.8),
    _makeGrassLeft(550, 350, 2.3, 3.0),
    _makeGrassRight(700, 330, 2.8, 3.4),
    _makeGrassLeft(850, 340, 2.5, 3.2),
  ];

  static final List<Path> _cachedMidgroundGrass = [
    _makeGrassRight(-250, 380, 2.2, 2.7),
    _makeGrassStraight(-100, 390, 2.0, 2.5),
    _makeGrassLeft(50, 370, 2.2, 2.8),
    _makeGrassRight(200, 400, 2.4, 2.3),
    _makeGrassStraight(400, 380, 2.1, 2.6),
    _makeGrassLeft(550, 410, 2.5, 2.2),
    _makeGrassRight(700, 370, 2.0, 2.7),
    _makeGrassStraight(850, 390, 2.1, 2.6),
  ];

  static final List<Path> _cachedForegroundGrass = [
    _makeGrassStraight(-220, 440, 2.0, 2.1),
    _makeGrassLeft(-80, 450, 1.8, 2.0),
    _makeGrassRight(80, 440, 2.0, 2.2),
    _makeGrassStraight(250, 460, 1.9, 1.8),
    _makeGrassLeft(420, 430, 2.2, 2.4),
    _makeGrassRight(580, 460, 1.8, 1.9),
    _makeGrassStraight(720, 440, 2.1, 2.1),
    _makeGrassLeft(860, 450, 1.9, 2.0),
  ];

  static final List<Path> _cachedFrontGrass = [
    _makeGrassRight(-200, 510, 1.6, 1.4),
    _makeGrassStraight(-50, 500, 1.5, 1.5),
    _makeGrassLeft(150, 520, 1.8, 1.2),
    _makeGrassRight(300, 490, 2.0, 1.6),
    _makeGrassStraight(480, 510, 1.7, 1.4),
    _makeGrassLeft(650, 500, 1.9, 1.5),
    _makeGrassLeft(800, 500, 1.7, 1.5),
  ];

  void _drawGrassCluster(Canvas canvas, Color color, List<Path> paths) {
    final paint = Paint()..color = color;
    for (final p in paths) {
      canvas.drawPath(p, paint);
    }
  }

  // ───────── GRASS LAYERS ─────────
  void _drawBackgroundGrass(Canvas canvas) {
    _drawGrassCluster(canvas, const Color(0xFF041406), _cachedBackgroundGrass);
  }

  void _drawMidgroundGrass(Canvas canvas) {
    _drawGrassCluster(canvas, const Color(0xFF062B0A), _cachedMidgroundGrass);
  }

  void _drawForegroundGrass(Canvas canvas) {
    _drawGrassCluster(canvas, const Color(0xFF083D0D), _cachedForegroundGrass);
  }

  void _drawFrontGrass(Canvas canvas) {
    _drawGrassCluster(canvas, const Color(0xFF042607), _cachedFrontGrass);
  }

  // ───────── FREE FIREFLIES (outside jar) ─────────
  void _drawFreeFireflies(Canvas canvas) {
    // glow-seq-5 at (320, 100), scale 0.9
    final float1 = fireflyFloatOffsets.length > 1 ? fireflyFloatOffsets[1] : 0;
    _drawFirefly(canvas, 320, 100 + float1 * 18, 0.9, _getGlowOpacity(4));

    // glow-seq-6 at (220, 260), scale 0.95
    final float2 = fireflyFloatOffsets.length > 2 ? fireflyFloatOffsets[2] : 0;
    _drawFirefly(canvas, 220, 260 + float2 * 12, 0.95, _getGlowOpacity(5));
  }

  // ───────── BOTTOM SHADOW ─────────
  void _drawBottomShadow(Canvas canvas) {
    final rect = Rect.fromLTWH(_vbX, 500, _vbW, 200);
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Color(0x00020803), Color(0xE6010301)],
    );
    canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));

    // Solid ground floor ensuring the baseline behind grass blades never has holes
    final groundRect = Rect.fromLTWH(_vbX, 640, _vbW, 300);
    canvas.drawRect(groundRect, Paint()..color = const Color(0xFF010301));
  }

  // ───────── BREATHING TEXT ─────────
  void _drawBreathText(Canvas canvas) {
    // 14 steps. Steps 0-5 = inhale, 6 = hold, 7-12 = exhale, 13 = hold
    final step = breathProgress * 14.0;
    String? text;
    double textOpacity = 0;

    if (step < 6) {
      text = 'Inhale';
      // Fade in at start, fade out near step 6
      if (step < 0.7) {
        textOpacity = (step / 0.7).clamp(0, 1);
      } else if (step > 5.3) {
        textOpacity = ((6.0 - step) / 0.7).clamp(0, 1);
      } else {
        textOpacity = 1.0;
      }
    } else if (step >= 7 && step < 13) {
      text = 'Exhale';
      final localStep = step - 7;
      if (localStep < 0.7) {
        textOpacity = (localStep / 0.7).clamp(0, 1);
      } else if (localStep > 5.3) {
        textOpacity = ((6.0 - localStep) / 0.7).clamp(0, 1);
      } else {
        textOpacity = 1.0;
      }
    }

    if (text != null && textOpacity > 0.01) {
      final textPainter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: Colors.white.withOpacity(textOpacity),
            fontSize: 56,
            fontWeight: FontWeight.bold,
            fontStyle: FontStyle.italic,
            fontFamily: 'Georgia',
            letterSpacing: 6,
            shadows: [
              Shadow(
                color: Colors.white.withOpacity(textOpacity * 0.9),
                blurRadius: 15,
              ),
              Shadow(
                color: Colors.white.withOpacity(textOpacity * 0.5),
                blurRadius: 30,
              ),
            ],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      textPainter.paint(
        canvas,
        Offset(400 - textPainter.width / 2, 10 - textPainter.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(NightScenePainter oldDelegate) {
    return oldDelegate.breathProgress != breathProgress ||
        oldDelegate.isPlaying != isPlaying;
  }
}

class _Star {
  final double x, y, r, opacity;
  const _Star(this.x, this.y, this.r, this.opacity);
}

class _JarFirefly {
  final double x, y, scale;
  final int glowIndex;
  const _JarFirefly(this.x, this.y, this.scale, this.glowIndex);
}
