import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/features/wellness/reset/map_inner_state_screen.dart';
import 'package:vibration/vibration.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color _tuneStateInkColor = Color(0xFF0F172A);
const Color _tuneStateMutedColor = Color(0xFF94A3B8);
const MethodChannel _deviceFeedbackChannel = MethodChannel(
  'health_tribe_app/device_feedback',
);

Future<void> _playTuneStateVibration({int durationMs = 40}) async {
  try {
    final nativeVibrated =
        await _deviceFeedbackChannel.invokeMethod<bool>('vibrate', {
          'durationMs': durationMs.clamp(1, 500).toInt(),
          'amplitude': 255,
        }) ??
        false;
    if (nativeVibrated) {
      return;
    }

    final hasVibrator = await Vibration.hasVibrator();
    if (!hasVibrator) {
      debugPrint('TuneState vibration skipped: device has no vibrator.');
      return;
    }

    final hasCustomVibrations = await Vibration.hasCustomVibrationsSupport();
    if (!hasCustomVibrations) {
      await Vibration.vibrate();
      return;
    }

    final hasAmplitudeControl = await Vibration.hasAmplitudeControl();
    await Vibration.vibrate(
      duration: durationMs.clamp(1, 500).toInt(),
      amplitude: hasAmplitudeControl ? 255 : -1,
    );
  } catch (error) {
    debugPrint('TuneState vibration failed: $error');
    // Vibration support varies by device, so haptics stay optional.
  }
}

class TuneStateScreen extends StatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;
  final double initialTurbulence;
  final double initialIntensity;
  final ValueChanged<double>? onTurbulenceChanged;
  final ValueChanged<double>? onIntensityChanged;

  const TuneStateScreen({
    super.key,
    required this.onNext,
    required this.onBack,
    this.initialTurbulence = 50.0,
    this.initialIntensity = 50.0,
    this.onTurbulenceChanged,
    this.onIntensityChanged,
  });

  @override
  State<TuneStateScreen> createState() => _TuneStateScreenState();
}

