import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/constants/asset_codes.dart';
import 'package:health_tribe_app/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';

/// Screen: "Map Your Inner State"
/// Recreates the Health Tribe emotion mapping screen with a green curtain reveal,
/// staggered character entrances, uploaded emotion vector shapes, and gentle idle animations.
class MapInnerStateScreen extends StatefulWidget {
  final String l0Slug;
  final String title;
  final void Function(String emotionSlug)? onEmotionSelected;
  final ValueChanged<double>? onSelectValue;
  final VoidCallback? onBack;

  const MapInnerStateScreen({
    super.key,
    this.l0Slug = 'workspace',
    this.title = 'Workspace',
    this.onEmotionSelected,
    this.onSelectValue,
    this.onBack,
  });

  @override
  State<MapInnerStateScreen> createState() => _MapInnerStateScreenState();
}

class _MapInnerStateScreenState extends State<MapInnerStateScreen>
    with TickerProviderStateMixin {
  // Brand color palette
  static const Color brandGreen = Color(0xFF14AE5C);
  static const Color contentPanelBg = Colors.white;
  static const Color textHeadline = Color(0xFF0F172A);
  static const Color textBody = Color(0xFF1E293B);

  // Asset paths
  static const String overwhelmedAsset = 'assets/images/overwhelmed.svg';
  static const String sadAsset = 'assets/images/sad.svg';
  static const String anxiousAsset = 'assets/images/anxious.svg';
  static const String annoyedAsset = 'assets/images/annoyed.svg';
  static const String burnoutAsset = 'assets/images/inner_burnout.svg';

  // Animation Controllers
  late final AnimationController _entranceController;
  late final AnimationController _idleController;

  // Curtain and Header Transitions
  late final Animation<double> _curtainAnimation;
  late final Animation<double> _titleFadeAnimation;
  late final Animation<Offset> _titleSlideAnimation;

  // Staggered Character Animations (Blue, Orange, Green, Yellow, Purple)
  late final List<Animation<double>> _characterFadeAnimations;
  late final List<Animation<Offset>> _characterSlideAnimations;
  late final List<Animation<double>> _labelFadeAnimations;

  @override
  void initState() {
    super.initState();

    // 1. Entrance timeline (~1700ms full sequence)
    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    );

    // 2. Continuous idle movement loop (3.8s periodic wave)
    _idleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3800),
    );

    _setupAnimationSequences();

    // Trigger animations after first frame while respecting accessibility settings
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final prefersReducedMotion = MediaQuery.of(context).disableAnimations;

      if (prefersReducedMotion) {
        _entranceController.value = 1.0;
      } else {
        _entranceController.forward().whenComplete(() {
          if (mounted) {
            _idleController.repeat(reverse: true);
          }
        });
      }
    });
  }

  void _setupAnimationSequences() {
    // Green curtain reveal lifting upwards (0ms -> 850ms)
    _curtainAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.0, 0.50, curve: Curves.easeInOutCubic),
    );

    // Title fade and slight upward slide
    _titleFadeAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.32, 0.60, curve: Curves.easeOut),
    );
    _titleSlideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.15),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(0.32, 0.60, curve: Curves.easeOutCubic),
    ));

    // Staggered intervals for 5 characters [fadeStart, fadeEnd, labelStart, labelEnd]
    const intervals = [
      [0.42, 0.68, 0.50, 0.74], // Blue (Overwhelmed)
      [0.48, 0.74, 0.56, 0.80], // Orange (Sad)
      [0.54, 0.80, 0.62, 0.86], // Green (Anxious)
      [0.60, 0.86, 0.68, 0.92], // Yellow (Annoyed)
      [0.66, 0.94, 0.74, 1.00], // Purple (Burnout)
    ];

    _characterFadeAnimations = intervals.map((i) {
      return CurvedAnimation(
        parent: _entranceController,
        curve: Interval(i[0], i[1], curve: Curves.easeOut),
      );
    }).toList();

    _characterSlideAnimations = intervals.map((i) {
      return Tween<Offset>(
        begin: const Offset(0, 0.12),
        end: Offset.zero,
      ).animate(CurvedAnimation(
        parent: _entranceController,
        curve: Interval(i[0], i[1], curve: Curves.easeOutBack),
      ));
    }).toList();

    _labelFadeAnimations = intervals.map((i) {
      return CurvedAnimation(
        parent: _entranceController,
        curve: Interval(i[2], i[3], curve: Curves.easeOut),
      );
    }).toList();
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _idleController.dispose();
    super.dispose();
  }

  List<String> _assetCodesForSignal(String slug) {
    if (widget.l0Slug == 'relationships') return AssetCodes.relationship;
    switch (slug.trim().toLowerCase()) {
      case 'anxiety':
      case 'overwhelmed':
        return AssetCodes.workspaceAnxiety;
      case 'burnout':
        return AssetCodes.workspaceBurnout;
      case 'sad':
      case 'shame':
        return AssetCodes.workspaceShame;
      case 'frustration':
      case 'annoyed':
        return AssetCodes.workspaceFrustration;
      case 'anger':
        return AssetCodes.workspaceAnger;
      case 'fear':
        return AssetCodes.workspaceFear;
      case 'doubt':
      case 'self-doubt':
        return AssetCodes.workspaceSelfDoubt;
      default:
        return AssetCodes.workspaceAnxiety;
    }
  }

  void _handleEmotionTap({
    required String slug,
    required String name,
    required double value,
    required Color accentColor,
    required Color backgroundColor,
  }) {
    HapticFeedback.lightImpact();

    if (widget.onSelectValue != null) {
      widget.onSelectValue!(value);
      return;
    }

    if (widget.onEmotionSelected != null) {
      widget.onEmotionSelected!(slug);
      return;
    }

    final assetCodes = _assetCodesForSignal(slug);

    Navigator.push(
      context,
      buildResetSlideRoute(
        TriggerThoughtPickerPage(
          title: name,
          l0Slug: widget.l0Slug,
          signalSlug: slug,
          signalNameFallback: name,
          assetCodes: assetCodes,
          accentColor: accentColor,
          backgroundColor: backgroundColor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final topPadding = mediaQuery.padding.top;
    final bottomPadding = mediaQuery.padding.bottom;

    return Scaffold(
      backgroundColor: brandGreen,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Stack(
          children: [
            // Solid Brand Green Background Canvas
            Positioned.fill(
              child: Container(color: brandGreen),
            ),

            // White Rounded Content Card
            Positioned(
              top: math.max(topPadding + 10, 36),
              bottom: math.max(bottomPadding + 12, 28),
              left: 12,
              right: 12,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(38),
                child: Container(
                  color: contentPanelBg,
                  child: Stack(
                    children: [
                      // Inner Scrollable Layout Area
                      Positioned.fill(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            return _buildResponsiveLayout(constraints);
                          },
                        ),
                      ),

                      // Animated Curtain Overlay
                      _buildCurtainOverlay(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCurtainOverlay() {
    return AnimatedBuilder(
      animation: _curtainAnimation,
      builder: (context, child) {
        final progress = _curtainAnimation.value;
        if (progress >= 1.0) {
          return const SizedBox.shrink();
        }

        return IgnorePointer(
          ignoring: true,
          child: FractionallySizedBox(
            alignment: Alignment.topCenter,
            heightFactor: 1.0 - progress,
            child: Container(
              decoration: const BoxDecoration(
                color: brandGreen,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 18,
                    offset: Offset(0, 8),
                  )
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildResponsiveLayout(BoxConstraints constraints) {
    final w = constraints.maxWidth;
    final h = constraints.maxHeight;

    // Minimum design baseline to prevent collisions on smaller screens
    final contentHeight = math.max(h, 690.0);

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: SizedBox(
        width: w,
        height: contentHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Back button if navigation allows popping or onBack is set
            if (widget.onBack != null || Navigator.canPop(context))
              Positioned(
                top: 20,
                left: 14,
                child: GestureDetector(
                  onTap: () {
                    if (widget.onBack != null) {
                      widget.onBack!();
                    } else {
                      Navigator.maybePop(context);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    color: Colors.transparent,
                    child: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 20,
                      color: textHeadline,
                    ),
                  ),
                ),
              ),

            // Screen Header Title (Centered)
            Positioned(
              top: 26,
              left: 20,
              right: 20,
              child: Center(
                child: FadeTransition(
                  opacity: _titleFadeAnimation,
                  child: SlideTransition(
                    position: _titleSlideAnimation,
                    child: Text(
                      'Map Your Inner State',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 27,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: textHeadline,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Character 1: Blue - "I am Overwhelmed"
            _buildBlueCharacter(w, contentHeight),

            // Character 2: Orange - "It's a SAD day"
            _buildOrangeCharacter(w, contentHeight),

            // Character 3: Green - "Really Anxious"
            _buildGreenCharacter(w, contentHeight),

            // Character 4: Yellow - "Really Annoyed"
            _buildYellowCharacter(w, contentHeight),

            // Character 5: Purple - "Burnout is killing me !"
            _buildPurpleCharacter(w, contentHeight),
          ],
        ),
      ),
    );
  }

  Widget _buildBlueCharacter(double w, double h) {
    return Positioned(
      left: w * 0.18,
      top: h * 0.10,
      child: _interactiveBounce(
        onTap: () => _handleEmotionTap(
          slug: 'anxiety',
          name: 'Overwhelmed',
          value: 0.0,
          accentColor: const Color(0xFF0063FF),
          backgroundColor: const Color(0xFFEFF6FF),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            FadeTransition(
              opacity: _characterFadeAnimations[0],
              child: SlideTransition(
                position: _characterSlideAnimations[0],
                child: AnimatedBuilder(
                  animation: _idleController,
                  builder: (context, child) {
                    final phase = _idleController.value * 2 * math.pi;
                    final dy = math.sin(phase) * 3.8;
                    final dRot = math.cos(phase) * 0.018;

                    return Transform.translate(
                      offset: Offset(0, dy),
                      child: Transform.rotate(
                        angle: dRot,
                        child: child,
                      ),
                    );
                  },
                  child: SvgPicture.asset(
                    overwhelmedAsset,
                    width: 98,
                    height: 92,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            FadeTransition(
              opacity: _labelFadeAnimations[0],
              child: Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'I am',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                        color: textBody,
                      ),
                    ),
                    Text(
                      'Overwhelmed',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: textHeadline,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrangeCharacter(double w, double h) {
    return Positioned(
      left: w * 0.06,
      top: h * 0.25,
      child: _interactiveBounce(
        onTap: () => _handleEmotionTap(
          slug: 'sad',
          name: 'Sad',
          value: 25.0,
          accentColor: const Color(0xFFFF8608),
          backgroundColor: const Color(0xFFFFF7ED),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            FadeTransition(
              opacity: _characterFadeAnimations[1],
              child: SlideTransition(
                position: _characterSlideAnimations[1],
                child: AnimatedBuilder(
                  animation: _idleController,
                  builder: (context, child) {
                    final phase = (_idleController.value * 2 * math.pi) + 1.2;
                    final dy = math.sin(phase) * 4.2;
                    final dRot = math.cos(phase) * 0.014;

                    return Transform.translate(
                      offset: Offset(0, dy),
                      child: Transform.rotate(
                        angle: dRot,
                        child: child,
                      ),
                    );
                  },
                  child: SvgPicture.asset(
                    sadAsset,
                    width: 84,
                    height: 104,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 18),
            FadeTransition(
              opacity: _labelFadeAnimations[1],
              child: Padding(
                padding: const EdgeInsets.only(top: 18.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'It’s a',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                        color: textBody,
                      ),
                    ),
                    Row(
                      children: [
                        Text(
                          'SAD ',
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: textHeadline,
                          ),
                        ),
                        Text(
                          'day',
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w400,
                            color: textBody,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGreenCharacter(double w, double h) {
    return Positioned(
      left: w * 0.16,
      top: h * 0.42,
      child: _interactiveBounce(
        onTap: () => _handleEmotionTap(
          slug: 'anxiety',
          name: 'Anxious',
          value: 50.0,
          accentColor: const Color(0xFF14AE5C),
          backgroundColor: const Color(0xFFF0FDF4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FadeTransition(
              opacity: _characterFadeAnimations[2],
              child: SlideTransition(
                position: _characterSlideAnimations[2],
                child: AnimatedBuilder(
                  animation: _idleController,
                  builder: (context, child) {
                    final phase = (_idleController.value * 2 * math.pi) + 2.4;
                    final scale = 1.0 + (math.sin(phase) * 0.022);

                    return Transform.scale(
                      scale: scale,
                      child: child,
                    );
                  },
                  child: SvgPicture.asset(
                    anxiousAsset,
                    width: 64,
                    height: 145,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            FadeTransition(
              opacity: _labelFadeAnimations[2],
              child: Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Really',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                        color: textBody,
                      ),
                    ),
                    Text(
                      'Anxious',
                      style: GoogleFonts.inter(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: textHeadline,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildYellowCharacter(double w, double h) {
    return Positioned(
      left: w * 0.44,
      top: h * 0.46,
      child: _interactiveBounce(
        onTap: () => _handleEmotionTap(
          slug: 'frustration',
          name: 'Annoyed',
          value: 75.0,
          accentColor: const Color(0xFFFFE01C),
          backgroundColor: const Color(0xFFFEFCE8),
        ),
        child: FadeTransition(
          opacity: _characterFadeAnimations[3],
          child: SlideTransition(
            position: _characterSlideAnimations[3],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Annoyed Label positioned above the slope of the yellow pentagon
                Padding(
                  padding: const EdgeInsets.only(right: 12.0, bottom: 4.0),
                  child: FadeTransition(
                    opacity: _labelFadeAnimations[3],
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Really',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                            color: textBody,
                          ),
                        ),
                        Text(
                          'Annoyed',
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: textHeadline,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Yellow Pentagon Character Asset
                AnimatedBuilder(
                  animation: _idleController,
                  builder: (context, child) {
                    final phase = (_idleController.value * 2 * math.pi) + 3.6;
                    final dy = math.sin(phase) * 3.6;
                    final dRot = math.cos(phase) * 0.018;

                    return Transform.translate(
                      offset: Offset(0, dy),
                      child: Transform.rotate(
                        angle: dRot,
                        child: child,
                      ),
                    );
                  },
                  child: SvgPicture.asset(
                    annoyedAsset,
                    width: 128,
                    height: 117,
                    fit: BoxFit.contain,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPurpleCharacter(double w, double h) {
    return Positioned(
      left: w * 0.14,
      top: h * 0.65,
      child: _interactiveBounce(
        onTap: () => _handleEmotionTap(
          slug: 'burnout',
          name: 'Burnout',
          value: 100.0,
          accentColor: const Color(0xFFA00EDE),
          backgroundColor: const Color(0xFFFAF5FF),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            FadeTransition(
              opacity: _characterFadeAnimations[4],
              child: SlideTransition(
                position: _characterSlideAnimations[4],
                child: AnimatedBuilder(
                  animation: _idleController,
                  builder: (context, child) {
                    final phase = (_idleController.value * 2 * math.pi) + 4.8;
                    final dy = math.sin(phase) * 3.8;
                    final dRot = math.cos(phase) * 0.015;

                    return Transform.translate(
                      offset: Offset(0, dy),
                      child: Transform.rotate(
                        angle: dRot,
                        child: child,
                      ),
                    );
                  },
                  child: SvgPicture.asset(
                    burnoutAsset,
                    width: 130,
                    height: 133,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            FadeTransition(
              opacity: _labelFadeAnimations[4],
              child: Padding(
                padding: const EdgeInsets.only(top: 36.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Burnout',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: textHeadline,
                      ),
                    ),
                    Text(
                      'is killing me !',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w400,
                        color: textBody,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _interactiveBounce({
    required VoidCallback onTap,
    required Widget child,
  }) {
    return _BouncingTouchTarget(
      onTap: onTap,
      child: child,
    );
  }
}

class _BouncingTouchTarget extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;

  const _BouncingTouchTarget({
    required this.child,
    required this.onTap,
  });

  @override
  State<_BouncingTouchTarget> createState() => _BouncingTouchTargetState();
}

class _BouncingTouchTargetState extends State<_BouncingTouchTarget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scaleController;
  late final Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _scaleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 130),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.94).animate(
      CurvedAnimation(parent: _scaleController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _scaleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _scaleController.forward(),
      onTapUp: (_) {
        _scaleController.reverse();
        widget.onTap();
      },
      onTapCancel: () => _scaleController.reverse(),
      child: ScaleTransition(
        scale: _scaleAnimation,
        child: widget.child,
      ),
    );
  }
}
