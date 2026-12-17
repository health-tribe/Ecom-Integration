import 'dart:async';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_coordinator.dart';
import 'package:health_tribe_app/features/wellness/reset/EmotionPage.dart';
import 'package:health_tribe_app/features/wellness/reset/breakloop.dart';
import 'package:health_tribe_app/features/wellness/reset/breakloopscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/breaktheloopscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/widget/loopbrokencard.dart';
import 'package:health_tribe_app/features/wellness/reset/widget/reset_step_progress_header.dart';
import 'package:lottie/lottie.dart';

class VictoryScreen extends StatelessWidget {
  const VictoryScreen({super.key});

  void _clearResetState() {
    AppState.gateElements = [];
    AppState.selectedEmotion = null;
    AppState.selectedThoughts = [];
    AppState.selectedThoughtBattleCopies = {};
    AppState.defeatedGhosts = [];
  }

  @override
  Widget build(BuildContext context) {
    final isRelationship = AppState.context == 'relationships';
    ThoughtBattleCopy? dynamicActionCopy;
    for (final thought in AppState.selectedThoughts) {
      final copy = AppState.selectedThoughtBattleCopies[thought];
      if (copy != null && copy.takeAction.trim().isNotEmpty) {
        dynamicActionCopy = copy;
        break;
      }
    }
    final dynamicActionText = dynamicActionCopy?.takeAction.trim() ?? '';
    final dynamicLottieUrl = dynamicActionCopy?.lottieUrl.trim() ?? '';
    final fallbackActionText = isRelationship
        ? '"My doctor said I\'m lacking Vitamin U."'
        : 'Stand-Up and touch your feet\nwith your hand.';
    final backgroundColor = isRelationship
        ? const Color(0xFFFFEBED)
        : const Color(0xFFFFFBE3);
    final actionShape = isRelationship
        ? LoopBrokenActionCardShape.relationshipEllipse
        : LoopBrokenActionCardShape.workspaceRectangle;
    final mediaBackgroundColor = isRelationship
        ? const Color(0xFFFB3748)
        : const Color(0xFFFFF4AE);
    final actionTextColor = isRelationship
        ? const Color(0xFFFB3748)
        : const Color(0xFF14AE5C);

    return SafeArea(
      maintainBottomViewPadding: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - 16,
              ),
              child: IntrinsicHeight(
                child: Column(
                  children: [
                    const SizedBox(height: 12),
                    ResetStepProgressHeader(
                      currentStep: 5,
                      totalSteps: 5,
                      title: 'Take Action',
                      onBack: () => Navigator.maybePop(context),
                    ),
                    const SizedBox(height: 24),
                    Container(
                      width: 72,
                      height: 72,
                      decoration: const BoxDecoration(
                        color: Color(0xFFE6F7F1),
                        shape: BoxShape.circle,
                      ),
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: _LoopBrokenAnimation(),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Loop Broken',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF111827),
                        letterSpacing: 0.1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const SizedBox.shrink(),
                    const SizedBox(height: 40),
                    LoopBrokenActionCard(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.36,
                      lottieUrl: dynamicLottieUrl,
                      actionText: dynamicActionText.isNotEmpty
                          ? dynamicActionText
                          : fallbackActionText,
                      actionTextColor: actionTextColor,
                      backgroundColor: backgroundColor,
                      mediaBackgroundColor: mediaBackgroundColor,
                      shape: actionShape,
                    ),
                    const Spacer(),
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.of(context).pushAndRemoveUntil(
                            MaterialPageRoute(
                              builder: (context) => const Breakloopscreen(),
                            ),
                            (route) => route.isFirst,
                          );
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (context) => const BreakloopPage(),
                            ),
                          );
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (context) => EmotionPage(
                                l0Slug: AppState.context,
                                title: AppState.context == 'relationships'
                                    ? 'Relationships'
                                    : 'Workspace',
                              ),
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF14AE5C),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                          elevation: 0,
                        ),
                        child: const Text(
                          'Select another emotion',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _LoopBrokenAnimation extends StatefulWidget {
  const _LoopBrokenAnimation();

  @override
  State<_LoopBrokenAnimation> createState() => _LoopBrokenAnimationState();
}

class _LoopBrokenAnimationState extends State<_LoopBrokenAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  int _playCount = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _playCount++;
        if (_playCount < 2 && mounted) {
          _controller.forward(from: 0.0);
        }
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Lottie.asset(
      'assets/animations/Link Broken.json',
      controller: _controller,
      fit: BoxFit.contain,
      onLoaded: (composition) {
        _controller.duration = composition.duration;
        if (_playCount == 0) {
          _controller.forward();
        }
      },
    );
  }
}

class GreenSplashScreen extends StatefulWidget {
  const GreenSplashScreen({super.key});

  @override
  State<GreenSplashScreen> createState() => _GreenSplashScreenState();
}

class _GreenSplashScreenState extends State<GreenSplashScreen>
    with SingleTickerProviderStateMixin {
  static const Color _splashColor = Color(0xFF14AE5C);
  late final AnimationController _rippleController;
  bool _hasOpenedVictory = false;

  @override
  void initState() {
    super.initState();
    _rippleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _openVictoryScreen();
        }
      })
      ..forward();
  }

  void _openVictoryScreen() {
    if (_hasOpenedVictory || !mounted) return;
    _hasOpenedVictory = true;
    unawaited(
      TribeRewardsCoordinator.claimReward(
        context: context,
        activityType: 'reset',
        activityId: 'reset_${AppState.context}_${DateTime.now().millisecondsSinceEpoch}',
        points: 25,
        title: 'Reset Session Completed',
      ),
    );
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) => const Scaffold(
          backgroundColor: Color(0xFFF8FAFC),
          body: VictoryScreen(),
        ),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
  }

  @override
  void dispose() {
    _rippleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _splashColor,
      body: AnimatedBuilder(
        animation: _rippleController,
        builder: (context, child) {
          return CustomPaint(
            painter: _GreenRipplePainter(
              progress: _rippleController.value,
            ),
            child: const SizedBox.expand(),
          );
        },
      ),
    );
  }
}

class _GreenRipplePainter extends CustomPainter {
  final double progress;

  const _GreenRipplePainter({
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final rippleProgress = Curves.easeOutCubic.transform(progress);
    final maxRadius = Offset(size.width / 2, size.height / 2).distance + 10;
    final radius = maxRadius * rippleProgress;
    final fillPaint = Paint()
      ..color = Colors.white.withOpacity(0.32)
      ..style = PaintingStyle.fill;
    final edgePaint = Paint()
      ..color = Colors.white.withOpacity(0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, fillPaint);
    canvas.drawCircle(center, radius, edgePaint);
  }

  @override
  bool shouldRepaint(covariant _GreenRipplePainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}


