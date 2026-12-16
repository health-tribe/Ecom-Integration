import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/features/matching/screens/tribe_selection_sheet.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';

/// Step configuration holding text and character definitions for each stage.
class MatchingStepData {
  final String title;
  final String description;
  final List<OrbitBuddy> buddies;

  const MatchingStepData({
    required this.title,
    required this.description,
    required this.buddies,
  });
}

/// An orbiting character badge placed at radius [radius] with angle [angleInCircle].
class OrbitBuddy {
  final String id;
  final String name;
  final double radius; // Radius matching one of the circles (118, 176, or 248)
  final double angleInCircle; // In radians (position on the circle)
  final String svgAsset;

  const OrbitBuddy({
    required this.id,
    required this.name,
    required this.radius,
    required this.angleInCircle,
    required this.svgAsset,
  });
}

class BuddyMatchingScreen extends StatefulWidget {
  /// Path to a Lottie animation file (finder.json or finder.lottie).
  final String? lottieAssetPath;

  /// Whether to auto-advance through the steps.
  final bool autoPlay;

  /// Optional callback when all steps complete.
  final VoidCallback? onComplete;

  /// Optional callback when the user taps Explore on the tribe sheet.
  final VoidCallback? onExplore;

  /// Ranked tribe matches from backend onboarding calculation
  final List<TribeMatch>? tribeMatches;

  const BuddyMatchingScreen({
    super.key,
    this.lottieAssetPath = 'assets/animations/finder.json',
    this.autoPlay = true,
    this.onComplete,
    this.onExplore,
    this.tribeMatches,
  });

  @override
  State<BuddyMatchingScreen> createState() => _BuddyMatchingScreenState();
}

