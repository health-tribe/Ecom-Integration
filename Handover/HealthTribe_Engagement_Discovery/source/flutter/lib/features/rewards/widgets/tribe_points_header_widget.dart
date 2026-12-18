import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/features/rewards/providers/tribe_rewards_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/tribe_rewards_screen.dart';

/// Reusable Tribe Points widget embedded in the Home screen header.
/// Displays authoritative balance, animates balance increments smoothly,
/// shows a brief floating award badge, and opens the Tribe Rewards screen on tap.
class TribePointsHeaderWidget extends ConsumerStatefulWidget {
  final bool showCounter;

  const TribePointsHeaderWidget({
    super.key,
    this.showCounter = true,
  });

  @override
  ConsumerState<TribePointsHeaderWidget> createState() =>
      _TribePointsHeaderWidgetState();
}

class _TribePointsHeaderWidgetState extends ConsumerState<TribePointsHeaderWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _floatingBadgeController;
  late final Animation<double> _badgeFadeAnimation;
  late final Animation<Offset> _badgeSlideAnimation;
  late final Animation<double> _coinScaleAnimation;

  int _displayedBalance = 0;
  int? _pendingAwardAmount;

  @override
  void initState() {
    super.initState();

    _floatingBadgeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _badgeFadeAnimation = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOut)),
        weight: 25,
      ),
      TweenSequenceItem(
        tween: ConstantTween<double>(1.0),
        weight: 45,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.0).chain(CurveTween(curve: Curves.easeIn)),
        weight: 30,
      ),
    ]).animate(_floatingBadgeController);

    _badgeSlideAnimation = Tween<Offset>(
      begin: const Offset(0.0, 0.4),
      end: const Offset(0.0, -1.2),
    ).animate(
      CurvedAnimation(
        parent: _floatingBadgeController,
        curve: Curves.easeOutCubic,
      ),
    );

    _coinScaleAnimation = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.35).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.35, end: 1.0).chain(CurveTween(curve: Curves.easeIn)),
        weight: 65,
      ),
    ]).animate(
      CurvedAnimation(
        parent: _floatingBadgeController,
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  void dispose() {
    _floatingBadgeController.dispose();
    super.dispose();
  }

  void _triggerRewardAnimation(int awardedPoints, int targetBalance) {
    if (mounted) {
      setState(() {
        _pendingAwardAmount = awardedPoints;
      });
    } else {
      _pendingAwardAmount = awardedPoints;
    }

    final disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations) {
      if (mounted) {
        setState(() {
          _displayedBalance = targetBalance;
          _pendingAwardAmount = null;
        });
      }
      ref.read(tribeRewardsProvider.notifier).consumeAwardAnimation();
      return;
    }

    try {
      HapticFeedback.lightImpact();
    } catch (_) {}

    _floatingBadgeController.forward(from: 0.0).then((_) {
      if (mounted) {
        setState(() {
          _pendingAwardAmount = null;
        });
      }
      ref.read(tribeRewardsProvider.notifier).consumeAwardAnimation();
    });
  }

  void _openRewardsScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const TribeRewardsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<TribeRewardsState>(tribeRewardsProvider, (previous, next) {
      final award = next.unconsumedAward;
      if (award != null && _pendingAwardAmount == null) {
        _triggerRewardAnimation(award.awardedPoints, award.newBalance);
      }
    });

    final rewardsState = ref.watch(tribeRewardsProvider);
    final summary = rewardsState.summary;
    final targetBalance = summary?.availableBalance ?? 0;
    if (_displayedBalance != targetBalance && _pendingAwardAmount == null) {
      _displayedBalance = targetBalance;
    }

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        Semantics(
          button: true,
          label: 'Tribe Rewards. Current balance: $_displayedBalance Tribe Points. Tap to open.',
          child: InkWell(
            onTap: _openRewardsScreen,
            borderRadius: BorderRadius.circular(20),
            child: widget.showCounter
                ? Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEA),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: const Color(0xFFFFD54F).withValues(alpha: 0.65),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Animated coin icon
                        AnimatedBuilder(
                          animation: _coinScaleAnimation,
                          builder: (context, child) {
                            return Transform.scale(
                              scale: _floatingBadgeController.isAnimating
                                  ? _coinScaleAnimation.value
                                  : 1.0,
                              child: child,
                            );
                          },
                          child: _buildCoinIcon(),
                        ),
                        const SizedBox(width: 6),
                        // Counter text or Loading skeleton
                        if (rewardsState.isLoading && summary == null)
                          _buildLoadingIndicator()
                        else
                          _buildAnimatedCounter(targetBalance),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(4),
                    child: AnimatedBuilder(
                      animation: _coinScaleAnimation,
                      builder: (context, child) {
                        return Transform.scale(
                          scale: _floatingBadgeController.isAnimating
                              ? _coinScaleAnimation.value
                              : 1.0,
                          child: child,
                        );
                      },
                      child: _buildCoinIcon(),
                    ),
                  ),
          ),
        ),

        // Floating "+XX TP" award banner
        if (_pendingAwardAmount != null)
          Positioned(
            top: -12,
            child: SlideTransition(
              position: _badgeSlideAnimation,
              child: FadeTransition(
                opacity: _badgeFadeAnimation,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F9D58),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '+$_pendingAwardAmount TP',
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCoinIcon() {
    final size = widget.showCounter ? 22.0 : 28.0;
    return SvgPicture.asset(
      'assets/images/points-reward.svg',
      width: size,
      height: size,
    );
  }

  Widget _buildLoadingIndicator() {
    return SizedBox(
      width: 28,
      height: 10,
      child: Center(
        child: Container(
          width: 24,
          height: 6,
          decoration: BoxDecoration(
            color: const Color(0xFFFFD54F).withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedCounter(int targetBalance) {
    return TweenAnimationBuilder<int>(
      tween: IntTween(
        begin: _displayedBalance,
        end: targetBalance,
      ),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (context, val, child) {
        return Text(
          '$val TP',
          style: GoogleFonts.dmSans(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF8D5300),
            letterSpacing: -0.2,
          ),
        );
      },
    );
  }
}
