import 'dart:math';
import 'dart:ui';
import 'package:flame/components.dart';
import 'package:flame/effects.dart';
import 'package:flame/events.dart';
import 'package:flame/game.dart';
import 'package:flame/input.dart';
import 'package:flame/particles.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/features/wellness/games/fireflygame/tibetan_bowl_audio.dart';
import 'package:lottie/lottie.dart';
import 'package:flame_audio/flame_audio.dart'; // Added for faster audio playback

class ZenFlowApp extends StatelessWidget {
  const ZenFlowApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Removed nested MaterialApp to prevent back button from exiting the entire app.
    // We use a Theme widget instead to preserve the styling if needed.
    return Theme(
      data: ThemeData(
        brightness: Brightness.light,
        scaffoldBackgroundColor: const Color(0xFFF0F5F0),
      ),
      child: const GameScreen(),
    );
  }
}

class GameScreen extends StatefulWidget {
  const GameScreen({super.key});

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with WidgetsBindingObserver {
  late ZenFlowGame _game;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _game = ZenFlowGame();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _game.resumeEngine();
    } else {
      _game.pauseEngine();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _game.pauseEngine();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // 1. The Game Layer
          GameWidget(game: _game),

          // 2. HUD Overlay (Top)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder<int>(
                      valueListenable: _game.scoreNotifier,
                      builder: (context, score, _) {
                        return _HudItem(
                          label: "Peace",
                          value: score.toString(),
                          color: const Color(0xFF2A3B2A),
                        );
                      },
                    ),
                    ValueListenableBuilder<String>(
                      valueListenable: _game.stateNotifier,
                      builder: (context, state, _) {
                        return _HudItem(
                          label: "State",
                          value: state,
                          color: const Color(0xFFD4AF37),
                          alignRight: true,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 3. Floating Dock (Bottom)
          Positioned(
            bottom: 48,
            left: 0,
            right: 0,
            child: Center(child: _ZenDock(onTap: () => _game.handleInput())),
          ),

          // 4. Start Overlay
          ValueListenableBuilder<bool>(
            valueListenable: _game.isPlayingNotifier,
            builder: (context, isPlaying, _) {
              if (isPlaying) return const SizedBox.shrink();
              return Container(
                color: const Color(0xFFF0F5F0),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 200,
                        height: 200,
                        child: ClipRRect(
                          child: Lottie.asset(
                            'assets/images/Bonsai_Tree.json',
                            repeat: true,
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),
                      Text(
                        "I-Ki-Zen",
                        style: GoogleFonts.cinzelDecorative(
                          fontSize: 32,
                          color: const Color(0xFF2A3B2A),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        "Breath of Life",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.zenMaruGothic(
                          fontSize: 14,
                          color: Colors.grey,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 48),
                      ElevatedButton(
                        onPressed: () => _game.startGame(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2A3B2A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 48,
                            vertical: 16,
                          ),
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          "Begin",
                          style: GoogleFonts.zenMaruGothic(
                            fontWeight: FontWeight.bold,
                            letterSpacing: 4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

// --- HUD WIDGETS ---

class _HudItem extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool alignRight;

  const _HudItem({
    required this.label,
    required this.value,
    required this.color,
    this.alignRight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: alignRight
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: GoogleFonts.zenMaruGothic(
            fontSize: 10,
            letterSpacing: 4,
            color: Colors.grey.withOpacity(0.6),
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: GoogleFonts.cinzelDecorative(
            fontSize: 24,
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _ZenDock extends StatefulWidget {
  final VoidCallback onTap;
  const _ZenDock({required this.onTap});

  @override
  State<_ZenDock> createState() => _ZenDockState();
}

class _ZenDockState extends State<_ZenDock>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 100),
    );
    _scaleAnim = Tween<double>(begin: 1.0, end: 0.92).animate(_controller);
  }

  void _tap() {
    _controller.forward().then((_) => _controller.reverse());
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 20),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.5),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: Colors.white.withOpacity(0.6)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2A3B2A).withOpacity(0.05),
            blurRadius: 40,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: GestureDetector(
        onTapDown: (_) => _tap(),
        child: AnimatedBuilder(
          animation: _scaleAnim,
          builder: (context, child) => Transform.scale(
            scale: _scaleAnim.value,
            child: Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(
                  colors: [Colors.white, Color(0xFFF0F0F0)],
                  center: Alignment(-0.2, -0.2),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                  const BoxShadow(
                    color: Colors.white,
                    blurRadius: 4,
                    spreadRadius: 2,
                  ),
                ],
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: const Center(
                child: Text("🥣", style: TextStyle(fontSize: 36)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// --- GAME LOGIC (FLAME) ---

class ZenFlowGame extends FlameGame with TapDetector {
  // Config
  static const double waveAmp = 90.0;
  static const double waveFreq = 0.002;
  static const double speed =
      60.0; // Pixels per second drift (matched to ~1.1 in JS)
  static const double timeFactor = 0.7; // Matches the 0.0007 breath cycle speed
  static const double playerX = 200.0;
  static const double hitRadius =
      10.0; // Restored to a larger value to catch stars from the line
  static const Offset basketHitOffset = Offset(-3, -5);

  // State Notifiers for Flutter UI
  final ValueNotifier<int> scoreNotifier = ValueNotifier(0);
  final ValueNotifier<String> stateNotifier = ValueNotifier("Breathing");
  final ValueNotifier<bool> isPlayingNotifier = ValueNotifier(false);

  // Game State
  double _time = 0;
  double _lastSpawn = 0;
  int _combo = 0;
  bool _isPlaying = false;

  // Components
  late BambooForest _forest;
  late Character _character;
  late WaveLine _wave;

  // Audio Controller (Placeholder)
  final AudioController _audio = AudioController();

  @override
  Color backgroundColor() => const Color(0xFFF0F5F0);

  @override
  Future<void> onLoad() async {
    // 1. Add Background
    _forest = BambooForest();
    add(_forest);

    // 2. Add Wave
    _wave = WaveLine();
    add(_wave);

    // 3. Add Character
    _character = Character();
    add(_character);
  }

  // void startGame() {
  //   _isPlaying = true;
  //   _combo = 0;
  //   scoreNotifier.value = 0;
  //   stateNotifier.value = "Breathing";
  //   isPlayingNotifier.value = true;

  //   // Clear existing stars/particles
  //   children.whereType<Star>().forEach((s) => s.removeFromParent());
  //   children.whereType<Petal>().forEach((p) => p.removeFromParent());

  //   _audio.playAmbience();
  // }

  static const double breathCycleDuration = 16.8;
  int _lastBreathStep = -1;

  void startGame() {
    _isPlaying = true;
    _combo = 0;
    scoreNotifier.value = 0;
    stateNotifier.value = "Breathing";
    isPlayingNotifier.value = true;

    _time = 0;
    _lastBreathStep = -1;

    children.whereType<Star>().forEach((s) => s.removeFromParent());
    children.whereType<Petal>().forEach((p) => p.removeFromParent());
  }

  @override
  void update(double dt) {
    super.update(dt);
    if (!_isPlaying) return;

    _time += dt;
    // BREATHING CYCLE
    double cyclePosition = _time % breathCycleDuration;
    double progress = cyclePosition / breathCycleDuration;

    // 14 step breathing cycle
    int currentStep = (progress * 14).floor().clamp(0, 13);

    if (currentStep != _lastBreathStep) {
      _lastBreathStep = currentStep;
      _handleBreathStep(currentStep);
    }

    // Star Spawning (Every ~4 seconds)
    if (_time - _lastSpawn > 4.0) {
      add(Star(xStart: size.x + 50));
      _lastSpawn = _time;
    }
  }

  void _handleBreathStep(int step) {
    if (step < 6) {
      // INHALE (ascending tones)
      _audio.playBreathStep(step);
    } else if (step > 6 && step < 13) {
      // EXHALE (descending tones)
      int descendingIndex = 12 - step;
      _audio.playBreathStep(descendingIndex);
    }

    // Optional: update UI text
    if (step < 6) {
      stateNotifier.value = "Inhale";
    } else if (step == 6) {
      stateNotifier.value = "Hold";
    } else if (step < 13) {
      stateNotifier.value = "Exhale";
    } else {
      stateNotifier.value = "Hold";
    }
  }

  @override
  void onRemove() {
    _audio.dispose();
    super.onRemove();
  }

  // void handleInput() {
  //   if (!_isPlaying) return;

  //   final basketPos = Vector2(playerX - 55, _wave.getYAt(playerX - 55, _time));
  //   bool caught = false;

  //   // Check collision with Stars
  //   for (final star in children.whereType<Star>()) {
  //     if (star.isHit) continue;

  //     final dist = (star.position - basketPos).length;
  //     if (dist < hitRadius) {
  //       star.collect();
  //       caught = true;
  //       _combo++;
  //       scoreNotifier.value++;

  //       // Audio Logic
  //       if (scoreNotifier.value % 7 == 0) {
  //         // _audio.playDeepResonance();
  //         _triggerDeepVisual();
  //         _updateTextState(true);
  //       } else {
  //         // _audio.playBowl();
  //         _updateTextState(false);
  //       }

  //       // Spawn Visuals
  //       _spawnPetals(basketPos);
  //       _spawnRipple(basketPos);
  //       break;
  //     }
  //   }

  //   if (!caught && _combo > 0) {
  //     _combo = 0;
  //     stateNotifier.value = "Stillness";
  //   }
  // }

  // void handleInput() {
  //   if (!_isPlaying) return;

  //   // CORRECTION: Get the basket position correctly
  //   // The basket is at offset -55 from the character position
  //   final characterPos = Vector2(
  //     ZenFlowGame.playerX,
  //     (size.y / 2) +
  //         sin(
  //               ZenFlowGame.playerX * ZenFlowGame.waveFreq +
  //                   _time * ZenFlowGame.timeFactor,
  //             ) *
  //             ZenFlowGame.waveAmp,
  //   );

  //   // Hit detection logic shifted slightly right of the visual basket
  //   final basketPos = Vector2(
  //     characterPos.x - 45,
  //     characterPos.y - 70,
  //   );

  //   bool caught = false;

  //   // Check collision with Stars
  //   for (final star in children.whereType<Star>()) {
  //     if (star.isHit) continue;

  //     final dist = (star.position - basketPos).length;
  //     if (dist < hitRadius) {
  //       star.collect();
  //       caught = true;
  //       _combo++;
  //       scoreNotifier.value++;

  //       // FIX: Play sound on every successful catch
  //       _audio.playBowl(); // Play regular bowl sound for each catch

  //       // Special deep sound every 7 catches
  //       if (scoreNotifier.value % 7 == 0) {
  //         _audio.playDeepResonance();
  //         _triggerDeepVisual();
  //         _updateTextState(true);
  //       } else {
  //         _updateTextState(false);
  //       }

  //       // Spawn Visuals
  //       _spawnPetals(basketPos);
  //       _spawnRipple(basketPos);
  //       // Removed break to allow catching multiple stars in a single tap
  //     }
  //   }

  //   if (!caught && _combo > 0) {
  //     _combo = 0;
  //     stateNotifier.value = "Stillness";
  //   }
  // }

  // Inside ZenFlowGame class

  void handleInput() {
    if (!_isPlaying) return;

    // 1. Calculate the exact position of the visual basket
    // The character bobs, so we include the 'bob' offset for precise hitting
    final double t = _time;
    final double bob = sin(t * 2.0) * 6;

    final characterY =
        (size.y / 2) +
        sin(
              ZenFlowGame.playerX * ZenFlowGame.waveFreq +
                  t * ZenFlowGame.timeFactor,
            ) *
            ZenFlowGame.waveAmp;

    // The basket is visually offset by (-55, -85) then translated by (0, 15) for the rope
    // and finally affected by the character's bobbing.
    final basketPos = Vector2(
      ZenFlowGame.playerX + ZenFlowGame.basketHitOffset.dx,
      characterY + bob + ZenFlowGame.basketHitOffset.dy,
    );

    bool caught = false;

    // 2. Check collision with Stars
    // Filter for stars that are close to the basket
    for (final star in children.whereType<Star>()) {
      if (star.isHit) continue;

      final dist = (star.position - basketPos).length;

      if (dist <= ZenFlowGame.hitRadius + Star.touchRadius) {
        star.collect();
        caught = true;
        _combo++;
        scoreNotifier.value++;

        // 3. Evolving Sound Logic
        // We pass the combo to the audio controller to increase pitch/intensity
        _audio.playSuccessSound(_combo);

        // Visual feedback
        _spawnPetals(basketPos);
        _spawnRipple(basketPos);

        if (_combo % 7 == 0) {
          _triggerDeepVisual();
          _audio.playDeepResonance();
        }

        _updateTextState(false);
        break; // Catch one star per click for better "rhythm" feel
      }
    }

    // 4. Reset combo if they click and miss
    if (!caught) {
      _combo = 0;
      stateNotifier.value = "Stillness";
      // Optional: play a "thud" or "water drop" sound for a miss
    }
  }

  void _updateTextState(bool isDeep) {
    if (isDeep) {
      stateNotifier.value = "Harmonic Flow";
    } else {
      final words = ["Breathing", "Flowing", "Resonant", "Deep", "Ethereal"];
      final idx = min((_combo / 3).floor(), words.length - 1);
      stateNotifier.value = words[idx];
    }
  }

  void _spawnPetals(Vector2 pos) {
    for (int i = 0; i < 3; i++) {
      // Reduced count from 6 to 3 for performance
      add(Petal(position: pos));
    }
  }

  void _spawnRipple(Vector2 pos) {
    add(Ripple(position: pos));
  }

  void _triggerDeepVisual() {
    add(DeepPulse(position: size / 2));
  }

  // Passing time to components that need global sync
  double get gameTime => _time;
}

// --- COMPONENTS ---

class BambooForest extends Component with HasGameRef<ZenFlowGame> {
  final Random _rng = Random();
  late List<_BambooStalk> _stalks;

  @override
  void onGameResize(Vector2 size) {
    super.onGameResize(size);
    _generateForest(size.x, size.y);
  }

  void _generateForest(double width, double height) {
    _stalks = [];
    // Reduced density generation (Sparse)
    final layers = [
      {'count': 5, 'w': 4.0, 'alpha': 0.05, 'speed': 0.2},
      {'count': 3, 'w': 10.0, 'alpha': 0.08, 'speed': 0.4},
      {'count': 2, 'w': 18.0, 'alpha': 0.12, 'speed': 0.6},
    ];

    for (var layer in layers) {
      int count = layer['count'] as int;
      for (int i = 0; i < count; i++) {
        _stalks.add(
          _BambooStalk(
            x: (width / count) * i + (_rng.nextDouble() * 50),
            width: (layer['w'] as double) + (_rng.nextDouble() * 6),
            color: Color.fromRGBO(60, 85, 60, layer['alpha'] as double),
            swaySpeed: 0.5 + _rng.nextDouble() * 0.5,
            swayOffset: _rng.nextDouble() * pi * 2,
          ),
        );
      }
    }
  }

  @override
  void render(Canvas canvas) {
    final t = gameRef.gameTime;

    for (final stalk in _stalks) {
      final sway = sin(t * stalk.swaySpeed + stalk.swayOffset) * 10;
      final paint = Paint()
        ..color = stalk.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stalk.width
        ..strokeCap = StrokeCap.butt;

      final path = Path();
      path.moveTo(stalk.x, gameRef.size.y);
      path.quadraticBezierTo(
        stalk.x + sway / 2,
        gameRef.size.y / 2,
        stalk.x + sway,
        -50,
      );
      canvas.drawPath(path, paint);

      // Draw Nodes
      int segments = 8;
      double segH = gameRef.size.y / segments;
      paint.strokeWidth = 1;

      for (int j = 1; j < segments; j++) {
        double y = gameRef.size.y - (j * segH);
        double nodeX = stalk.x + (sway * (j / segments));
        canvas.drawLine(
          Offset(nodeX - stalk.width / 2 - 2, y),
          Offset(nodeX + stalk.width / 2 + 2, y),
          paint,
        );
      }
    }
  }
}

class _BambooStalk {
  final double x;
  final double width;
  final Color color;
  final double swaySpeed;
  final double swayOffset;
  _BambooStalk({
    required this.x,
    required this.width,
    required this.color,
    required this.swaySpeed,
    required this.swayOffset,
  });
}

class WaveLine extends PositionComponent with HasGameRef<ZenFlowGame> {
  @override
  void render(Canvas canvas) {
    final t = gameRef.gameTime;
    final paint = Paint()
      ..color = const Color(0xFFD4AF37).withOpacity(0.2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final path = Path();
    bool first = true;

    for (double x = 0; x <= gameRef.size.x; x += 5) {
      double y = getYAt(x, t);
      if (first) {
        path.moveTo(x, y);
        first = false;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  double getYAt(double x, double t) {
    return (gameRef.size.y / 2) +
        sin(x * ZenFlowGame.waveFreq + t * ZenFlowGame.timeFactor) *
            ZenFlowGame.waveAmp;
  }
}

class Character extends PositionComponent with HasGameRef<ZenFlowGame> {
  @override
  void update(double dt) {
    super.update(dt);
    final t = gameRef.gameTime;
    // Follow the wave at playerX
    x = ZenFlowGame.playerX;
    y =
        (gameRef.size.y / 2) +
        sin(x * ZenFlowGame.waveFreq + t * ZenFlowGame.timeFactor) *
            ZenFlowGame.waveAmp;
  }

  @override
  void render(Canvas canvas) {
    final t = gameRef.gameTime;
    final bob = sin(t * 2.0) * 6; // Breathing bob

    canvas.save();
    canvas.translate(0, bob);

    // 1. Aura - Shifted slightly right to -45 per user request
    final auraPaint = Paint()
      ..color = const Color(0xFFD4AF37).withOpacity(0.03 + sin(t * 5) * 0.02)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(
      ZenFlowGame.basketHitOffset,
      ZenFlowGame.hitRadius,
      auraPaint,
    );

    final auraStroke = Paint()
      ..color = const Color(0xFFD4AF37).withOpacity(0.1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(
      ZenFlowGame.basketHitOffset,
      ZenFlowGame.hitRadius,
      auraStroke,
    );

    // 2. Pole
    final polePaint = Paint()
      ..color = const Color(0xFF5C6B45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    final polePath = Path();
    polePath.moveTo(-50, -80); // Restored to original high position
    polePath.lineTo(20, 20);
    canvas.drawPath(polePath, polePaint);

    // 3. Woman
    final womanPaint = Paint()..color = const Color(0xFF2A3B2A);
    final bodyPath = Path();
    bodyPath.moveTo(-5, -45);
    bodyPath.cubicTo(-20, -15, -20, 15, 0, 35); // Curves ported
    bodyPath.cubicTo(15, 15, 10, -15, 10, -45);
    canvas.drawPath(bodyPath, womanPaint);
    canvas.drawCircle(const Offset(2, -55), 8, womanPaint); // Head

    // 4. Hat
    final hatPaint = Paint()..color = const Color(0xFFC5A059);
    final hatPath = Path();
    hatPath.moveTo(-22, -60);
    hatPath.lineTo(2, -80);
    hatPath.lineTo(26, -60);
    hatPath.close();
    canvas.drawPath(hatPath, hatPaint);

    // 5. Basket (Swinging)
    canvas.save();
    canvas.translate(-55, -85); // Restored to original high position
    canvas.rotate(sin(t * 2.5) * 0.1);

    // Rope
    canvas.drawLine(
      Offset.zero,
      const Offset(0, 15),
      Paint()
        ..color = const Color(0xFF8B5A2B)
        ..strokeWidth = 2,
    );

    // Basket Body
    canvas.translate(0, 15);
    final basketPaint = Paint()..color = const Color(0xFF8B5A2B);
    final basketPath = Path();
    basketPath.moveTo(-18, 0);
    basketPath.lineTo(18, 0);
    basketPath.lineTo(14, 22);
    basketPath.lineTo(-14, 22);
    basketPath.close();
    canvas.drawPath(basketPath, basketPaint);

    canvas.restore(); // End Basket
    canvas.restore(); // End Character
  }
}

class Star extends PositionComponent with HasGameRef<ZenFlowGame> {
  static const double touchRadius = 9.0;

  final double offset = Random().nextDouble() * 10;
  bool isHit = false;

  Star({required double xStart}) {
    x = xStart;
  }

  @override
  void update(double dt) {
    super.update(dt);
    final t = gameRef.gameTime;

    x -= ZenFlowGame.speed * dt; // Drift left
    y =
        (gameRef.size.y / 2) +
        sin(x * ZenFlowGame.waveFreq + t * ZenFlowGame.timeFactor) *
            ZenFlowGame.waveAmp; // Aligned exactly with the wave line

    if (x < -100) removeFromParent();
  }

  void collect() {
    isHit = true;
    // Enhanced "blast" effect with scale and fade
    add(
      OpacityEffect.fadeOut(
        LinearEffectController(0.15),
        onComplete: () => removeFromParent(),
      ),
    );
    add(ScaleEffect.by(Vector2.all(2.5), LinearEffectController(0.15)));
  }

  @override
  void render(Canvas canvas) {
    final t = gameRef.gameTime;
    final pulse = 1 + sin(t * 4 + offset) * 0.2;

    canvas.save();
    canvas.scale(pulse, pulse);

    // Glow - simplified color to avoid heavy blur filtering if needed,
    // but the main issue was the audio. Keeping it simple.
    canvas.drawCircle(
      Offset.zero,
      9, // Slightly larger
      Paint()
        ..color = const Color(0xFFD4AF37).withOpacity(0.3)
        ..maskFilter = const MaskFilter.blur(
          BlurStyle.normal,
          5,
        ), // Reduced blur
    );
    // Core
    canvas.drawCircle(Offset.zero, 6, Paint()..color = const Color(0xFFD4AF37));

    canvas.restore();
  }
}

class Petal extends PositionComponent {
  late Vector2 velocity;
  double life = 1.0;
  double angle = 0;

  Petal({required Vector2 position}) {
    this.position = position;
    final r = Random();
    velocity = Vector2(
      (r.nextDouble() - 0.5) * 100,
      (r.nextDouble() - 0.5) * 100 - 30,
    );
    angle = r.nextDouble() * pi;
  }

  @override
  void update(double dt) {
    super.update(dt);
    position += velocity * dt;
    velocity.y += 50 * dt; // Gravity
    life -= 0.5 * dt;
    angle += dt;

    if (life <= 0) removeFromParent();
  }

  @override
  void render(Canvas canvas) {
    canvas.save();
    canvas.rotate(angle);
    final paint = Paint()..color = const Color(0xFFE09F9F).withOpacity(life);
    // Draw ellipse
    canvas.drawOval(const Rect.fromLTWH(-4, -2, 8, 4), paint);
    canvas.restore();
  }
}

class Ripple extends PositionComponent {
  double radius = 0;
  double life = 1.0;

  Ripple({required Vector2 position}) {
    this.position = position;
  }

  @override
  void update(double dt) {
    super.update(dt);
    radius += 50 * dt;
    life -= 0.8 * dt;
    if (life <= 0) removeFromParent();
  }

  @override
  void render(Canvas canvas) {
    final paint = Paint()
      ..color = const Color(0xFFD4AF37).withOpacity(life * 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(Offset.zero, radius, paint);
  }
}

class DeepPulse extends PositionComponent {
  double life = 0;

  DeepPulse({required Vector2 position}) {
    this.position = position;
    // Anchor center for scaling
    anchor = Anchor.center;
  }

  @override
  void update(double dt) {
    life += dt;
    // 10 second animation matching the breath/sound cycle
    if (life > 10) removeFromParent();
  }

  @override
  void render(Canvas canvas) {
    // Pulse animation logic: scale up, fade out
    double progress = min(life / 10.0, 1.0);
    double scale = 0.8 + (progress * 4.0); // Expand to screen
    double alpha = 0;

    // Fade in then out
    if (progress < 0.1) {
      alpha = progress * 3.0; // Quick fade in
    } else {
      alpha = 0.3 * (1.0 - progress); // Slow fade out
    }

    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFD4AF37).withOpacity(alpha),
          Colors.transparent,
        ],
        stops: const [0.0, 0.7],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: 200 * scale));

    canvas.drawCircle(Offset.zero, 200 * scale, paint);
  }
}

// --- AUDIO STUB ---
// Note: Pure procedural audio synthesis (Oscillators) requires native plugins
// in Flutter. For production, record the web sounds as mp3 assets.
// class AudioController {
//   void playAmbience() {
//     print("Playing Pink Noise Ambience (Loop)");
//     // Implementation: flame_audio.AudioPlayer().play('wind.mp3', loop: true);
//   }

//   void playBowl() {
//     print("Playing Singing Bowl Note");
//     // Implementation: flame_audio.AudioPool.create('bowl_c.mp3').start();
//   }

//   void playDeepResonance() {
//     print("Playing Deep OM + Grand Bell");
//     // Implementation: flame_audio.AudioPool.create('deep_om.mp3').start();
//   }
// }

// class AudioController {
//   final TibetanBowlAudio _bowl = TibetanBowlAudio();

//   void playBreathStep(int stepIndex) {
//     _bowl.playDing(stepIndex: stepIndex, volume: 0.6);
//   }

//   void dispose() {
//     _bowl.dispose();
//   }
// }

// class AudioController {
//   final TibetanBowlAudio _bowl = TibetanBowlAudio();

//   AudioController() {
//     // Set prefix to assets/music/ to match the project structure
//     FlameAudio.audioCache.prefix = 'assets/music/';
//   }

//   void playBreathStep(int stepIndex) {
//     _bowl.playDing(stepIndex: stepIndex, volume: 0.6);
//   }

//   // Optimized sound playback for high-frequency gameplay events (star catches)
//   // This avoids the CPU-heavy WAV synthesis occurring on every catch.
//   void playBowl() {
//     try {
//       // Use pre-recorded asset for instant feedback without synthesis freeze
//       FlameAudio.play('bowl-music.mp3', volume: 0.7);
//     } catch (e) {
//       // Fallback to synthesis if asset fails, though it may cause a small hitch
//       _bowl.playDing(stepIndex: 3, volume: 0.6);
//     }
//   }

//   void playDeepResonance() {
//     try {
//       // Use a deeper pre-recorded asset
//       FlameAudio.play('bowl-gong.mp3', volume: 0.9);
//     } catch (e) {
//       _bowl.playDing(stepIndex: 0, volume: 0.8);
//     }
//   }

//   void dispose() {
//     _bowl.dispose();
//   }
// }

class AudioController {
  final TibetanBowlAudio _bowl = TibetanBowlAudio();

  AudioController() {
    // Set prefix to assets/music/ where the recorded bowl sounds are stored
    FlameAudio.audioCache.prefix = 'assets/music/';
  }

  // Missing method that was causing the game to crash during breathing
  void playBreathStep(int stepIndex) {
    _bowl.playDing(stepIndex: stepIndex, volume: 0.6);
  }

  // Background Ambience (Pink Noise/Wind)
  void playAmbience() {
    // Best handled with a looping mp3 in assets
    // FlameAudio.loop('zen_garden_ambience.mp3', volume: 0.3);
  }

  void playSuccessSound(int combo) {
    // TibetanBowlAudio has only 6 frequencies (indices 0-5)
    int pitchIndex = (combo - 1) % 6;
    _bowl.playDing(stepIndex: pitchIndex, volume: 0.5 + (pitchIndex * 0.05));

    // Play the "Tang" effect if available
    try {
      FlameAudio.play('bowl-music.mp3', volume: 0.6);
    } catch (_) {}
  }

  void playDeepResonance() {
    _bowl.playDing(stepIndex: 0, volume: 1.0); // Deepest bowl
    try {
      FlameAudio.play('bowl-gong.mp3', volume: 0.8);
    } catch (_) {}
  }

  void dispose() => _bowl.dispose();
}