class _TuneStateScreenState extends State<TuneStateScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;
  Stopwatch? _stopwatchInstance;
  Stopwatch get _stopwatch {
    _stopwatchInstance ??= Stopwatch()..start();
    return _stopwatchInstance!;
  }

  late double _turbulence;
  late double _intensity;
  bool _isActive = false; // State management: is the device transmitting?

  // Onboarding & Guide states
  bool _hasStarted = false;
  bool _startupVisible = true;
  int _guideStep = -1; // -1 means hidden

  // GlobalKeys for layout overlay spotlights
  final GlobalKey _visualizerKey = GlobalKey();
  final GlobalKey _baselineKey = GlobalKey();
  final GlobalKey _intensityKey = GlobalKey();
  final GlobalKey _powerKey = GlobalKey();

  static const List<Map<String, dynamic>> _emotions = [
    {'name': 'Overwhelmed', 'baseFreq': 432.0, 'complexity': 1.8, 'speed': 1.5},
    {'name': 'Sad', 'baseFreq': 396.0, 'complexity': 1.0, 'speed': 0.8},
    {'name': 'Anxious', 'baseFreq': 528.0, 'complexity': 2.8, 'speed': 2.2},
    {'name': 'Annoyed', 'baseFreq': 285.0, 'complexity': 3.5, 'speed': 3.0},
    {'name': 'Burnout', 'baseFreq': 174.0, 'complexity': 4.5, 'speed': 4.0},
  ];

  @override
  void initState() {
    super.initState();
    _turbulence = widget.initialTurbulence;
    _intensity = widget.initialIntensity;
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 280), () {
        if (mounted) {
          unawaited(_playEntryFeedback());
        }
      });
    });
  }

  void _onEmotionSelected(double value) {
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      _turbulence = value;
      _startupVisible = false;
    });

    // Fade out transition is 400ms, then set _hasStarted = true and trigger tour if first time
    Future.delayed(const Duration(milliseconds: 400), () async {
      if (!mounted) return;
      setState(() {
        _hasStarted = true;
      });

      try {
        final prefs = await SharedPreferences.getInstance();
        final hasSeen = prefs.getBool('has_seen_tune_state_tour') ?? false;
        if (!hasSeen && mounted) {
          setState(() {
            _guideStep = 0;
          });
        }
      } catch (_) {}
    });
  }

  void _finishTour() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('has_seen_tune_state_tour', true);
    } catch (_) {}
    if (mounted) {
      setState(() {
        _guideStep = -1;
      });
    }
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  Future<void> _playEntryFeedback() async {
    await HapticFeedback.selectionClick();
    unawaited(_playTuneStateVibration(durationMs: 18));
    await Future<void>.delayed(const Duration(milliseconds: 70));
    await HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await HapticFeedback.heavyImpact();
    unawaited(_playTuneStateVibration(durationMs: 36));
  }

  bool _isNavigating = false;

  void _handleSetBaselineTap() {
    if (_isNavigating) return;

    unawaited(HapticFeedback.selectionClick());
    unawaited(HapticFeedback.mediumImpact());
    unawaited(_playTuneStateVibration(durationMs: 40));

    if (!_isActive) {
      // If it is off, turn it on so the user sees the active graphs
      setState(() {
        _isActive = true;
        _isNavigating = true;
      });
      // Wait 3 seconds so the user can see the graphs running, then navigate
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) {
          widget.onNext();
        }
      });
    } else {
      // If it is already on, navigate immediately
      widget.onNext();
    }
  }

  void _setTurbulence(double value) {
    setState(() => _turbulence = value);
    widget.onTurbulenceChanged?.call(value);
  }

  void _setIntensity(double value) {
    setState(() => _intensity = value);
    widget.onIntensityChanged?.call(value);
  }

  // Trigonometric Emotion Interpolation Engine (Lerp)
  Map<String, dynamic> _getInterpolatedEmotion(double value) {
    final scaled = (value / 100.0) * (_emotions.length - 1);
    final lowerIdx = scaled.floor().clamp(0, _emotions.length - 1);
    final upperIdx = scaled.ceil().clamp(0, _emotions.length - 1);
    final t = scaled - lowerIdx;

    final lower = _emotions[lowerIdx];
    final upper = _emotions[upperIdx];

    final double baseFreq =
        lower['baseFreq'] + (upper['baseFreq'] - lower['baseFreq']) * t;
    final double complexity =
        lower['complexity'] + (upper['complexity'] - lower['complexity']) * t;
    final double speed = lower['speed'] + (upper['speed'] - lower['speed']) * t;
    final String name = t < 0.5 ? lower['name'] : upper['name'];

    return {
      'name': name,
      'baseFreq': baseFreq,
      'complexity': complexity,
      'speed': speed,
    };
  }

  @override
  Widget build(BuildContext context) {
    // 1. Calculate the active emotional data at the current dial percentage
    final emotionData = _getInterpolatedEmotion(_turbulence);
    final String emotionName = emotionData['name'];
    final double frequency = emotionData['baseFreq'];
    final double complexity = emotionData['complexity'];
    final double speed = emotionData['speed'];

    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          SafeArea(
            top: false,
            child: Column(
              children: [
                // Premium Transparent AppBar directly on the chassis
                Container(
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 12,
                    left: 12,
                    right: 12,
                    bottom: 12,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: widget.onBack,
                        icon: const Icon(
                          Icons.chevron_left,
                          size: 32,
                          color: Colors.black,
                        ),
                      ),
                      const Expanded(
                        child: Text(
                          'Tune State',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                            color: _tuneStateInkColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),

                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final availableHeight = constraints.maxHeight;

                      // Compute sizes dynamically based on constraints
                      final double waveHeight = (availableHeight * 0.22).clamp(
                        110.0,
                        160.0,
                      );
                      final double dialSize = (availableHeight * 0.16).clamp(
                        100.0,
                        126.0,
                      );
                      final double powerButtonSize = (availableHeight * 0.15)
                          .clamp(100.0, 120.0);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Spacer(flex: 1),

                          // 2. Keep the original 24px horizontal padding for the header
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: _TuneStateOutputHeader(
                              emotionName: emotionName,
                              frequency: frequency,
                              isActive: _isActive,
                            ),
                          ),

                          const Spacer(flex: 1),

                          // 3. The wave Container now has 0 horizontal padding (spans edge-to-edge)
                          Container(
                            key: _visualizerKey,
                            height: waveHeight,
                            width: double.infinity,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(28),
                              child: AnimatedBuilder(
                                animation: _waveController,
                                builder: (context, child) {
                                  return CustomPaint(
                                    painter: _TuneWavePainter(
                                      animation:
                                          _stopwatch.elapsedMilliseconds /
                                          1000.0,
                                      intensity: _intensity,
                                      complexity: complexity,
                                      speed: speed,
                                      isActive: _isActive,
                                      activeColor: const Color(0xFF14AE5C),
                                      standbyColor: const Color(0xFFF98525),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),

                          const Spacer(flex: 2),

                          // 4. Wrap the rest of the widgets in a Padding container to restore their 24px layout
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _TuneDialWidget(
                                  key: _baselineKey,
                                  label: 'EMOTION',
                                  value: _turbulence,
                                  onChanged: _setTurbulence,
                                  dialSize: dialSize,
                                  snapPoints: const [
                                    0.0,
                                    25.0,
                                    50.0,
                                    75.0,
                                    100.0,
                                  ],
                                  markers: const [0.0, 25.0, 50.0, 75.0, 100.0],
                                ),
                                _TuneDialWidget(
                                  key: _intensityKey,
                                  label: 'INTENSITY',
                                  value: _intensity,
                                  onChanged: _setIntensity,
                                  dialSize: dialSize,
                                  markers: const [0.0, 25.0, 50.0, 75.0, 100.0],
                                ),
                              ],
                            ),
                          ),

                          const Spacer(flex: 2),

                          // Power Control Board
                          Column(
                            key: _powerKey,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _TunePowerButton(
                                isActive: _isActive,
                                onTap: () {
                                  setState(() {
                                    _isActive = !_isActive;
                                  });
                                  unawaited(HapticFeedback.selectionClick());
                                  unawaited(HapticFeedback.mediumImpact());
                                  unawaited(
                                    _playTuneStateVibration(durationMs: 40),
                                  );
                                },
                                size: powerButtonSize,
                              ),
                              const SizedBox(height: 12),
                              GestureDetector(
                                onTap: _handleSetBaselineTap,
                                child: AnimatedDefaultTextStyle(
                                  duration: const Duration(milliseconds: 250),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    color: (_isActive || _isNavigating)
                                        ? const Color(0xFF14AE5C)
                                        : const Color(
                                            0xFF14AE5C,
                                          ).withValues(alpha: 0.6),
                                    letterSpacing: 2.5,
                                  ),
                                  child: Text(
                                    _isNavigating
                                        ? 'TRANSMITTING...'
                                        : 'SET BASELINE',
                                  ),
                                ),
                              ),
                            ],
                          ),

                          const Spacer(flex: 1),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // Tour Guide Overlay
          if (_hasStarted && _guideStep >= 0)
            _TourGuideOverlay(
              step: _guideStep,
              visualizerKey: _visualizerKey,
              baselineKey: _baselineKey,
              intensityKey: _intensityKey,
              powerKey: _powerKey,
              onNext: () {
                setState(() {
                  if (_guideStep < 3) {
                    _guideStep++;
                  } else {
                    _finishTour();
                  }
                });
              },
              onSkip: _finishTour,
            ),

          // Startup Emotion Overlay
          if (!_hasStarted || _startupVisible)
            IgnorePointer(
              ignoring: !_startupVisible,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 400),
                opacity: _startupVisible ? 1.0 : 0.0,
                curve: Curves.easeInOut,
                child: _StartupScreenOverlay(
                  onSelect: _onEmotionSelected,
                  onBack: widget.onBack,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TuneStateOutputHeader extends StatelessWidget {
  final String emotionName;
  final double frequency;
  final bool isActive;

  const _TuneStateOutputHeader({
    required this.emotionName,
    required this.frequency,
    required this.isActive,
  });

  @override
  Widget build(BuildContext context) {
    const activeColor = Color(0xFF14AE5C);
    const standbyColor = Color(0xFFF98525);
    final displayColor = isActive ? activeColor : standbyColor;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            _LiveOutputDot(isActive: isActive),
            const SizedBox(width: 8),
            Text(
              isActive ? 'TRANSMITTING' : 'STANDBY',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
                color: displayColor,
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  emotionName.toUpperCase(),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: displayColor,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${frequency.round()} Hz',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w300,
                    color: _tuneStateInkColor,
                  ),
                ),
              ],
            ),
            const Text(
              'CALIBRATING',
              style: TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.bold,
                color: _tuneStateMutedColor,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LiveOutputDot extends StatefulWidget {
  final bool isActive;
  const _LiveOutputDot({required this.isActive});

  @override
  State<_LiveOutputDot> createState() => _LiveOutputDotState();
}

class _LiveOutputDotState extends State<_LiveOutputDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isActive) {
      return Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: Colors.grey.shade400,
          shape: BoxShape.circle,
        ),
      );
    }

    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(_pulseController),
      child: Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: Color(0xFF14AE5C),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: Color(0xFF14AE5C), blurRadius: 6, spreadRadius: 1),
          ],
        ),
      ),
    );
  }
}

