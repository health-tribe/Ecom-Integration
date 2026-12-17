import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

// --- DATA & HELPERS ---

class EmotionData {
  final String name;
  final double baseFreq;
  final double complexity;
  final double speed;

  const EmotionData(this.name, this.baseFreq, this.complexity, this.speed);
}

const List<EmotionData> emotionsList = [
  EmotionData('Calm', 432, 1, 0.8),
  EmotionData('Joy', 528, 2, 1.5),
  EmotionData('Love', 639, 1.2, 0.6),
  EmotionData('Fear', 396, 4, 3.5),
  EmotionData('Anger', 174, 5, 4.5),
];

HSLColor getThemeHSL(double emotionValue, double intensityValue) {
  // Interpolate hue between Calm (148), Joy (28), Love (217), Fear (280), Anger (360/0)
  final List<double> hues = [148, 28, 217, 280, 360];
  
  double scaled = (emotionValue / 100) * (hues.length - 1);
  int lowerIdx = scaled.floor().clamp(0, hues.length - 1);
  int upperIdx = scaled.ceil().clamp(0, hues.length - 1);
  double t = scaled - lowerIdx;
  
  double h1 = hues[lowerIdx];
  double h2 = hues[upperIdx];
  
  // Interpolate angles along the shortest arc on the color circle (wrapping at 360)
  double diff = h2 - h1;
  if (diff > 180) diff -= 360;
  if (diff < -180) diff += 360;
  double h = (h1 + diff * t + 360) % 360;

  double l = 0.65 - (intensityValue / 100) * 0.30;
  return HSLColor.fromAHSL(1.0, h, 0.90, l);
}

EmotionData getEmotionState(double value) {
  double scaled = (value / 100) * (emotionsList.length - 1);
  int lowerIdx = scaled.floor();
  int upperIdx = scaled.ceil();
  double t = scaled - lowerIdx;

  EmotionData lower = emotionsList[lowerIdx];
  EmotionData upper = emotionsList[upperIdx];

  return EmotionData(
    t < 0.5 ? lower.name : upper.name,
    lower.baseFreq + (upper.baseFreq - lower.baseFreq) * t,
    lower.complexity + (upper.complexity - lower.complexity) * t,
    lower.speed + (upper.speed - lower.speed) * t,
  );
}

// --- MAIN WIDGET ---

class FrequencyPage extends StatefulWidget {
  const FrequencyPage({super.key});

  @override
  State<FrequencyPage> createState() => _FrequencyPageState();
}

class _FrequencyPageState extends State<FrequencyPage> with TickerProviderStateMixin {
  bool hasStarted = false;
  bool isActive = false;
  double emotionValue = 0;
  double intensity = 50;
  String startupEmotion = '';
  int guideStep = -1;

  late AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..repeat();
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  void _triggerHaptic() {
    HapticFeedback.lightImpact();
  }

  void _toggleDevice() {
    setState(() {
      isActive = !isActive;
    });
    _triggerHaptic();
  }

  void _handleNextGuide() {
    _triggerHaptic();
    setState(() {
      if (guideStep < 3) {
        guideStep++;
      } else {
        guideStep = -1;
      }
    });
  }

  void _handleSkipGuide() {
    _triggerHaptic();
    setState(() {
      guideStep = -1;
    });
  }

