import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import 'congratulation_commitment_screen.dart';

/// Shared concentric glowing green "Hold to join" button with smooth progress
/// animation and progressive tactile haptics.
class ChallengeHoldToJoinButton extends StatefulWidget {
  const ChallengeHoldToJoinButton({
    super.key,
    this.buttonKey,
    this.onHoldComplete,
    this.label = 'Hold to join challenge',
    this.duration = const Duration(milliseconds: 800),
  });

  final Key? buttonKey;
  final VoidCallback? onHoldComplete;
  final String label;
  final Duration duration;

  @override
  State<ChallengeHoldToJoinButton> createState() =>
      _ChallengeHoldToJoinButtonState();
}

class _ChallengeHoldToJoinButtonState extends State<ChallengeHoldToJoinButton>
    with SingleTickerProviderStateMixin {
  static const _hapticMilestones = <double>[0.22, 0.42, 0.60, 0.76, 0.90];

  late final AnimationController _controller;
  int _nextMilestoneIndex = 0;
  bool _pressing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addListener(_onTick)
      ..addStatusListener(_onStatus);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onTick)
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  void _onTick() {
    if (!_pressing) return;
    final value = _controller.value;
    while (_nextMilestoneIndex < _hapticMilestones.length &&
        value >= _hapticMilestones[_nextMilestoneIndex]) {
      _nextMilestoneIndex++;
      unawaited(HapticFeedback.selectionClick());
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _pressing) {
      _pressing = false;
      _nextMilestoneIndex = 0;
      unawaited(_playCompletionHaptic());
      _controller.reset();
      widget.onHoldComplete?.call();
    }
  }

  Future<void> _playCompletionHaptic() async {
    await HapticFeedback.heavyImpact();
    await Future<void>.delayed(const Duration(milliseconds: 70));
    if (mounted) {
      await HapticFeedback.lightImpact();
    }
  }

  void _startHold() {
    if (widget.onHoldComplete == null || _pressing) return;
    setState(() {
      _pressing = true;
      _nextMilestoneIndex = 0;
    });
    unawaited(HapticFeedback.lightImpact());
    _controller.forward(from: 0);
  }

  void _cancelHold() {
    if (!_pressing && _controller.value == 0) return;
    setState(() {
      _pressing = false;
      _nextMilestoneIndex = 0;
    });
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 10),
      child: Semantics(
        button: true,
        label: 'Hold to start challenge',
        enabled: widget.onHoldComplete != null,
        onLongPress: widget.onHoldComplete,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              key: widget.buttonKey,
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _startHold(),
              onTapUp: (_) => _cancelHold(),
              onTapCancel: _cancelHold,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final t = _controller.value;
                  final overallScale = 1.0 + (t * 0.06);
                  const rings = <(double, Color, double)>[
                    (84.0, Color(0xFFC3F8D9), 0.0),
                    (64.0, Color(0xFF8BF0B7), 1.4),
                    (46.0, Color(0xFF55EB9B), 2.8),
                  ];
                  return Transform.scale(
                    scale: overallScale,
                    child: SizedBox(
                      width: 84,
                      height: 84,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          for (final (size, color, phase) in rings)
                            Transform.scale(
                              scale: _pressing
                                  ? 1.0 +
                                        0.045 *
                                            math.sin((t * 4 * math.pi) - phase)
                                  : 1.0,
                              child: Container(
                                width: size,
                                height: size,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          child!,
                        ],
                      ),
                    ),
                  );
                },
                child: const Text(
                  'Hold',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              widget.label,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// Runs the shared commitment celebration + "Sealed !" flow:
/// 1. [CongratulationCommitmentScreen] (pulsing green waves, 2s)
/// 2. Calls [onJoin] to persist enrollment
/// 3. Shows [_ChallengeSealedScreen] (`sealed.svg` + `"Sealed !"`, 1.4s)
/// 4. Returns to caller and invokes [onComplete]
Future<void> showChallengeSealedFlow({
  required BuildContext context,
  required Future<bool> Function() onJoin,
  FutureOr<void> Function()? onComplete,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (commitCtx) => CongratulationCommitmentScreen(
        autoCloseAfter: const Duration(seconds: 2),
        onClose: () async {
          bool joined = false;
          try {
            joined = await onJoin();
          } catch (_) {
            joined = false;
          }
          if (!commitCtx.mounted) return;
          if (!joined) {
            Navigator.of(commitCtx).pop();
            return;
          }
          Navigator.of(commitCtx).pushReplacement(
            MaterialPageRoute(
              builder: (sealedCtx) => _ChallengeSealedScreen(
                onComplete: () {
                  if (sealedCtx.mounted && Navigator.of(sealedCtx).canPop()) {
                    Navigator.of(sealedCtx).pop();
                  }
                  onComplete?.call();
                },
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _ChallengeSealedScreen extends StatefulWidget {
  const _ChallengeSealedScreen({required this.onComplete});

  final VoidCallback onComplete;

  @override
  State<_ChallengeSealedScreen> createState() => _ChallengeSealedScreenState();
}

class _ChallengeSealedScreenState extends State<_ChallengeSealedScreen> {
  Timer? _autoTransitionTimer;
  bool _completed = false;

  void _triggerComplete() {
    if (_completed) return;
    _completed = true;
    _autoTransitionTimer?.cancel();
    widget.onComplete();
  }

  @override
  void initState() {
    super.initState();
    _autoTransitionTimer = Timer(const Duration(milliseconds: 1400), () {
      _triggerComplete();
    });
  }

  @override
  void dispose() {
    _autoTransitionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFBFBFB),
      body: SafeArea(
        child: InkWell(
          onTap: _triggerComplete,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SvgPicture.asset(
                  'assets/images/sealed.svg',
                  height: 260,
                  fit: BoxFit.contain,
                ),
                const SizedBox(height: 24),
                Text(
                  'Sealed !',
                  style: GoogleFonts.dmSans(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF222222),
                    letterSpacing: -0.4,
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
