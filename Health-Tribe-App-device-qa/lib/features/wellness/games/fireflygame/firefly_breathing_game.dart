import 'dart:ui' as ui;
import 'package:flutter/material.dart';

import 'night_scene_painter.dart';
import 'tibetan_bowl_audio.dart';

/// Full-screen breathing meditation game with a night firefly scene,
/// animated sequential glow cycle, and synthesized Tibetan bowl audio.
///
/// Usage:
/// ```dart
/// Navigator.push(context, MaterialPageRoute(
///   builder: (_) => const FireflyBreathingGame(),
/// ));
/// ```
class FireflyBreathingGame extends StatefulWidget {
  const FireflyBreathingGame({super.key});

  @override
  State<FireflyBreathingGame> createState() => _FireflyBreathingGameState();
}

class _FireflyBreathingGameState extends State<FireflyBreathingGame>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // ── Breathing cycle: 14 steps × 1.2s = 16.8s total ──
  static const Duration _cycleDuration = Duration(milliseconds: 16800);

  late AnimationController _breathController;
  late Animation<double> _breathProgress;

  // ── Firefly floating animations (3 different speeds) ──
  late AnimationController _float1Controller;
  late AnimationController _float2Controller;
  late AnimationController _float3Controller;
  late Animation<double> _float1;
  late Animation<double> _float2;
  late Animation<double> _float3;

  // ── Overlay fade ──
  late AnimationController _overlayController;
  late Animation<double> _overlayOpacity;

  // ── Audio ──
  final TibetanBowlAudio _audio = TibetanBowlAudio();
  int _lastStep = -1;
  bool _isPlaying = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Pre-cache audio clips so they are ready instantly
    _audio.initializePlayers();

    // Breathing cycle (repeats indefinitely)
    _breathController = AnimationController(
      vsync: this,
      duration: _cycleDuration,
    );
    _breathProgress = Tween<double>(
      begin: 0,
      end: 1,
    ).animate(_breathController);
    _breathController.addListener(_onBreathTick);

    // Floating animations (alternate back and forth like the CSS originals)
    _float1Controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5000),
    )..repeat(reverse: true);
    _float1 = Tween<double>(begin: 0, end: -1).animate(
      CurvedAnimation(parent: _float1Controller, curve: Curves.easeInOut),
    );

    _float2Controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 6000),
    )..repeat(reverse: true);
    _float2 = Tween<double>(begin: 0, end: 0.8).animate(
      CurvedAnimation(parent: _float2Controller, curve: Curves.easeInOut),
    );

    _float3Controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5500),
    )..repeat(reverse: true);
    _float3 = Tween<double>(begin: 0, end: -1.2).animate(
      CurvedAnimation(parent: _float3Controller, curve: Curves.easeInOut),
    );

    // Overlay fade-out (3s ease-out, matching the CSS transition)
    _overlayController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    _overlayOpacity = Tween<double>(begin: 1, end: 0).animate(
      CurvedAnimation(parent: _overlayController, curve: Curves.easeOut),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_isPlaying) {
        _breathController.repeat();
      }
      _float1Controller.repeat(reverse: true);
      _float2Controller.repeat(reverse: true);
      _float3Controller.repeat(reverse: true);
    } else {
      _breathController.stop();
      _float1Controller.stop();
      _float2Controller.stop();
      _float3Controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _breathController.removeListener(_onBreathTick);
    _breathController.dispose();
    _float1Controller.dispose();
    _float2Controller.dispose();
    _float3Controller.dispose();
    _overlayController.dispose();
    _audio.dispose();
    super.dispose();
  }

  /// Start the breathing meditation.
  void _startMeditation() {
    setState(() => _isPlaying = true);
    _overlayController.forward();
    _breathController.repeat();
  }

  void _handleBack() {
    _breathController.stop();
    _audio.stopAll();
    Navigator.of(context).maybePop();
  }

  /// Called every frame while the breathing animation is active.
  /// Syncs Tibetan bowl audio to the current step in the cycle.
  void _onBreathTick() {
    final progress = _breathProgress.value;
    final currentStep = (progress * 14).floor().clamp(0, 13);

    if (currentStep != _lastStep) {
      _lastStep = currentStep;

      if (currentStep < 6) {
        // INHALE: ascending bowl dings (steps 0–5)
        _audio.playDing(stepIndex: currentStep, volume: 0.85);
      } else if (currentStep == 6) {
        // APEX HOLD – silence
      } else if (currentStep > 6 && currentStep < 13) {
        // EXHALE: descending bowl dings (mirror of inhale)
        final descendingIndex = 12 - currentStep;
        _audio.playDing(stepIndex: descendingIndex, volume: 0.85);
      }
      // Step 13: TROUGH HOLD – silence
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _breathController.stop();
          _audio.stopAll();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF05050A),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // ── Night Scene (Isolated AnimatedBuilder repainting only canvas) ──
            ClipRect(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    _breathProgress,
                    _float1,
                    _float2,
                    _float3,
                  ]),
                  builder: (context, _) {
                    return CustomPaint(
                      painter: NightScenePainter(
                        breathProgress: _isPlaying ? _breathProgress.value : 0,
                        fireflyFloatOffsets: [
                          _float1.value,
                          _float2.value,
                          _float3.value,
                        ],
                        isPlaying: _isPlaying,
                      ),
                      size: Size.infinite,
                    );
                  },
                ),
              ),
            ),

            // ── Start Overlay (fades out over 3s) ──
            _buildAnimatedOverlay(),

            // ── Back button ──
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: IconButton(
                    icon: const Icon(
                      Icons.arrow_back_ios_new,
                      color: Colors.white54,
                      size: 22,
                    ),
                    onPressed: _handleBack,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAnimatedOverlay() {
    return AnimatedBuilder(
      animation: _overlayOpacity,
      builder: (context, child) {
        final opacity = _overlayOpacity.value;
        if (opacity <= 0.01) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: opacity < 0.1,
          child: Opacity(opacity: opacity, child: child),
        );
      },
      child: _buildOverlayContent(),
    );
  }

  Widget _buildOverlayContent() {
    return Container(
      color: const Color(0xD905050A), // 85% opacity
      child: ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // ── Title ──
                    Text(
                      'Night Firefly Meditation',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: const Color(0xFFE6E3C1),
                        fontSize: 28,
                        fontFamily: 'Georgia',
                        letterSpacing: 3,
                        fontWeight: FontWeight.w400,
                        shadows: [
                          Shadow(
                            color: const Color(0xFFE6E3C1).withOpacity(0.5),
                            blurRadius: 15,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // ── Info box ──
                    Container(
                      constraints: const BoxConstraints(maxWidth: 450),
                      padding: const EdgeInsets.all(20),
                      // decoration: BoxDecoration(
                      //   color: Colors.white.withOpacity(0.05),
                      //   borderRadius: BorderRadius.circular(10),
                      //   border: Border.all(
                      //     color: Colors.white.withOpacity(0.1),
                      //   ),
                      // ),
                      child: const Text(
                        'Watch the fireflies glow in rhythm with '
                        'your breath.\nEach ding of the Tibetan bowl '
                        'guides you deeper into calm.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFFA3A193),
                          fontSize: 15,
                          fontStyle: FontStyle.italic,
                          fontFamily: 'Georgia',
                          height: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 30),

                    // ── Start button ──
                    _BeginButton(onPressed: _startMeditation),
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

// ─────────────────────────────────────────────────────────
// Animated "Begin Meditation" button with pulsing glow
// ─────────────────────────────────────────────────────────

class _BeginButton extends StatefulWidget {
  final VoidCallback onPressed;
  const _BeginButton({required this.onPressed});

  @override
  State<_BeginButton> createState() => _BeginButtonState();
}

class _BeginButtonState extends State<_BeginButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.2, end: 0.6).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                color: Color.fromRGBO(140, 255, 0, _pulse.value),
                blurRadius: 20,
                spreadRadius: 2,
              ),
            ],
          ),
          child: child,
        );
      },
      child: OutlinedButton(
        onPressed: widget.onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 15),
          side: const BorderSide(color: Color(0xFF8CFF00), width: 2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
        ),
        child: const Text(
          'Begin Meditation',
          style: TextStyle(
            color: Color(0xFF8CFF00),
            fontSize: 18,
            fontFamily: 'Georgia',
            letterSpacing: 2,
          ),
        ),
      ),
    );
  }
}