class _BuddyMatchingScreenState extends State<BuddyMatchingScreen>
    with TickerProviderStateMixin {
  // Main stepper controller: 1.0s anti-clockwise rotation + 0.7s pause
  late final AnimationController _stepController;
  late final AnimationController _pulseController;

  // Curves for the sequence:
  late final Animation<double> _rotationAnim;
  late final Animation<double> _fadeOutAnim;
  late final Animation<double> _fadeInAnim;

  int _currentStep = 0;
  int _previousStep = 0;
  double _baseRotationAngle = 0.0;
  static const double _stepAngle = -0.38; // Anti-clockwise angle step (~22 degrees)

  bool _isPlaying = true;

  // 3 Circles:
  // Circle 1 (Inner): 118
  // Circle 2 (Middle): 176
  // Circle 3 (Outer): 248
  //
  // Exact subtitle sequence & mascot pairings matching the 5 Figma screens:
  // Mascots stay in static positions; only the 3 circles rotate.
  final List<MatchingStepData> _steps = const [
    MatchingStepData(
      title: 'Hey Buddy !',
      description: 'We got you covered',
      buddies: [
        OrbitBuddy(
          id: 'metabolic_1',
          name: 'Metabolic Rebuilder',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: -0.18 * math.pi, // Upper-right (~2 o'clock)
          svgAsset: 'assets/images/MetabolicRebuilder_group_icon.svg',
        ),
        OrbitBuddy(
          id: 'yoga_1',
          name: 'Yoga Harmonizer',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: 0.50 * math.pi, // Bottom (6 o'clock)
          svgAsset: 'assets/images/yogaharmonizer_group_icon.svg',
        ),
      ],
    ),
    MatchingStepData(
      title: 'Hey Buddy !',
      description: 'We are analyzing your preferences',
      buddies: [
        OrbitBuddy(
          id: 'supermovers_2',
          name: 'Super Movers',
          radius: 195, // Near Circle 2/3
          angleInCircle: -0.75 * math.pi, // Upper-left (~10 o'clock)
          svgAsset: 'assets/images/supermovers_group_icons.svg',
        ),
        OrbitBuddy(
          id: 'balance_2',
          name: 'Mindful Balance',
          radius: 190, // Near Circle 2/3
          angleInCircle: 0.20 * math.pi, // Lower-right (~4 o'clock)
          svgAsset: 'assets/images/balance_group_icon.svg',
        ),
      ],
    ),
    MatchingStepData(
      title: 'Hey Buddy !',
      description: 'Finding the best TRIBE for you',
      buddies: [
        OrbitBuddy(
          id: 'rebel_3',
          name: 'Recomp Rebel',
          radius: 235, // Outer Circle (Circle 3)
          angleInCircle: -0.33 * math.pi, // Top-right (~1 o'clock)
          svgAsset: 'assets/images/balance_group_icon.svg',
        ),
        OrbitBuddy(
          id: 'runner_3',
          name: 'Endurance Runner',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: 0.85 * math.pi, // Lower-left (~8 o'clock)
          svgAsset: 'assets/images/running_group_icon.svg',
        ),
      ],
    ),
    MatchingStepData(
      title: 'Hey Buddy !',
      description: 'Almost done, hang tight !',
      buddies: [
        OrbitBuddy(
          id: 'metabolic_4',
          name: 'Metabolic Rebuilder',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: -0.18 * math.pi, // Upper-right (~2 o'clock)
          svgAsset: 'assets/images/MetabolicRebuilder_group_icon.svg',
        ),
        OrbitBuddy(
          id: 'yoga_4',
          name: 'Yoga Harmonizer',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: 0.50 * math.pi, // Bottom (6 o'clock)
          svgAsset: 'assets/images/yogaharmonizer_group_icon.svg',
        ),
      ],
    ),
    MatchingStepData(
      title: 'Hey Buddy !',
      description: 'We got you covered',
      buddies: [
        OrbitBuddy(
          id: 'supermovers_5',
          name: 'Super Movers',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: -0.75 * math.pi, // Upper-left (~10 o'clock)
          svgAsset: 'assets/images/supermovers_group_icons.svg',
        ),
        OrbitBuddy(
          id: 'yoga_5',
          name: 'Yoga Harmonizer',
          radius: 176, // Middle Circle (Circle 2)
          angleInCircle: 0.50 * math.pi, // Bottom (6 o'clock)
          svgAsset: 'assets/images/yogaharmonizer_group_icon.svg',
        ),
      ],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _isPlaying = widget.autoPlay;

    // Cycle duration: ~1700ms total
    // ~1000ms (0.0 to 0.58) = Active Anti-Clockwise rotation
    // ~700ms (0.58 to 1.0) = Pause (previous buddies fade out, new buddies appear)
    _stepController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    );

    _rotationAnim = CurvedAnimation(
      parent: _stepController,
      curve: const Interval(0.0, 0.58, curve: Curves.easeInOutCubic),
    );

    // Old buddies fade out slowly during pause
    _fadeOutAnim = CurvedAnimation(
      parent: _stepController,
      curve: const Interval(0.56, 0.76, curve: Curves.easeOut),
    );

    // New buddies appear on the circles during pause
    _fadeInAnim = CurvedAnimation(
      parent: _stepController,
      curve: const Interval(0.70, 0.96, curve: Curves.easeOutBack),
    );

    // Subtle breathing pulse
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);

    _stepController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _baseRotationAngle += _stepAngle;
        _previousStep = _currentStep;

        if (_currentStep < _steps.length - 1) {
          setState(() {
            _currentStep++;
          });
          _stepController.reset();
          if (_isPlaying && mounted) {
            _stepController.forward();
          }
        } else {
          // All rotation steps completed!
          setState(() {
            _isPlaying = false;
          });
          _stepController.stop();
          if (widget.onComplete != null) widget.onComplete!();

          // Smoothly pop up the Tribe Selection Bottom Sheet
          Future.delayed(const Duration(milliseconds: 600), () {
            if (mounted) {
              TribeSelectionSheet.show(
                context,
                tribeMatches: widget.tribeMatches,
                onExplore: widget.onExplore,
              );
            }
          });
        }
      }
    });

    if (_isPlaying) {
      _stepController.forward();
    }
  }

  void _goToStep(int index) {
    if (index == _currentStep && !_stepController.isAnimating) {
      if (!_isPlaying) {
        TribeSelectionSheet.show(
          context,
          tribeMatches: widget.tribeMatches,
          onExplore: widget.onExplore,
        );
      }
      return;
    }
    setState(() {
      _previousStep = _currentStep;
      _currentStep = index.clamp(0, _steps.length - 1);
    });
    _stepController.reset();
    _stepController.forward();
  }

  @override
  void dispose() {
    _stepController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _stepController,
      builder: (context, _) {
        final val = _stepController.value;
        // When transitioning in the second half of the pause (>= 0.78), update to the incoming step
        final isNextStepTransition = val >= 0.78 && _currentStep < _steps.length - 1;
        final displayIndex = isNextStepTransition ? _currentStep + 1 : _currentStep;
        final displayStep = _steps[displayIndex];

        return Scaffold(
          body: Container(
            width: double.infinity,
            height: double.infinity,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xFFE2F7EB), // Light mint green at top
                  Color(0xFF6ECB94), // Vibrant mid-green
                  Color(0xFF1BA657), // Deep emerald green at bottom
                ],
                stops: [0.0, 0.52, 1.0],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  _buildTopHeader(),
                  Expanded(
                    child: _buildRadarAnimationView(),
                  ),
                  _buildBottomControls(displayStep, displayIndex),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTopHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 14.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              'Hey Buddy !',
              style: GoogleFonts.dmSans(
                color: const Color(0xFF232B25),
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ),
          GestureDetector(
            onTap: () {
              if (Navigator.canPop(context)) {
                Navigator.pop(context);
              } else {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(builder: (_) => const BottomNavShell()),
                  (route) => false,
                );
              }
            },
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.35),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close_rounded,
                color: Color(0xFF232B25),
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Interactive Animated Radar Canvas with 3 uneven circles rotating anti-clockwise
  /// Mascots stay in static positions, appearing and disappearing cleanly during the pause.
  Widget _buildRadarAnimationView() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final centerX = constraints.maxWidth / 2;
        final centerY = constraints.maxHeight / 2;

        return AnimatedBuilder(
          animation: Listenable.merge([_stepController, _pulseController]),
          builder: (context, child) {
            final currentAngle = _baseRotationAngle + (_stepAngle * _rotationAnim.value);
            final val = _stepController.value;

            // Fade out current step buddies during first part of pause (0.58 to 0.78)
            double currentOpacity = 1.0;
            if (val > 0.58 && val <= 0.78) {
              currentOpacity = (1.0 - ((val - 0.58) / 0.20)).clamp(0.0, 1.0);
            } else if (val > 0.78) {
              currentOpacity = 0.0;
            }

            // Fade in next step buddies during second part of pause (0.78 to 0.98)
            final hasNextStep = _currentStep < _steps.length - 1;
            double nextOpacity = 0.0;
            double nextScale = 0.82;
            if (hasNextStep && val > 0.78) {
              final progress = ((val - 0.78) / 0.20).clamp(0.0, 1.0);
              nextOpacity = progress;
              nextScale = 0.82 + (0.18 * progress);
            }

            final currentBuddies = _steps[_currentStep].buddies;
            final nextBuddies = hasNextStep ? _steps[_currentStep + 1].buddies : const <OrbitBuddy>[];

            return Stack(
              alignment: Alignment.center,
              children: [
                // 1. Exactly 3 Uneven Circles rotating in Anti-Clockwise direction in solid white
                CustomPaint(
                  size: Size(constraints.maxWidth, constraints.maxHeight),
                  painter: _RadarCirclesPainter(
                    rotationAngle: currentAngle,
                    pulseProgress: _pulseController.value,
                  ),
                ),

                // 2. Central Mascot with unclipped telescope (untouched Lottie)
                Transform.scale(
                  scale: 1.0 + (_pulseController.value * 0.025),
                  child: SizedBox(
                    width: 230,
                    height: 230,
                    child: Center(
                      child: _buildMascot(),
                    ),
                  ),
                ),

                // 3. Current Step Mascot Badges (fixed static coordinates, fade out during pause)
                if (currentOpacity > 0.0)
                  ...currentBuddies.map((buddy) {
                    final posX = centerX + (buddy.radius * math.cos(buddy.angleInCircle));
                    final posY = centerY + (buddy.radius * math.sin(buddy.angleInCircle));

                    return Positioned(
                      left: posX - 48,
                      top: posY - 48,
                      child: Opacity(
                        opacity: currentOpacity,
                        child: _buildBadgeContainer(buddy.svgAsset),
                      ),
                    );
                  }),

                // 4. Next Step Mascot Badges (fixed static coordinates, fade in during pause)
                if (nextOpacity > 0.0)
                  ...nextBuddies.map((buddy) {
                    final posX = centerX + (buddy.radius * math.cos(buddy.angleInCircle));
                    final posY = centerY + (buddy.radius * math.sin(buddy.angleInCircle));

                    return Positioned(
                      left: posX - 48,
                      top: posY - 48,
                      child: Opacity(
                        opacity: nextOpacity,
                        child: Transform.scale(
                          scale: nextScale,
                          child: _buildBadgeContainer(buddy.svgAsset),
                        ),
                      ),
                    );
                  }),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildBadgeContainer(String svgAsset) {
    return SizedBox(
      width: 96,
      height: 96,
      child: SvgPicture.asset(
        svgAsset,
        width: 96,
        height: 96,
        fit: BoxFit.contain,
      ),
    );
  }

  /// Builds the center mascot using the untouched Lottie animation
  Widget _buildMascot() {
    final assetPath = widget.lottieAssetPath ?? 'assets/animations/finder.json';
    return Lottie.asset(
      assetPath,
      width: 230,
      height: 230,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) {
        return Lottie.asset(
          'assets/animations/finder.lottie',
          width: 230,
          height: 230,
          fit: BoxFit.contain,
        );
      },
    );
  }

  Widget _buildBottomControls(MatchingStepData step, int activeIndex) {
    return Padding(
      padding: const EdgeInsets.only(left: 24, right: 24, bottom: 28, top: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 5 Dots indicator (clean, simple, NO GLOW)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(_steps.length, (index) {
              final isSelected = index == activeIndex;
              return GestureDetector(
                onTap: () => _goToStep(index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  width: isSelected ? 11 : 8,
                  height: isSelected ? 11 : 8,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Colors.white
                        : Colors.white.withOpacity(0.40),
                    shape: BoxShape.circle,
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 18),

          // Dynamic Text below dots with smooth animated switcher
          SizedBox(
            height: 38,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 400),
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.0, 0.25),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: Text(
                step.description,
                key: ValueKey<int>(activeIndex),
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Specification for a circle with uneven (thick and thin) stroke width around its perimeter
class _UnevenCircleSpec {
  final double baseRadius;
  final double baseThickness;
  final double amplitude; // Thickness variation (+/-)
  final double phase; // Angular phase offset

  const _UnevenCircleSpec({
    required this.baseRadius,
    required this.baseThickness,
    required this.amplitude,
    required this.phase,
  });
}

/// Custom painter for the 3 UNEVEN circles rotating anti-clockwise
class _RadarCirclesPainter extends CustomPainter {
  final double rotationAngle; // Anti-clockwise rotation angle in radians
  final double pulseProgress;

  _RadarCirclesPainter({
    required this.rotationAngle,
    required this.pulseProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    // Apply the anti-clockwise rotation to all 3 uneven circles
    canvas.rotate(rotationAngle);

    // EXACTLY 3 UNEVEN CIRCLES in high-contrast solid white
    final circlesConfig = [
      // 1. Inner Circle (~118)
      _UnevenCircleSpec(
        baseRadius: 118.0 + (pulseProgress * 1.8),
        baseThickness: 1.8,
        amplitude: 1.0, // Varies from 0.8px to 2.8px
        phase: 0.0,
      ),
      // 2. Middle Circle (~176)
      _UnevenCircleSpec(
        baseRadius: 176.0 + (pulseProgress * 2.2),
        baseThickness: 2.1,
        amplitude: 1.2, // Varies from 0.9px to 3.3px
        phase: 2.1,
      ),
      // 3. Outer Circle (~248 - visible in top & bottom marked zones)
      _UnevenCircleSpec(
        baseRadius: 248.0 + (pulseProgress * 2.8),
        baseThickness: 2.3,
        amplitude: 1.4, // Varies from 0.9px to 3.7px
        phase: 4.2,
      ),
    ];

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = Colors.white // High contrast solid pure white
      ..isAntiAlias = true;

    for (final config in circlesConfig) {
      const int segments = 96;
      const double stepAngle = (2 * math.pi) / segments;
      final rect = Rect.fromCircle(center: Offset.zero, radius: config.baseRadius);

      for (int i = 0; i < segments; i++) {
        final startAngle = i * stepAngle;
        final midAngle = startAngle + (stepAngle / 2);

        // Sinusoidal uneven thickness: thickest at peak, thinnest at trough
        final thickness = config.baseThickness +
            (config.amplitude * math.sin(midAngle + config.phase));

        paint.strokeWidth = thickness.clamp(0.6, 5.0);

        // Small overlap to ensure smooth continuous stroke
        canvas.drawArc(rect, startAngle, stepAngle + 0.015, false, paint);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RadarCirclesPainter oldDelegate) {
    return oldDelegate.rotationAngle != rotationAngle ||
        oldDelegate.pulseProgress != pulseProgress;
  }
}
