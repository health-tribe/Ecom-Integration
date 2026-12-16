import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/transformation/transformation_page.dart';
import 'package:lottie/lottie.dart';

class TransformationCompletePage extends StatefulWidget {
  const TransformationCompletePage({
    super.key,
    this.onShare,
    this.onBackHome,
    this.restDayMode = false,
    this.firstExerciseMode = false,
    this.workoutTitle,
    this.sourceType, // 'challenge', 'series', 'plan'
    this.customSubtitle,
  });

  final VoidCallback? onShare;
  final VoidCallback? onBackHome;
  final bool restDayMode;
  final bool firstExerciseMode;
  final String? workoutTitle;
  final String? sourceType;
  final String? customSubtitle;

  static const _accentGreen = Color(0xFF1CB85A);
  static const _panelYellow = Color(0xFFFFE663);

  @override
  State<TransformationCompletePage> createState() =>
      _TransformationCompletePageState();
}

class _TransformationCompletePageState extends State<TransformationCompletePage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<Offset> _topSlideAnimation;
  late final Animation<Offset> _bottomSlideAnimation;
  late final Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    );
    _topSlideAnimation =
        Tween<Offset>(begin: const Offset(0, -1.25), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _animationController,
            curve: Curves.easeOutCubic,
          ),
        );
    _bottomSlideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.34), end: Offset.zero).animate(
          CurvedAnimation(
            parent: _animationController,
            curve: Curves.easeOutCubic,
          ),
        );
    _fadeAnimation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeOut,
    );
    _animationController.forward();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  void _handleShare(BuildContext context) {
    if (widget.onShare != null) {
      widget.onShare!.call();
      return;
    }

    final title = widget.workoutTitle ?? 'workout';
    final shareText = '🎉 I just completed "$title" on Health Tribe! 🏆 Stay fit, stay healthy!';
    Clipboard.setData(ClipboardData(text: shareText));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: TransformationCompletePage._accentGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: Text(
          'Workout summary copied to clipboard! Ready to share.',
          style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, color: Colors.white),
        ),
      ),
    );
  }

  void _handleBackHome(BuildContext context) {
    if (widget.onBackHome != null) {
      try {
        widget.onBackHome!.call();
        return;
      } catch (_) {}
    }

    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const TransformationPage()),
      (route) => false,
    );
  }

  String get _returnButtonLabel {
    if (widget.sourceType == 'challenge') {
      return 'Back to Challenges';
    } else if (widget.sourceType == 'series') {
      return 'Back to Series';
    }
    return 'Return';
  }

  List<String> get _dynamicMessageLines {
    if (widget.customSubtitle != null && widget.customSubtitle!.trim().isNotEmpty) {
      return [widget.customSubtitle!];
    }
    if (widget.firstExerciseMode) {
      return const [
        'Take a moment and celebrate!',
        "You've completed your first win!",
      ];
    }
    if (widget.restDayMode) {
      return const [
        'Rest is part of the work.',
        'Keep your body recovered.',
      ];
    }
    if (widget.workoutTitle != null && widget.workoutTitle!.trim().isNotEmpty) {
      return [
        'You crushed "${widget.workoutTitle!.trim()}"!',
        'Consistency builds greatness.',
      ];
    }
    return const [
      'Take a moment and celebrate.',
      'You did amazing today!',
    ];
  }

  @override
  Widget build(BuildContext context) {
    final illustrationAsset = widget.firstExerciseMode
        ? 'assets/images/transform_congratulations.svg'
        : 'assets/images/character.svg';
    final messageLines = _dynamicMessageLines;
    final headline = widget.firstExerciseMode ? 'First Win Unlocked!' : 'Congratulations';

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SlideTransition(
                            position: _topSlideAnimation,
                            child: FadeTransition(
                              opacity: _fadeAnimation,
                              child: SizedBox(
                                width: 80,
                                height: 80,
                                child: Lottie.asset(
                                  'assets/animations/Success Checkmark.json',
                                  repeat: true,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          SlideTransition(
                            position: _bottomSlideAnimation,
                            child: FadeTransition(
                              opacity: _fadeAnimation,
                              child: Text(
                                headline,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.dmSans(
                                  fontSize: 28,
                                  fontWeight: FontWeight.bold,
                                  color: TransformationCompletePage._accentGreen,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          SlideTransition(
                            position: _bottomSlideAnimation,
                            child: FadeTransition(
                              opacity: _fadeAnimation,
                              child: SvgPicture.asset(
                                illustrationAsset,
                                height: 240,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          SlideTransition(
                            position: _bottomSlideAnimation,
                            child: FadeTransition(
                              opacity: _fadeAnimation,
                              child: Column(
                                children: messageLines
                                    .map(
                                      (line) => Padding(
                                        padding: const EdgeInsets.only(bottom: 4),
                                        child: Text(
                                          line,
                                          textAlign: TextAlign.center,
                                          style: GoogleFonts.dmSans(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: const Color(0xFF475569),
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SlideTransition(
                  position: _bottomSlideAnimation,
                  child: FadeTransition(
                    opacity: _fadeAnimation,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!widget.restDayMode) ...[
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton(
                              onPressed: () => _handleShare(context),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    TransformationCompletePage._accentGreen,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              child: Text(
                                'Share your progress',
                                style: GoogleFonts.dmSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: widget.restDayMode
                              ? ElevatedButton(
                                  onPressed: () => _handleBackHome(context),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor:
                                        TransformationCompletePage._accentGreen,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                  child: Text(
                                    'Completed',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                )
                              : OutlinedButton(
                                  onPressed: () => _handleBackHome(context),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: const Color(0xFFFAFAFA),
                                    foregroundColor: const Color(0xFF1E1E1E),
                                    side: const BorderSide(
                                        color: Color(0xFF1E1E1E), width: 1.2),
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                  child: Text(
                                    _returnButtonLabel,
                                    style: GoogleFonts.dmSans(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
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
