import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

class ResetStepProgressHeader extends StatelessWidget {
  final int currentStep;
  final int totalSteps;
  final String title;
  final VoidCallback? onBack;
  final bool isDark;

  const ResetStepProgressHeader({
    super.key,
    required this.currentStep,
    this.totalSteps = 5,
    required this.title,
    this.onBack,
    this.isDark = false,
  });

  @override
  Widget build(BuildContext context) {
    final titleColor = isDark ? Colors.white : const Color(0xFF1C1C1E);
    final subtitleColor = isDark
        ? const Color(0xFF94A3B8)
        : const Color(0xFF9CA3AF);
    final arrowColor = isDark ? Colors.white : const Color(0xFF1C1C1E);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Top bar with Adaptive Back button and auto-scaling Stepper circles
        SizedBox(
          height: 48,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  onPressed: onBack ?? () => Navigator.maybePop(context),
                  icon: SvgPicture.asset(
                    'assets/images/profile_back_button.svg',
                    width: 11,
                    height: 20,
                    fit: BoxFit.contain,
                    colorFilter: ColorFilter.mode(arrowColor, BlendMode.srcIn),
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  splashRadius: 24,
                ),
              ),
              // Centered 5 Stepper Circles with auto-scaling padding to avoid overlapping the back button
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 52),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _buildStepperCircles(),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 6),

        // Step X of 5 label
        Text(
          'Step $currentStep of $totalSteps',
          style: GoogleFonts.dmSans(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: subtitleColor,
            height: 1.0,
          ),
        ),

        // Distance between 'Step 1 of 5' and 'Which Emotion Feels Heavy?': 29.02px from Figma
        const SizedBox(height: 29.02),

        // Main Title
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: GoogleFonts.dmSans(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: titleColor,
              height: 1.2,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStepperCircles() {
    final inactiveLineColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE5E7EB);
    final inactiveCircleColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE5E7EB);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(totalSteps * 2 - 1, (index) {
        if (index.isOdd) {
          // Connecting line between circles: 38.87px width from Figma
          final prevStep = (index ~/ 2) + 1;
          final isCompleted = prevStep < currentStep;
          return Container(
            width: 38.87,
            height: 1.5,
            color: isCompleted ? const Color(0xFF14AE5C) : inactiveLineColor,
          );
        }

        final step = (index ~/ 2) + 1;
        final isCompleted = step < currentStep;
        final isCurrent = step == currentStep;

        return SizedBox(
          width: 24,
          height: 24,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isCurrent
                  ? (isDark ? Colors.transparent : Colors.white)
                  : isCompleted
                  ? Colors.transparent
                  : inactiveCircleColor,
              border: isCurrent
                  ? Border.all(color: const Color(0xFF14AE5C), width: 2.5)
                  : null,
            ),
            child: isCompleted
                ? Center(
                    child: OverflowBox(
                      maxWidth: 32,
                      maxHeight: 32,
                      child: SizedBox(
                        width: 28,
                        height: 28,
                        child: SinglePlayGif(
                          assetPath: 'assets/animations/success_checkmark.gif',
                          width: 28,
                          height: 28,
                          fallback: Image.asset(
                            'assets/animations/success_checkmark.gif',
                            width: 28,
                            height: 28,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  )
                : null,
          ),
        );
      }),
    );
  }
}

/// Plays a GIF once according to its frame durations and permanently stops on the last frame
class SinglePlayGif extends StatefulWidget {
  final String assetPath;
  final double width;
  final double height;
  final Widget? fallback;

  const SinglePlayGif({
    super.key,
    required this.assetPath,
    required this.width,
    required this.height,
    this.fallback,
  });

  @override
  State<SinglePlayGif> createState() => _SinglePlayGifState();
}

class _SinglePlayGifState extends State<SinglePlayGif> {
  ui.Codec? _codec;
  ui.FrameInfo? _currentFrame;
  int _frameIndex = 0;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _loadGif();
  }

  Future<void> _loadGif() async {
    try {
      final data = await rootBundle.load(widget.assetPath);
      final bytes = data.buffer.asUint8List();
      final codec = await ui.instantiateImageCodec(bytes);
      if (_disposed) {
        codec.dispose();
        return;
      }
      _codec = codec;
      _advanceFrame();
    } catch (_) {
      if (mounted) setState(() {});
    }
  }

  void _advanceFrame() async {
    if (_disposed || _codec == null) return;
    try {
      final frame = await _codec!.getNextFrame();
      if (_disposed) return;
      setState(() {
        _currentFrame = frame;
      });
      _frameIndex++;
      if (_frameIndex < _codec!.frameCount) {
        Future.delayed(frame.duration, () {
          if (!_disposed) _advanceFrame();
        });
      }
      // Reached the end: stays permanently on the final frame!
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _codec?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_currentFrame != null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: _currentFrame!.image.width.toDouble(),
            height: _currentFrame!.image.height.toDouble(),
            child: RawImage(image: _currentFrame!.image, fit: BoxFit.cover),
          ),
        ),
      );
    }
    return widget.fallback ??
        SizedBox(width: widget.width, height: widget.height);
  }
}
