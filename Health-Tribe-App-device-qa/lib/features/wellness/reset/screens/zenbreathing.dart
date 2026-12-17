import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/features/wellness/games/fireflygame/firefly_breathing_game.dart';
import 'package:health_tribe_app/features/wellness/reset/burnitscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/screens/tune_state_screen.dart';
import 'package:health_tribe_app/features/wellness/reset/breaktheloopscreen.dart';
import 'package:health_tribe_app/features/mind_mirror/mmcompletescreen.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';

class Zenbreathing extends StatelessWidget {
  const Zenbreathing({super.key});

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 44,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton(
                          onPressed: () => Navigator.maybePop(context),
                          padding: EdgeInsets.zero,
                          alignment: Alignment.centerLeft,
                          constraints: const BoxConstraints(
                            minWidth: 40,
                            minHeight: 40,
                          ),
                          splashRadius: 24,
                          icon: SvgPicture.asset(
                            'assets/images/profile_back_button.svg',
                            width: 11,
                            height: 20,
                            fit: BoxFit.contain,
                            colorFilter: const ColorFilter.mode(
                              Color(0xFF303030),
                              BlendMode.srcIn,
                            ),
                          ),
                        ),
                      ),
                      const Center(
                        child: Text(
                          'Zen Breathing',
                          style: TextStyle(
                            color: Color(0xFF303030),
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _GroundingActionCard(
                  title: 'Tune your inner state',
                  subtitle: 'Tune how you’re feeling',
                  iconAsset: 'assets/images/inner_state_character.svg',
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    Navigator.push(
                      context,
                      CupertinoPageRoute(
                        builder: (tunerContext) => TuneStateScreen(
                          initialTurbulence: AppState.turbulence,
                          initialIntensity: AppState.intensity,
                          onTurbulenceChanged: (value) =>
                              AppState.turbulence = value,
                          onIntensityChanged: (value) =>
                              AppState.intensity = value,
                          onNext: () {
                            Navigator.pushReplacement(
                              tunerContext,
                              buildResetSlideRoute(
                                MindMirrorCompleteScreen(
                                  title: 'Completed',
                                  buttonLabel: 'Return to home',
                                  onComplete: () {
                                    Navigator.of(
                                      context,
                                    ).popUntil((route) => route.isFirst);
                                  },
                                ),
                              ),
                            );
                          },
                          onBack: () => Navigator.maybePop(tunerContext),
                        ),
                      ),
                    );
                  },
                ),
                _GroundingActionCard(
                  title: 'Firefly breathing',
                  subtitle: 'Let you\'re feeling sink in',
                  iconAsset: 'assets/images/Fire_Fly_character.svg',
                  onTap: () {
                    Navigator.push(
                      context,
                      PageRouteBuilder(
                        pageBuilder: (context, animation, secondaryAnimation) =>
                            const FireflyBreathingGame(),
                        transitionsBuilder:
                            (context, animation, secondaryAnimation, child) {
                              return FadeTransition(
                                opacity: CurvedAnimation(
                                  parent: animation,
                                  curve: Curves.easeInOutCubic,
                                ),
                                child: child,
                              );
                            },
                        transitionDuration: const Duration(milliseconds: 350),
                      ),
                    );
                  },
                ),
                _GroundingActionCard(
                  title: 'Burn your thought',
                  subtitle: 'Let go all the negative energy',
                  iconAsset: 'assets/images/burn_your_thoughts_character.svg',
                  onTap: () {
                    Navigator.push(
                      context,
                      buildResetSlideRoute(const ScreenBurnPit()),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GroundingActionCard extends StatefulWidget {
  const _GroundingActionCard({
    required this.title,
    required this.subtitle,
    required this.iconAsset,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String iconAsset;
  final VoidCallback onTap;

  @override
  State<_GroundingActionCard> createState() => _GroundingActionCardState();
}

class _GroundingActionCardState extends State<_GroundingActionCard> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: _isPressed ? 0.975 : 1.0,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        child: Material(
          color: const Color(0xFFF5F5F7),
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias, // Clip children to this rounded border
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onHighlightChanged: (highlighted) {
              setState(() => _isPressed = highlighted);
            },
            onTap: widget.onTap,
            child: SizedBox(
              height: 100,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Text details aligned on the left as per Figma specs
                    Positioned(
                      left: 20,
                      right: 124,
                      top: 0,
                      bottom: 0,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF1D1D1F),
                              fontSize: 20,
                              fontWeight: FontWeight.w600, // SemiBold (600)
                              fontFamily: 'DM Sans',
                              height: 1.0, // line-height: 100%
                              letterSpacing: 0.0,
                            ),
                          ),
                          const SizedBox(height: 4), // gap: 4px
                          Text(
                            widget.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF86868B),
                              fontSize: 12,
                              fontWeight: FontWeight.w500, // Medium (500)
                              fontFamily: 'DM Sans',
                              height: 1.0, // line-height: 100%
                              letterSpacing: 0.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Character mascot positioned per Figma dimensions (143.46 x 106, top: 24, right: -32)
                    Positioned(
                      right: -32,
                      top: 24,
                      width: 143.46,
                      height: 106,
                      child: IgnorePointer(
                        child: SvgPicture.asset(
                          widget.iconAsset,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