  void _handleSetBaseline() {
    _triggerHaptic();
    setState(() {
      isActive = false;
      hasStarted = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final EmotionData currentEmotion = getEmotionState(emotionValue);
    final HSLColor themeHSL = getThemeHSL(emotionValue, intensity);
    
    final Color solidColor = themeHSL.toColor();
    final double shadowAlpha = 0.3 + (intensity / 100) * 0.5;
    final Color glowColor = themeHSL.withAlpha(shadowAlpha).toColor();
    final Color inactiveGlowColor = themeHSL.withAlpha(0.15).toColor(); // ~0.15 alpha
    
    final Color gradientTop = themeHSL.withLightness((themeHSL.lightness + 0.1).clamp(0.0, 1.0)).toColor();
    final Color gradientBot = themeHSL.withLightness((themeHSL.lightness - 0.1).clamp(0.0, 1.0)).toColor();

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE2E8F0), Color(0xFFF8FAFC)],
          ),
        ),
        child: Stack(
          children: [
            // Center Layout Container
            Center(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 700),
                opacity: hasStarted ? 1.0 : 0.0,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 700),
                  curve: Curves.easeOutCubic,
                  transform: Matrix4.translationValues(0, hasStarted ? 0 : 32, 0),
                  constraints: const BoxConstraints(maxWidth: 400),
                  margin: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.95),
                    borderRadius: BorderRadius.circular(40),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.12),
                        blurRadius: 64,
                        offset: const Offset(0, 32),
                        spreadRadius: -12,
                      ),
                      BoxShadow(
                        color: Colors.black.withOpacity(0.03),
                        blurRadius: 0,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(40),
                    child: Stack(
                      children: [
                        // Main Hardware Content
                        Padding(
                          padding: const EdgeInsets.all(32.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Header
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      IconButton(
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                        padding: EdgeInsets.zero,
                                        icon: SvgPicture.asset(
                                          'assets/images/profile_back_button.svg',
                                          width: 10,
                                          height: 18,
                                          fit: BoxFit.contain,
                                          colorFilter: const ColorFilter.mode(
                                            Color(0xFF9CA3AF),
                                            BlendMode.srcIn,
                                          ),
                                        ),
                                        onPressed: () => Navigator.maybePop(context),
                                      ),
                                      const SizedBox(width: 8),
                                      AnimatedContainer(
                                        duration: const Duration(milliseconds: 500),
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: isActive ? solidColor : Colors.grey[300],
                                          boxShadow: isActive
                                              ? [BoxShadow(color: solidColor, blurRadius: 8)]
                                              : [],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      const Text(
                                        "COUR SYSTEM INTERFACE",
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 2.0,
                                          color: Color(0xFF9CA3AF),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      border: Border.all(color: Colors.grey[100]!),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Text(
                                      "MK-V",
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 1.5,
                                        color: Color(0xFFD1D5DB),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 32),

                              // Display Component
                              _buildWaveformDisplay(
                                isActive: isActive,
                                currentEmotion: currentEmotion,
                                intensity: intensity,
                                solidColor: solidColor,
                                themeHSL: themeHSL,
                                isHighlighted: guideStep == 0,
                              ),
                              const SizedBox(height: 32),

                              // Middle Controls Component
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  _buildRotaryDialWrapper(
                                    label: "Baseline",
                                    value: emotionValue,
                                    onChanged: (v) {
                                      setState(() => emotionValue = v);
                                    },
                                    solidColor: solidColor,
                                    glowColor: glowColor,
                                    isHighlighted: guideStep == 1,
                                    snap: true,
                                  ),
                                  _buildRotaryDialWrapper(
                                    label: "Intensity",
                                    value: intensity,
                                    onChanged: (v) {
                                      setState(() => intensity = v);
                                    },
                                    solidColor: solidColor,
                                    glowColor: glowColor,
                                    isHighlighted: guideStep == 2,
                                    snap: true,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 32),

                              // Bottom Actions Component
                              _buildActionSection(
                                gradientTop: gradientTop,
                                gradientBot: gradientBot,
                                solidColor: solidColor,
                                glowColor: glowColor,
                                inactiveGlowColor: inactiveGlowColor,
                                isHighlighted: guideStep == 3,
                              ),
                            ],
                          ),
                        ),

                        // Guide Backdrop inside the card
                        if (guideStep >= 0)
                          Positioned.fill(
                            child: BackdropFilter(
                              filter: ui.ImageFilter.blur(sigmaX: 2.0, sigmaY: 2.0),
                              child: Container(
                                color: const Color(0xFF111827).withOpacity(0.3),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Tooltips
            if (hasStarted && guideStep >= 0)
              TourTooltip(
                step: guideStep,
                onNext: _handleNextGuide,
                onSkip: _handleSkipGuide,
              ),

            // Startup Screen overlay
            if (!hasStarted)
              StartupScreen(
                onSelect: (val) {
                  _triggerHaptic();
                  setState(() {
                    emotionValue = val;
                    startupEmotion = getEmotionState(val).name;
                    hasStarted = true;
                  });
                  Future.delayed(const Duration(milliseconds: 800), () {
                    if (mounted) setState(() => guideStep = 0);
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRotaryDialWrapper({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
    required Color solidColor,
    required Color glowColor,
    required bool isHighlighted,
    bool snap = false,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isHighlighted ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        boxShadow: isHighlighted ? [
          BoxShadow(color: glowColor, blurRadius: 20, spreadRadius: 4)
        ] : [],
      ),
      transform: Matrix4.identity()..scale(isHighlighted ? 1.05 : 1.0),
      child: RotaryDial(
        label: label,
        value: value,
        min: 0,
        max: 100,
        isActiveState: isActive,
        solidColor: solidColor,
        glowColor: glowColor,
        snap: snap,
        onChange: onChanged,
      ),
    );
  }

  Widget _buildWaveformDisplay({
    required bool isActive,
    required EmotionData currentEmotion,
    required double intensity,
    required Color solidColor,
    required HSLColor themeHSL,
    required bool isHighlighted,
  }) {
    final shadowAlpha = 0.4 + (intensity / 100) * 0.5;
    final shadowColor = themeHSL.withAlpha(shadowAlpha).toColor();

    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      transform: Matrix4.identity()..scale(isHighlighted ? 1.02 : 1.0),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.grey[100]!),
        boxShadow: isHighlighted ? [
          BoxShadow(color: shadowColor.withOpacity(0.3), blurRadius: 24, spreadRadius: 4)
        ] : [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 16,
            offset: const Offset(0, 2),
          )
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            // Dot Pattern Background (Simulated)
            Positioned.fill(
              child: CustomPaint(
                painter: DotGridPainter(),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Content
                Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.8),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey[50]!),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.waves, size: 14, color: isActive ? solidColor : Colors.grey[400]),
                            const SizedBox(width: 8),
                            const Text(
                              "LIVE OUTPUT",
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Colors.grey,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.9),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.grey[50]!),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  isActive ? currentEmotion.baseFreq.round().toString() : "---",
                                  style: TextStyle(
                                    fontSize: 36,
                                    fontWeight: FontWeight.w300,
                                    color: isActive ? solidColor : Colors.grey[400],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  "Hz",
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: isActive ? solidColor : Colors.grey[400],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              isActive ? startupEmotion.toUpperCase() : "STANDBY",
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2.5,
                                color: isActive ? solidColor : Colors.grey[300],
                                shadows: isActive ? [BoxShadow(color: shadowColor, blurRadius: 16)] : [],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // Bottom Waveform
                Container(
                  height: 100,
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: Colors.grey[100]!)),
                  ),
                  child: CustomPaint(
                    painter: WaveformPainter(
                      animation: _waveController,
                      isActive: isActive,
                      emotionData: currentEmotion,
                      intensity: intensity,
                      lineColor: isActive ? solidColor : Colors.grey[300]!,
                      shadowColor: shadowColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionSection({
    required Color gradientTop,
    required Color gradientBot,
    required Color solidColor,
    required Color glowColor,
    required Color inactiveGlowColor,
    required bool isHighlighted,
  }) {
    final double dIntensity = intensity / 100.0;
    
    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isHighlighted ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(40),
        boxShadow: isHighlighted ? [
          BoxShadow(color: glowColor, blurRadius: 24, spreadRadius: 4)
        ] : [],
      ),
      transform: Matrix4.identity()..scale(isHighlighted ? 1.05 : 1.0),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.grey[50],
              shape: BoxShape.circle,
              border: Border.all(color: Colors.grey[100]!),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isActive)
                  TweenAnimationBuilder(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: const Duration(seconds: 1),
                    builder: (context, double val, child) {
                      return Transform.scale(
                        scale: 1.0 + (math.sin(val * math.pi * 2) * 0.05),
                        child: Container(
                          width: 80,
                          height: 80,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: solidColor.withOpacity(0.2),
                          ),
                        ),
                      );
                    },
                    onEnd: () {
                      // Forces rebuild for continuous ping visually if needed (simplified here)
                    },
                  ),
                GestureDetector(
                  onTap: _toggleDevice,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: isActive 
                            ? [gradientTop, gradientBot]
                            : [Colors.white, const Color(0xFFF9FAFB)],
                      ),
                      border: Border.all(
                        color: isActive ? gradientTop : solidColor,
                        width: 3,
                      ),
                      boxShadow: isActive ? [
                        BoxShadow(
                          color: glowColor,
                          blurRadius: 16 + (dIntensity * 24),
                          offset: Offset(0, 4 + (dIntensity * 8)),
                        ),
                      ] : [
                        BoxShadow(
                          color: inactiveGlowColor,
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.power_settings_new,
                      size: 36,
                      color: isActive ? Colors.white : solidColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            isActive ? "TRANSMITTING" : "ACTIVATE FREQUENCY",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.5,
              color: isActive ? solidColor : Colors.grey[400],
            ),
          ),
          const SizedBox(height: 24),
          GestureDetector(
            onTap: _handleSetBaseline,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.5),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.grey[100]!),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.04),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                "SET BASELINE EMOTION",
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                  color: isActive ? solidColor : const Color(0xFF9CA3AF),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- ROTARY DIAL WIDGET ---

class RotaryDial extends StatefulWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final bool isActiveState;
  final Color solidColor;
  final Color glowColor;
  final bool snap;
  final ValueChanged<double> onChange;

  const RotaryDial({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.isActiveState,
    required this.solidColor,
    required this.glowColor,
    this.snap = false,
    required this.onChange,
  });

  @override
  State<RotaryDial> createState() => _RotaryDialState();
}

class _RotaryDialState extends State<RotaryDial> {
  final List<double> allowedValues = [0, 25, 50, 75, 100];
  bool isDragging = false;

  void _updateValueFromOffset(Offset localPosition, Size size) {
    double centerX = size.width / 2;
    double centerY = size.height / 2;

    double dx = localPosition.dx - centerX;
    double dy = localPosition.dy - centerY;

    double newAngle = (math.atan2(dy, dx) * (180 / math.pi) + 90 + 360) % 360;
    
    double currentAngle = ((widget.value - widget.min) / (widget.max - widget.min)) * 360;
    double diff = newAngle - (currentAngle % 360);
    
    if (diff > 180) diff -= 360;
    if (diff < -180) diff += 360;

    double finalAngle = currentAngle + diff;
    finalAngle = math.max(0, math.min(360, finalAngle));

    double percent = finalAngle / 360;
    double rawValue = widget.min + percent * (widget.max - widget.min);

    double newValue = rawValue;
    if (widget.snap) {
      double closestValue = allowedValues[0];
      double minDiff = (allowedValues[0] - rawValue).abs();
      
      for (int i = 1; i < allowedValues.length; i++) {
        double diff = (allowedValues[i] - rawValue).abs();
        if (diff < minDiff) {
          minDiff = diff;
          closestValue = allowedValues[i];
        }
      }
      newValue = closestValue;
    }

    if (newValue != widget.value) {
      if (!widget.snap) {
        if (newValue.round() != widget.value.round()) {
          HapticFeedback.selectionClick();
          widget.onChange(newValue);
        } else {
          widget.onChange(newValue);
        }
      } else {
        HapticFeedback.selectionClick();
        widget.onChange(newValue);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    double percent = (widget.value - widget.min) / (widget.max - widget.min);
    double rotationAngle = percent * 2 * math.pi;
    const int numTicks = 40;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 120,
          height: 120,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // 25% Step Markers
              for (var val in allowedValues)
                _buildStepMarker(val),

              // Interactive Knob Wrapper
              Focus(
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  if (event is KeyDownEvent) {
                    int currentIndex = allowedValues.indexWhere((val) => (val - widget.value).abs() < 0.1);
                    int newIndex = currentIndex;
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp ||
                        event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      newIndex = math.min(allowedValues.length - 1, currentIndex + 1);
                    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
                               event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      newIndex = math.max(0, currentIndex - 1);
                    } else if (event.logicalKey == LogicalKeyboardKey.home) {
                      newIndex = 0;
                    } else if (event.logicalKey == LogicalKeyboardKey.end) {
                      newIndex = allowedValues.length - 1;
                    } else {
                      return KeyEventResult.ignored;
                    }
                    double newValue = allowedValues[newIndex];
                    if (newValue != widget.value) {
                      HapticFeedback.selectionClick();
                      widget.onChange(newValue);
                    }
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Builder(
                  builder: (context) {
                    return GestureDetector(
                      onTapDown: (_) {
                        Focus.of(context).requestFocus();
                      },
                      onPanStart: (_) {
                        Focus.of(context).requestFocus();
                        setState(() => isDragging = true);
                      },
                      onPanUpdate: (details) => _updateValueFromOffset(details.localPosition, const Size(120, 120)),
                      onPanEnd: (_) => setState(() => isDragging = false),
                      child: Container(
                        width: 120,
                        height: 120,
                        color: Colors.transparent, // Capture gestures
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // Radial Ticks
                            CustomPaint(
                              size: const Size(120, 120),
                              painter: DialTicksPainter(
                                numTicks: numTicks,
                                percent: percent,
                                isActiveState: widget.isActiveState,
                                solidColor: widget.solidColor,
                              ),
                            ),
                            // Inner Dial Body
                            Container(
                              width: 88,
                              height: 88,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.white, Color(0xFFF9FAFB)],
                                ),
                                border: Border.all(color: Colors.grey[100]!.withOpacity(0.8)),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.08),
                                    blurRadius: 16,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  // Indicator Rotator
                                  AnimatedContainer(
                                    duration: isDragging ? Duration.zero : const Duration(milliseconds: 300),
                                    transform: Matrix4.rotationZ(rotationAngle),
                                    transformAlignment: Alignment.center,
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      child: Container(
                                        margin: const EdgeInsets.only(top: 8),
                                        width: 6,
                                        height: 16,
                                        decoration: BoxDecoration(
                                          color: widget.isActiveState ? widget.solidColor : Colors.grey[300],
                                          borderRadius: BorderRadius.circular(4),
                                          boxShadow: widget.isActiveState ? [
                                            BoxShadow(color: widget.glowColor, blurRadius: 12)
                                          ] : [],
                                        ),
                                      ),
                                    ),
                                  ),
                                  // Center Value Text
                                  Container(
                                    width: 56,
                                    height: 56,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Colors.white.withOpacity(0.6),
                                      border: Border.all(color: Colors.grey[100]!),
                                    ),
                                    child: Text(
                                      "${widget.value.toInt()}%",
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: widget.isActiveState ? widget.solidColor : Colors.grey[400],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(
          widget.label.toUpperCase(),
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            letterSpacing: 2.0,
            color: Colors.grey,
          ),
        ),
      ],
    );
  }

  Widget _buildStepMarker(double val) {
    double deg = (val / 100) * 360;
    double rad = (deg - 90) * (math.pi / 180);
    bool isHighlighted = widget.isActiveState && widget.value >= val;
    
    // Position text around circle
    double radius = 68; // Outer radius for text
    double x = math.cos(rad) * radius;
    double y = math.sin(rad) * radius;

    return Transform.translate(
      offset: Offset(x, y),
      child: Text(
        val.toInt().toString(),
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.bold,
          color: isHighlighted ? widget.solidColor : Colors.grey[300],
        ),
      ),
    );
  }
}

class DialTicksPainter extends CustomPainter {
  final int numTicks;
  final double percent;
  final bool isActiveState;
  final Color solidColor;

  DialTicksPainter({
    required this.numTicks,
    required this.percent,
    required this.isActiveState,
    required this.solidColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    double radius = size.width / 2;
    Paint paint = Paint()
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < numTicks; i++) {
      double angle = (i / numTicks) * 2 * math.pi;
      double tickPercent = i / numTicks;
      
      bool isLit = isActiveState && percent > 0 && tickPercent <= percent;
      paint.color = isLit ? solidColor : (isActiveState ? Colors.grey[300]! : Colors.grey[100]!);

      double startR = radius - 8;
      double endR = radius;

      Offset p1 = Offset(radius + math.cos(angle - math.pi/2) * startR, radius + math.sin(angle - math.pi/2) * startR);
      Offset p2 = Offset(radius + math.cos(angle - math.pi/2) * endR, radius + math.sin(angle - math.pi/2) * endR);

      canvas.drawLine(p1, p2, paint);
    }
  }

  @override
  bool shouldRepaint(covariant DialTicksPainter oldDelegate) {
    return oldDelegate.percent != percent ||
           oldDelegate.isActiveState != isActiveState ||
           oldDelegate.solidColor != solidColor;
  }
}

// --- WAVEFORM PAINTER ---

class WaveformPainter extends CustomPainter {
  final Animation<double> animation;
  final bool isActive;
  final EmotionData emotionData;
  final double intensity;
  final Color lineColor;
  final Color shadowColor;

  WaveformPainter({
    required this.animation,
    required this.isActive,
    required this.emotionData,
    required this.intensity,
    required this.lineColor,
    required this.shadowColor,
  }) : super(repaint: animation);

  // Lerping state variables (simplified pseudo-lerp using static vars for a continuous instance effect)
  static double _lerpAmp = 0;
  static double _lerpComplexity = 1;
  static double _lerpSpeed = 1;

  @override
  void paint(Canvas canvas, Size size) {
    double time = animation.value * 100; // Continuous growing value

    double targetAmp = isActive ? (intensity / 100) * (size.height / 2.5) : 1;
    double targetComplexity = emotionData.complexity;
    double targetSpeed = emotionData.speed * (1 + (intensity / 200));

    // Smooth transition approximation
    _lerpAmp += (targetAmp - _lerpAmp) * 0.1;
    _lerpComplexity += (targetComplexity - _lerpComplexity) * 0.05;
    _lerpSpeed += (targetSpeed - _lerpSpeed) * 0.05;

    Paint pathPaint = Paint()
      ..color = lineColor
      ..strokeWidth = isActive ? 3 : 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;

    if (isActive) {
      pathPaint.maskFilter = MaskFilter.blur(BlurStyle.normal, 2 + (intensity / 100) * 4);
      // Simulating drop shadow via drawing it twice or using complex Path shadow.
      // We will draw a background thicker line for glow.
      Paint glowPaint = Paint()
        ..color = shadowColor
        ..strokeWidth = 8 + (intensity / 100) * 10
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 12 + (intensity / 100) * 15);
      
      Path path = _createWavePath(size, time);
      canvas.drawPath(path, glowPaint);
      pathPaint.maskFilter = null; // Clean line on top
      canvas.drawPath(path, pathPaint);
    } else {
      Path path = _createWavePath(size, time);
      canvas.drawPath(path, pathPaint);
    }
  }

  Path _createWavePath(Size size, double time) {
    Path path = Path();
    for (double x = 0; x <= size.width; x += 2) {
      double angle = (x / size.width) * math.pi * 6;
      double y = size.height / 2;

      if (_lerpAmp > 0.5) {
        double wave = math.sin(angle + time * _lerpSpeed);
        if (_lerpComplexity > 1.5) wave += 0.5 * math.sin(angle * 2.1 + time * _lerpSpeed * 1.3);
        if (_lerpComplexity > 2.5) wave += 0.25 * math.sin(angle * 3.5 - time * _lerpSpeed * 1.7);
        if (_lerpComplexity > 3.5) wave += 0.2 * math.sin(angle * 7.2 + time * _lerpSpeed * 2.5);

        y += wave * _lerpAmp;
      } else {
        // Standby static noise
        y += (math.Random().nextDouble() - 0.5) * 1.5;
      }

      if (x == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    Paint paint = Paint()..color = const Color(0xFFE5E7EB);
    for (double i = 0; i < size.width; i += 16) {
      for (double j = 0; j < size.height; j += 16) {
        canvas.drawCircle(Offset(i, j), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// --- OVERLAY SCREENS ---

class StartupScreen extends StatelessWidget {
  final ValueChanged<double> onSelect;

  const StartupScreen({super.key, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF111827).withOpacity(0.3),
      alignment: Alignment.center,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.95),
          borderRadius: BorderRadius.circular(32),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.2),
              blurRadius: 64,
              offset: const Offset(0, 32),
            )
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "How are you feeling today?",
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1F2937),
              ),
            ),
            const SizedBox(height: 24),
            ...emotionsList.map((emo) {
              double val = (emotionsList.indexOf(emo) * 25).toDouble();
              return Padding(
                padding: const EdgeInsets.only(bottom: 12.0),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => onSelect(val),
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.grey[200]!),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            emo.name,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF374151),
                            ),
                          ),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: Colors.grey[300],
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class TourTooltip extends StatelessWidget {
  final int step;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const TourTooltip({
    super.key,
    required this.step,
    required this.onNext,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final List<Map<String, String>> stepsData = [
      {
        "title": "Live Output",
        "desc": "Set your baseline emotion in Hz and visual waveform. The color shifts dynamically.",
      },
      {
        "title": "Baseline Control",
        "desc": "Set your emotional state using this dial. It snaps to key increments.",
      },
      {
        "title": "Intensity Level",
        "desc": "How much stronger do you feel the emotion? Increases amplitude and darkens the color.",
      },
      {
        "title": "Activate",
        "desc": "Press here to start the transmission.",
      }
    ];

    final current = stepsData[step];

    // Determine alignment roughly based on step
    Alignment alignment = Alignment.center;
    if (step == 0) alignment = const Alignment(0, -0.6);
    if (step == 1) alignment = const Alignment(-0.8, 0.4);
    if (step == 2) alignment = const Alignment(0.8, 0.4);
    if (step == 3) alignment = const Alignment(0, 0.8);

    return Align(
      alignment: alignment,
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 300,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.grey[100]!),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                blurRadius: 40,
                offset: const Offset(0, 16),
              )
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                current["title"]!.toUpperCase(),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                  color: Color(0xFF1F2937),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                current["desc"]!,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.5,
                  color: Colors.grey[600],
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.only(top: 12),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: Colors.grey[100]!)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "${step + 1} OF 4",
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2.0,
                        color: Colors.grey,
                      ),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: onSkip,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.grey[400],
                          ),
                          child: const Text("Skip", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: onNext,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1F2937),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                            elevation: 4,
                          ),
                          child: Text(
                            step == 3 ? "Finish" : "Next",
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