class _TunePowerButton extends StatefulWidget {
  final bool isActive;
  final VoidCallback onTap;
  final double size;

  const _TunePowerButton({
    required this.isActive,
    required this.onTap,
    this.size = 140.0,
  });

  @override
  State<_TunePowerButton> createState() => _TunePowerButtonState();
}

class _TunePowerButtonState extends State<_TunePowerButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.isActive) {
      _pulseController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant _TunePowerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive) {
        _pulseController.repeat();
      } else {
        _pulseController.stop();
        _pulseController.reset();
      }
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const activeColor = Color(0xFF14AE5C);
    const standbyColor = Color(0xFFF98525);
    final double buttonSize = widget.size;
    final double coreScale = buttonSize / 140.0;
    final double innerChassisSize = 82.0 * coreScale;
    final double powerIconSize = 38.0 * coreScale;

    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        width: buttonSize,
        height: buttonSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Layer 1: The Radar Pulse (The expanding ping ring behind)
            if (widget.isActive)
              ScaleTransition(
                scale: Tween<double>(begin: 1.0, end: 1.6).animate(
                  CurvedAnimation(
                    parent: _pulseController,
                    curve: Curves.easeOut,
                  ),
                ),
                child: FadeTransition(
                  opacity: Tween<double>(begin: 0.3, end: 0.0).animate(
                    CurvedAnimation(
                      parent: _pulseController,
                      curve: Curves.easeOut,
                    ),
                  ),
                  child: Container(
                    width: innerChassisSize,
                    height: innerChassisSize,
                    decoration: const BoxDecoration(
                      color: activeColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),

            // Layer 2: The Core Power Button Chassis
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: innerChassisSize,
              height: innerChassisSize,
              decoration: BoxDecoration(
                color: widget.isActive ? activeColor : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: widget.isActive ? activeColor : standbyColor,
                  width: 3 * coreScale,
                ),
                boxShadow: widget.isActive
                    ? [
                        BoxShadow(
                          color: activeColor.withValues(alpha: 0.5),
                          blurRadius: 20 * coreScale,
                          offset: Offset(0, 4 * coreScale),
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: standbyColor.withValues(alpha: 0.18),
                          blurRadius: 16 * coreScale,
                          offset: Offset(0, 8 * coreScale),
                        ),
                      ],
              ),
              child: Icon(
                Icons.power_settings_new,
                color: widget.isActive ? Colors.white : standbyColor,
                size: powerIconSize,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TuneDialWidget extends StatefulWidget {
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final double dialSize;
  final List<double>? snapPoints;
  final List<double>? markers;

  const _TuneDialWidget({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.dialSize = 132.0,
    this.snapPoints,
    this.markers,
  });

  @override
  State<_TuneDialWidget> createState() => _TuneDialWidgetState();
}

class _TuneDialWidgetState extends State<_TuneDialWidget> {
  static const Duration _minimumTickGap = Duration(milliseconds: 50);
  DateTime? _lastTickAt;
  bool isDragging = false;
  double _currentValue = 0.0;
  double? _lastTargetValue;

  @override
  void initState() {
    super.initState();
    _currentValue = widget.value;
  }

  @override
  void didUpdateWidget(covariant _TuneDialWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _currentValue = widget.value;
    }
  }

  void _triggerDialTickFeedback({bool isSnap = false}) {
    final now = DateTime.now();
    if (_lastTickAt != null && now.difference(_lastTickAt!) < _minimumTickGap) {
      return;
    }

    _lastTickAt = now;
    if (!kIsWeb && Platform.isAndroid) {
      // Bypasses buzzy system haptics to trigger ultra-short premium mechanical detents natively
      if (isSnap) {
        unawaited(_playTuneStateVibration(durationMs: 18));
      } else {
        unawaited(_playTuneStateVibration(durationMs: 8));
      }
    } else {
      // iOS Taptic Engine handles selectionClick and lightImpact beautifully
      if (isSnap) {
        unawaited(HapticFeedback.lightImpact());
      } else {
        unawaited(HapticFeedback.selectionClick());
      }
    }
  }

  double? _calculateTargetValue(Offset localPosition) {
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return null;

    final center = renderBox.size.center(Offset.zero);
    final dx = localPosition.dx - center.dx;
    final dy = localPosition.dy - center.dy;

    final distance = math.sqrt(dx * dx + dy * dy);
    if (distance < 15.0) return null;

    final double angle = math.atan2(dy, dx);

    double angleFromTop = angle + math.pi / 2;
    if (angleFromTop < 0) {
      angleFromTop += 2 * math.pi;
    }

    double targetValue = (angleFromTop / (2 * math.pi)) * 100.0;

    if (widget.snapPoints != null && widget.snapPoints!.isNotEmpty) {
      double closest = widget.snapPoints!.first;
      double minDiff = (targetValue - closest).abs();
      for (final pt in widget.snapPoints!) {
        final diff = (targetValue - pt).abs();
        if (diff < minDiff) {
          minDiff = diff;
          closest = pt;
        }
      }
      return closest;
    }

    return targetValue.roundToDouble().clamp(0.0, 100.0);
  }

  void _onPanStart(DragStartDetails details) {
    setState(() => isDragging = true);
    final targetValue = _calculateTargetValue(details.localPosition);
    if (targetValue != null) {
      if (_currentValue > 80.0 && targetValue < 20.0) {
        if (_currentValue != 100.0) {
          setState(() {
            _currentValue = 100.0;
          });
          widget.onChanged(100.0);
        }
        _lastTargetValue = targetValue;
        return;
      }
      if (_currentValue < 20.0 && targetValue > 80.0) {
        if (_currentValue != 0.0) {
          setState(() {
            _currentValue = 0.0;
          });
          widget.onChanged(0.0);
        }
        _lastTargetValue = targetValue;
        return;
      }

      if (widget.snapPoints != null) {
        if (targetValue != _currentValue) {
          _triggerDialTickFeedback(isSnap: true);
          setState(() {
            _currentValue = targetValue;
          });
          widget.onChanged(targetValue);
        }
        _lastTargetValue = targetValue;
        return;
      }

      if (targetValue != _currentValue) {
        final isLimit = targetValue == 0.0 || targetValue == 100.0;
        _triggerDialTickFeedback(isSnap: isLimit);
        setState(() {
          _currentValue = targetValue;
        });
        widget.onChanged(targetValue);
      }
      _lastTargetValue = targetValue;
    }
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final targetValue = _calculateTargetValue(details.localPosition);
    if (targetValue != null) {
      if (_lastTargetValue != null) {
        if (_currentValue > 80.0 && targetValue < 20.0) {
          if (_currentValue != 100.0) {
            setState(() {
              _currentValue = 100.0;
            });
            widget.onChanged(100.0);
          }
          _lastTargetValue = targetValue;
          return;
        }
        if (_currentValue < 20.0 && targetValue > 80.0) {
          if (_currentValue != 0.0) {
            setState(() {
              _currentValue = 0.0;
            });
            widget.onChanged(0.0);
          }
          _lastTargetValue = targetValue;
          return;
        }
      }

      if (widget.snapPoints != null) {
        if (targetValue != _currentValue) {
          _triggerDialTickFeedback(isSnap: true);
          setState(() {
            _currentValue = targetValue;
          });
          widget.onChanged(targetValue);
        }
        _lastTargetValue = targetValue;
        return;
      }

      if (_lastTargetValue != null) {
        double fingerDelta = targetValue - _lastTargetValue!;

        if (fingerDelta > 50.0) {
          fingerDelta -= 100.0;
        } else if (fingerDelta < -50.0) {
          fingerDelta += 100.0;
        }

        final double calculatedValue = (_currentValue + fingerDelta).clamp(
          0.0,
          100.0,
        );

        if (calculatedValue != _currentValue) {
          final nextLitTicks = (calculatedValue / 100 * 40).floor();
          final currentLitTicks = (_currentValue / 100 * 40).floor();
          if (nextLitTicks != currentLitTicks ||
              calculatedValue == 0.0 ||
              calculatedValue == 100.0) {
            final isLimit = calculatedValue == 0.0 || calculatedValue == 100.0;
            _triggerDialTickFeedback(isSnap: isLimit);
          }
          setState(() {
            _currentValue = calculatedValue;
          });
          widget.onChanged(calculatedValue);
        }
      }
      _lastTargetValue = targetValue;
    }
  }

  void _onPanEnd(DragEndDetails details) {
    setState(() => isDragging = false);
    _lastTargetValue = null;
  }

  Widget _buildStepMarker(double val, double dialSize, Color activeColor) {
    double deg = (val / 100.0) * 360.0;
    double rad = (deg - 90.0) * (math.pi / 180.0);
    double radius = dialSize / 2.0 + 13.0;

    double x = math.cos(rad) * radius;
    double y = math.sin(rad) * radius;

    bool isHighlighted = false;
    if (widget.snapPoints != null) {
      isHighlighted = _currentValue == val;
    } else if (widget.markers != null) {
      double closest = widget.markers!.first;
      double minDiff = (_currentValue - closest).abs();
      for (final pt in widget.markers!) {
        final diff = (_currentValue - pt).abs();
        if (diff < minDiff) {
          minDiff = diff;
          closest = pt;
        }
      }
      isHighlighted = closest == val;
    }

    return Transform.translate(
      offset: Offset(x, y),
      child: Text(
        val.toInt().toString(),
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: isHighlighted ? activeColor : const Color(0xFFCBD5E1),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final percent = _currentValue / 100.0;
    final rotationAngle = percent * 2 * math.pi;
    const activeColor = Color(0xFFF98525);

    final double dialSize = widget.dialSize;
    final double innerSize = dialSize - 28.0;
    final double centerSize = innerSize * 0.55;
    final double markerHeight = dialSize * 0.11;
    final double markerWidth = dialSize * 0.045;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onPanStart: _onPanStart,
          onPanUpdate: _onPanUpdate,
          onPanEnd: _onPanEnd,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.all(12.0),
            child: SizedBox(
              width: dialSize,
              height: dialSize,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (widget.markers != null)
                    for (var val in widget.markers!)
                      _buildStepMarker(val, dialSize, activeColor),

                  SizedBox(
                    width: dialSize,
                    height: dialSize,
                    child: CustomPaint(
                      painter: _TuneDialTicksPainter(
                        numTicks: 40,
                        percent: percent,
                        isActive: true,
                        activeColor: activeColor,
                      ),
                    ),
                  ),

                  Container(
                    width: innerSize,
                    height: innerSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.white, Color(0xFFF9FAFB)],
                      ),
                      border: Border.all(
                        color: Colors.grey.withValues(alpha: 0.1),
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color.fromRGBO(0, 0, 0, 0.08),
                          blurRadius: 16,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                  ),

                  Transform.rotate(
                    angle: rotationAngle,
                    child: Container(
                      width: innerSize,
                      height: innerSize,
                      alignment: Alignment.topCenter,
                      padding: EdgeInsets.only(top: dialSize * 0.05),
                      child: Container(
                        width: markerWidth,
                        height: markerHeight,
                        decoration: BoxDecoration(
                          color: activeColor,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: const [
                            BoxShadow(
                              color: Color.fromRGBO(249, 133, 37, 0.6),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  ClipOval(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                      child: Container(
                        width: centerSize,
                        height: centerSize,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.6),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.grey.withValues(alpha: 0.2),
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          "${_currentValue.round()}%",
                          style: TextStyle(
                            fontSize: dialSize * 0.09,
                            fontWeight: FontWeight.bold,
                            color: activeColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            color: Color(0xFF94A3B8),
            letterSpacing: 1.5,
          ),
        ),
      ],
    );
  }
}

class _TuneWavePainter extends CustomPainter {
  final double animation;
  final double intensity;
  final double complexity;
  final double speed;
  final bool isActive;
  final Color activeColor;
  final Color standbyColor;

  _TuneWavePainter({
    required this.animation,
    required this.intensity,
    required this.complexity,
    required this.speed,
    required this.isActive,
    required this.activeColor,
    required this.standbyColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isActive ? activeColor : standbyColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    final path = Path();

    // Scale maximum amplitude by intensity dial (0-100)
    final double maxAmplitude = 10.0 + (intensity / 100.0) * 35.0;

    // Lerping amplitude: full amplitude if active, soft warm idle pulse if standby
    final double amplitude = isActive ? maxAmplitude : 3.0;

    // Use active emotion speed, or a super-slow standby hum
    final double activeSpeed = isActive ? speed : 0.2;

    final double time = animation * 2.0 * math.pi;

    for (double x = 0; x <= size.width; x++) {
      // Scale horizontal coordinate to draw ~2 full cycles
      final double angle = (x / size.width) * 4.0 * math.pi;

      // Base sine wave
      double wave = math.sin(angle - time * activeSpeed);

      // Add secondary & tertiary harmonic oscillators based on complexity
      if (complexity > 1.0) {
        final double factor2 = (complexity - 1.0).clamp(0.0, 1.0);
        wave +=
            0.5 * factor2 * math.sin(angle * 2.1 - time * activeSpeed * 1.3);
      }
      if (complexity > 2.5) {
        final double factor3 = (complexity - 2.5).clamp(0.0, 2.0) * 0.5;
        wave +=
            0.35 * factor3 * math.sin(angle * 3.5 - time * activeSpeed * 1.8);
      }

      final double y = size.height / 2 + wave * amplitude;

      if (x == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TuneWavePainter oldDelegate) => true;
}

class _TuneDialTicksPainter extends CustomPainter {
  final int numTicks;
  final double percent;
  final bool isActive;
  final Color activeColor;

  _TuneDialTicksPainter({
    required this.numTicks,
    required this.percent,
    required this.isActive,
    required this.activeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final paint = Paint()
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < numTicks; i++) {
      final tickPercent = i / numTicks;
      final angle = (tickPercent * 2 * math.pi) - (math.pi / 2); // Start at top

      // Determine color based on active state and current value percentage
      bool isLit = isActive && (percent > 0) && (tickPercent <= percent);
      paint.color = isLit
          ? activeColor
          : (isActive ? const Color(0xFFE5E7EB) : const Color(0xFFF3F4F6));

      // Calculate start and end points for each line
      final start = Offset(
        center.dx + (radius - 12) * math.cos(angle),
        center.dy + (radius - 12) * math.sin(angle),
      );
      final end = Offset(
        center.dx + radius * math.cos(angle),
        center.dy + radius * math.sin(angle),
      );

      canvas.drawLine(start, end, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TuneDialTicksPainter oldDelegate) {
    return oldDelegate.percent != percent ||
        oldDelegate.isActive != isActive ||
        oldDelegate.activeColor != activeColor;
  }
}

class _StartupScreenOverlay extends StatelessWidget {
  final ValueChanged<double> onSelect;
  final VoidCallback? onBack;

  const _StartupScreenOverlay({
    required this.onSelect,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return MapInnerStateScreen(
      onSelectValue: onSelect,
      onBack: onBack ?? () => Navigator.maybePop(context),
    );
  }
}

class TourSpotlightPainter extends CustomPainter {
  final Offset targetOffset;
  final Size targetSize;

  TourSpotlightPainter({required this.targetOffset, required this.targetSize});

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.78)
      ..style = PaintingStyle.fill;

    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      backgroundPaint,
    );

    final spotlightPaint = Paint()
      ..blendMode = BlendMode.clear
      ..color = Colors.transparent;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        targetOffset.dx - 8,
        targetOffset.dy - 8,
        targetSize.width + 16,
        targetSize.height + 16,
      ),
      const Radius.circular(20),
    );
    canvas.drawRRect(rect, spotlightPaint);

    final borderPaint = Paint()
      ..color = const Color(0xFF14AE5C)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    canvas.drawRRect(rect, borderPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant TourSpotlightPainter oldDelegate) {
    return oldDelegate.targetOffset != targetOffset ||
        oldDelegate.targetSize != targetSize;
  }
}

class _TourGuideOverlay extends StatefulWidget {
  final int step;
  final GlobalKey visualizerKey;
  final GlobalKey baselineKey;
  final GlobalKey intensityKey;
  final GlobalKey powerKey;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const _TourGuideOverlay({
    required this.step,
    required this.visualizerKey,
    required this.baselineKey,
    required this.intensityKey,
    required this.powerKey,
    required this.onNext,
    required this.onSkip,
  });

  @override
  State<_TourGuideOverlay> createState() => _TourGuideOverlayState();
}

class _TourGuideOverlayState extends State<_TourGuideOverlay> {
  Offset _targetOffset = Offset.zero;
  Size _targetSize = Size.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _updatePosition());
  }

  @override
  void didUpdateWidget(covariant _TourGuideOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updatePosition());
  }

  void _updatePosition() {
    if (!mounted) return;
    GlobalKey activeKey;
    switch (widget.step) {
      case 0:
        activeKey = widget.visualizerKey;
        break;
      case 1:
        activeKey = widget.baselineKey;
        break;
      case 2:
        activeKey = widget.intensityKey;
        break;
      case 3:
        activeKey = widget.powerKey;
        break;
      default:
        return;
    }

    final renderBox =
        activeKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox != null) {
      setState(() {
        _targetOffset = renderBox.localToGlobal(Offset.zero);
        _targetSize = renderBox.size;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenWidth = mediaQuery.size.width;
    final screenHeight = mediaQuery.size.height;

    final List<Map<String, String>> stepDetails = [
      {
        'title': '1. Signal Monitor',
        'desc':
            'Live wave output. Orange = standby/idle. Green = transmitting active pulses.',
      },
      {
        'title': '2. Emotion Dial',
        'desc':
            'Drag to select your current state: Overwhelmed, Sad, Anxious, Annoyed, or Burnout.',
      },
      {
        'title': '3. Intensity Dial',
        'desc':
            'Turn clockwise to crank up the haptic vibration and wave strength.',
      },
      {
        'title': '4. Power Switch',
        'desc':
            'Flip this switch to start or pause the vibration pulses anytime.',
      },
    ];

    final details = stepDetails[widget.step.clamp(0, stepDetails.length - 1)];

    final bool isBelow = _targetOffset.dy < screenHeight / 2;
    double top = isBelow
        ? _targetOffset.dy + _targetSize.height + 20.0
        : _targetOffset.dy - 176.0;

    top = top.clamp(80.0, screenHeight - 210.0);
    final double left = ((screenWidth - 300) / 2).clamp(
      16.0,
      screenWidth - 316.0,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: TourSpotlightPainter(
              targetOffset: _targetOffset,
              targetSize: _targetSize,
            ),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          top: top,
          left: left,
          child: Container(
            width: 300,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  details['title']!,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  details['desc']!,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF64748B),
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: widget.onSkip,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        'Skip Tour',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    ElevatedButton(
                      onPressed: widget.onNext,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF14AE5C),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        minimumSize: Size.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        widget.step == 3 ? 'Done' : 'Next',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
