import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Dynamic Flutter implementation of the "Congratulation For Commitment" screen.
/// Uses exact Figma hex palette (#57EF66, #7CEB87, #9AEEA2, #AFEFB5),
/// responsive proportional scaling based on the 393x852 Figma frame,
/// staggered concentric wave animations, and DM Sans typography.
class CongratulationCommitmentScreen extends StatefulWidget {
  final VoidCallback? onClose;
  final Duration? autoCloseAfter;

  const CongratulationCommitmentScreen({
    super.key,
    this.onClose,
    this.autoCloseAfter,
  });

  @override
  State<CongratulationCommitmentScreen> createState() =>
      _CongratulationCommitmentScreenState();
}

class _CongratulationCommitmentScreenState
    extends State<CongratulationCommitmentScreen>
    with SingleTickerProviderStateMixin {
  // Exact Hex Color Palette from Figma
  static const Color kCommitCore = Color(0xFF57EF66); // Ellipse 36 (439px)
  static const Color kCommitRing1 = Color(0xFF7CEB87); // Ellipse 38 (529px)
  static const Color kCommitRing2 = Color(0xFF9AEEA2); // Ellipse 39 (675px)
  static const Color kCommitBg = Color(0xFFAFEFB5); // Screen Background

  // Figma Reference Frame Dimensions
  static const double kDesignWidth = 393.0;
  static const double kDesignHeight = 852.0;

  late final AnimationController _waveController;
  Timer? _autoCloseTimer;
  bool _didClose = false;

  // Independent staggered scale animations matching the smooth outward wave
  late final Animation<double> _coreScale;
  late final Animation<double> _ring1Scale;
  late final Animation<double> _ring2Scale;

  @override
  void initState() {
    super.initState();

    if (widget.autoCloseAfter != null) {
      _autoCloseTimer = Timer(widget.autoCloseAfter!, () {
        if (mounted) {
          _handleClose();
        }
      });
    }

    // 3.6-second continuous smooth loop matching the refined wave timing
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();

    // Core Circle (439px) wave keyframes
    _coreScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.035)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.035, end: 0.99)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.99, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 35,
      ),
    ]).animate(_waveController);

    // Middle Ring (529px) staggered wave keyframes
    _ring1Scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 0.985)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 15,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.985, end: 1.06)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 33,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.06, end: 0.995)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 32,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.995, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 20,
      ),
    ]).animate(_waveController);

    // Outer Ring (675px) staggered wave keyframes
    _ring2Scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 0.98)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.98, end: 1.08)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.08, end: 0.995)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 25,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.995, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 10,
      ),
    ]).animate(_waveController);
  }

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    _waveController.dispose();
    super.dispose();
  }

  void _handleClose() {
    if (_didClose) return;
    _autoCloseTimer?.cancel();

    if (widget.onClose != null) {
      _didClose = true;
      widget.onClose!();
      return;
    }

    if (Navigator.of(context).canPop()) {
      _didClose = true;
      Navigator.of(context).pop();
      return;
    }

    // Replay wave animation from start & show subtle snackbar feedback
    _waveController.forward(from: 0.0);
    _waveController.repeat();

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Commitment confirmed!',
          textAlign: TextAlign.center,
          style: GoogleFonts.dmSans(
            fontWeight: FontWeight.w500,
          ),
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF171717).withOpacity(0.9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        margin: const EdgeInsets.symmetric(horizontal: 48, vertical: 24),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kCommitBg,
      body: LayoutBuilder(
        builder: (context, constraints) {
          // Dynamically scale proportions relative to the 393px Figma canvas
          // so the rings overflow the screen edges identically on any phone/tablet.
          final double scaleFactor = constraints.maxWidth / kDesignWidth;

          final double coreDiameter = 439.0 * scaleFactor;
          final double ring1Diameter = 529.0 * scaleFactor;
          final double ring2Diameter = 675.0 * scaleFactor;

          return ClipRect(
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 1. Concentric Animated Ripple Circles (Decoupled sibling layers)
                AnimatedBuilder(
                  animation: _waveController,
                  builder: (context, child) {
                    return Stack(
                      alignment: Alignment.center,
                      children: [
                        // Ellipse 39: Outer Ripple Ring (675px)
                        Transform.scale(
                          scale: _ring2Scale.value,
                          child: _buildCircle(ring2Diameter, kCommitRing2),
                        ),

                        // Ellipse 38: Middle Ripple Ring (529px)
                        Transform.scale(
                          scale: _ring1Scale.value,
                          child: _buildCircle(ring1Diameter, kCommitRing1),
                        ),

                        // Ellipse 36: Inner Core Circle (439px)
                        Transform.scale(
                          scale: _coreScale.value,
                          child: _buildCircle(coreDiameter, kCommitCore),
                        ),
                      ],
                    );
                  },
                ),

                // 2. Steady Foreground Content (Checkmark + DM Sans Typography)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 32.0 * scaleFactor),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Bold Rounded White Checkmark
                      SizedBox(
                        width: 96.0 * scaleFactor,
                        height: 96.0 * scaleFactor,
                        child: CustomPaint(
                          painter: _RoundedCheckmarkPainter(
                            color: Colors.white,
                            strokeWidth: 10.5 * scaleFactor,
                          ),
                        ),
                      ),

                      SizedBox(height: 28.0 * scaleFactor),

                      // DM Sans Typography Stack
                      Text(
                        'Congratulation\nFor\nCommitment',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.dmSans(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: (31.0 * scaleFactor).clamp(24.0, 42.0),
                          height: 1.32,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                ),

                // 3. Top-Left Circular Close Button
                Positioned(
                  top: MediaQuery.of(context).padding.top + 16,
                  left: 28.0 * scaleFactor,
                  child: Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    elevation: 2,
                    shadowColor: Colors.black.withOpacity(0.08),
                    child: InkWell(
                      onTap: _handleClose,
                      customBorder: const CircleBorder(),
                      child: const SizedBox(
                        width: 40,
                        height: 40,
                        child: Icon(
                          Icons.close_rounded,
                          color: Color(0xFF171717),
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Helper to build an unconstrained overflow circle so sizes > screen width
  /// are never clamped by parent layout constraints.
  Widget _buildCircle(double diameter, Color color) {
    return OverflowBox(
      maxWidth: double.infinity,
      maxHeight: double.infinity,
      child: Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// CustomPainter for the exact rounded-cap checkmark from Figma design
class _RoundedCheckmarkPainter extends CustomPainter {
  final Color color;
  final double strokeWidth;

  const _RoundedCheckmarkPainter({
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()
      ..moveTo(size.width * 0.24, size.height * 0.52)
      ..lineTo(size.width * 0.415, size.height * 0.695)
      ..lineTo(size.width * 0.77, size.height * 0.32);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _RoundedCheckmarkPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
