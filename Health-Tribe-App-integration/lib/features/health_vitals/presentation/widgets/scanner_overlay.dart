import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart'; // For CaptureMode

class ScannerOverlay extends StatefulWidget {
  final CaptureMode captureMode;

  const ScannerOverlay({
    super.key,
    required this.captureMode,
  });

  @override
  State<ScannerOverlay> createState() => _ScannerOverlayState();
}

class _ScannerOverlayState extends State<ScannerOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _scanLineController;

  @override
  void initState() {
    super.initState();
    _scanLineController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _scanLineController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final guideText = widget.captureMode == CaptureMode.nutrition
        ? 'Position food in frame'
        : 'Position health report in frame';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Animated horizontal scan line moving up and down.
          AnimatedBuilder(
            animation: _scanLineController,
            builder: (context, child) {
              final y = -1.0 + (_scanLineController.value * 2.0);
              return Align(
                alignment: Alignment(0, y),
                child: Container(
                  height: 2,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1CB162),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF1CB162).withValues(alpha: 0.6),
                        blurRadius: 4,
                        spreadRadius: 1.5,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          // Center reticle.
          Center(
            child: Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.7),
                  width: 2,
                ),
              ),
            ),
          ),
          // Frame corners near the edges.
          const _FrameCorner(
            alignment: Alignment.topLeft,
            top: true,
            left: true,
          ),
          const _FrameCorner(
            alignment: Alignment.topRight,
            top: true,
            left: false,
          ),
          const _FrameCorner(
            alignment: Alignment.bottomLeft,
            top: false,
            left: true,
          ),
          const _FrameCorner(
            alignment: Alignment.bottomRight,
            top: false,
            left: false,
          ),
          // Guidance text near the bottom of the frame.
          Align(
            alignment: const Alignment(0, 0.82),
            child: Text(
              guideText,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FrameCorner extends StatelessWidget {
  final Alignment alignment;
  final bool top;
  final bool left;

  const _FrameCorner({
    required this.alignment,
    required this.top,
    required this.left,
  });

  @override
  Widget build(BuildContext context) {
    const color = Colors.white;
    const cornerSize = 30.0;
    const stroke = 3.0;

    return Align(
      alignment: alignment,
      child: Container(
        width: cornerSize,
        height: cornerSize,
        decoration: BoxDecoration(
          border: Border(
            top: top
                ? const BorderSide(color: color, width: stroke)
                : BorderSide.none,
            bottom: !top
                ? const BorderSide(color: color, width: stroke)
                : BorderSide.none,
            left: left
                ? const BorderSide(color: color, width: stroke)
                : BorderSide.none,
            right: !left
                ? const BorderSide(color: color, width: stroke)
                : BorderSide.none,
          ),
        ),
      ),
    );
  }
}
