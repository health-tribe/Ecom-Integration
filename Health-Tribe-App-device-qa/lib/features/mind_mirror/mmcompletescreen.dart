import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lottie/lottie.dart';

class MindMirrorCompleteScreen extends StatefulWidget {
  const MindMirrorCompleteScreen({
    super.key,
    this.onComplete,
    this.title = 'Completed',
    this.buttonLabel = 'Claim Points (Coming Soon)',
  });

  final VoidCallback? onComplete;
  final String title;
  final String buttonLabel;

  static const _accentGreen = Color(0xFF1CB85A);
  static const _glowYellow = Color(0xFFFFF3B0);
  static const _illustrationAsset =
      'assets/images/mind_mirror_completed_dancing.svg';

  @override
  State<MindMirrorCompleteScreen> createState() =>
      _MindMirrorCompleteScreenState();
}

class _MindMirrorCompleteScreenState extends State<MindMirrorCompleteScreen>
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

  void _handleBack(BuildContext context) {
    if (widget.onComplete != null) {
      widget.onComplete!.call();
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final imageHeight = screenHeight * 0.42;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    tooltip: 'Close and return to Mind Mirror',
                    onPressed: () => _handleBack(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.black),
                  ),
                ),
                const SizedBox(height: 8),
                SlideTransition(
                  position: _topSlideAnimation,
                  child: FadeTransition(
                    opacity: _fadeAnimation,
                    child: Container(
                      width: 100,
                      height: 100,
                      child: Lottie.asset(
                        'assets/animations/Success Checkmark.json',

                        repeat: true,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: SlideTransition(
                    position: _bottomSlideAnimation,
                    child: FadeTransition(
                      opacity: _fadeAnimation,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            widget.title,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.dmSans(
                              fontSize: 40,
                              fontWeight: FontWeight.w700,
                              color: MindMirrorCompleteScreen._accentGreen,
                              height: 1,
                            ),
                          ),
                          const SizedBox(height: 28),
                          Expanded(
                            child: Stack(
                              alignment: Alignment.bottomCenter,
                              children: [
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: Container(
                                    height: imageHeight.clamp(260.0, 380.0),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: RadialGradient(
                                        colors: [
                                          MindMirrorCompleteScreen._glowYellow
                                              .withValues(alpha: 0.95),
                                          MindMirrorCompleteScreen._glowYellow
                                              .withValues(alpha: 0.55),
                                          MindMirrorCompleteScreen._glowYellow
                                              .withValues(alpha: 0.12),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.bottomCenter,
                                  child: SvgPicture.asset(
                                    MindMirrorCompleteScreen._illustrationAsset,
                                    height: imageHeight.clamp(240.0, 360.0),
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            height: 54,
                            child: ElevatedButton(
                              onPressed:
                                  null, // Points claiming will be connected to gamification.
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    MindMirrorCompleteScreen._accentGreen,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                textStyle: GoogleFonts.dmSans(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: Text(widget.buttonLabel),
                            ),
                          ),
                        ],
                      ),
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
