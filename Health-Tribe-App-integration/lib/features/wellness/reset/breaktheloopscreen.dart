import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:health_tribe_app/core/models/thought_model.dart';
import 'package:health_tribe_app/core/services/garden_stats_service.dart';
import 'package:health_tribe_app/core/services/thoughts_service.dart';
import 'package:health_tribe_app/features/wellness/games/fireflygame/firefly_breathing_game.dart';
import 'package:health_tribe_app/features/wellness/reset/EmotionPage.dart';
import 'package:health_tribe_app/features/wellness/reset/burnitscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/coming_soon_page.dart';
import 'package:health_tribe_app/features/wellness/reset/focusswitchpage.dart';
import 'package:health_tribe_app/features/wellness/reset/reset_page_route.dart';
import 'package:health_tribe_app/features/wellness/reset/screens/tune_state_screen.dart';
import 'package:health_tribe_app/features/wellness/reset/screens/victoryscreen.dart';
import 'package:health_tribe_app/features/wellness/reset/widget/loopbrokencard.dart';
import 'package:health_tribe_app/features/wellness/reset/widget/reset_step_progress_header.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';

const Color _breakTheLoopCtaColor = Color(0xFF14AE5C);
bool? _hasDeviceVibrator;

Future<void> _playShortDeviceVibration({int durationMs = 16}) async {
  try {
    _hasDeviceVibrator ??= await Vibration.hasVibrator() ?? false;
    if (_hasDeviceVibrator == true) {
      await Vibration.vibrate(duration: durationMs);
    }
  } catch (_) {
    // Keep haptics optional: if vibration API fails, UI should continue normally.
  }
}

class BreakTheLoopApp extends StatelessWidget {
  const BreakTheLoopApp({super.key});

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    return Theme(
      data: baseTheme.copyWith(
        useMaterial3: true,
        textTheme: GoogleFonts.plusJakartaSansTextTheme(baseTheme.textTheme),
        scaffoldBackgroundColor: const Color(0xFFF1F5F9), // slate-100
      ),
      child: const MainNavigator(),
    );
  }
}

// --- App State ---
class AppState {
  static String context = 'workspace';
  static List<String> gateElements = [];
  static double turbulence = 50.0;
  static double intensity = 50.0;
  static String? selectedEmotion;
  static Color? selectedEmotionColor;
  static Color? selectedThoughtColor;
  static List<String> selectedThoughts = [];
  static Map<String, ThoughtBattleCopy> selectedThoughtBattleCopies = {};
  static List<String> defeatedGhosts = [];
}

class ThoughtBattleCopy {
  final String ground;
  final String reframe;
  final String release;
  final String takeAction;
  final String lottieUrl;

  const ThoughtBattleCopy({
    required this.ground,
    required this.reframe,
    required this.release,
    required this.takeAction,
    this.lottieUrl = '',
  });

  String textForSlash(int slash) {
    final text = switch (slash) {
      1 => ground,
      2 => reframe,
      3 => release,
      _ => '',
    };
    return text.trim();
  }
}

// --- Navigation Controller ---
class MainNavigator extends StatefulWidget {
  const MainNavigator({super.key});

  @override
  State<MainNavigator> createState() => _MainNavigatorState();
}

class _MainNavigatorState extends State<MainNavigator> {
  String _currentScreen = 'L0';
  final List<String> _history = [];
  String _activeBattleThought = "";
  bool _sessionCompleted = false;

  void _navigateTo(String screen, {String? battleThought}) {
    setState(() {
      _history.add(_currentScreen);
      _currentScreen = screen;
      if (battleThought != null) _activeBattleThought = battleThought;
    });
  }

  void _goBack() {
    if (_history.isNotEmpty) {
      setState(() {
        _currentScreen = _history.removeLast();
      });
      return;
    }

    Navigator.maybePop(context);
  }

  Future<void> _completeSessionAndNavigateToVictory() async {
    if (_sessionCompleted) return;
    _sessionCompleted = true;
    unawaited(_saveBreakTheLoopSession());
    if (mounted) {
      _navigateTo('VICTORY');
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget screen;
    switch (_currentScreen) {
      case 'GATE':
        screen = GateScreen(
          onNext: () => _navigateTo('TUNER'),
          onBack: _goBack,
        );
        break;
      case 'TUNER':
        screen = TuneStateScreen(
          initialTurbulence: AppState.turbulence,
          initialIntensity: AppState.intensity,
          onTurbulenceChanged: (value) => AppState.turbulence = value,
          onIntensityChanged: (value) => AppState.intensity = value,
          onNext: () {
            if (AppState.context == 'emotions') {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const FireflyBreathingGame()),
              );
              return;
            }

            _navigateTo('L1');
          },
          onBack: _goBack,
        );
        break;
      case 'L1':
        screen = L1EmotionScreen(
          onNext: () =>
              _navigateTo(AppState.context == 'emotions' ? 'TUNER' : 'L2'),
          onBack: _goBack,
        );
        break;
      case 'L2':
        screen = L2ThoughtScreen(
          onNext: () => _navigateTo(
            AppState.context == 'relationships' ? 'BATTLE_HUB' : 'BREATHE',
          ),
          onBack: _goBack,
        );
        break;
      case 'BREATHE':
        screen = BreatheScreen(onNext: () => _navigateTo('BATTLE_HUB'));
        break;
      case 'BATTLE_HUB':
        screen = BattleHubScreen(
          onEnterArena: (t) => _navigateTo('BATTLE_ARENA', battleThought: t),
          onVictory: () => unawaited(_completeSessionAndNavigateToVictory()),
        );
        break;
      case 'BATTLE_ARENA':
        screen = BattleArenaScreen(
          thought: _activeBattleThought,
          onFinish: () {
            if (!AppState.defeatedGhosts.contains(_activeBattleThought)) {
              AppState.defeatedGhosts.add(_activeBattleThought);
            }
            _goBack();
          },
        );
        break;
      case 'VICTORY':
        screen = const VictoryScreen();
        break;
      case 'L0':
      default:
        screen = L0LandingScreen(
          onSelect: (ctx) {
            AppState.context = ctx;
            AppState.selectedEmotion = null;
            AppState.selectedEmotionColor = null;
            AppState.selectedThoughtColor = null;
            AppState.selectedThoughts = [];
            AppState.selectedThoughtBattleCopies = {};
            AppState.defeatedGhosts = [];
            _sessionCompleted = false;

            if (ctx == 'relationships') {
              _navigateTo('L1');
              return;
            }

            if (ctx == 'emotions') {
              _navigateTo('L1');
              return;
            }

            _navigateTo('GATE');
          },
        );
    }

    return PopScope(
      canPop: _history.isEmpty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _history.isNotEmpty) {
          _goBack();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC), // slate-50
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          transitionBuilder: (child, animation) {
            return FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: animation.drive(
                  Tween(
                    begin: const Offset(0.05, 0),
                    end: Offset.zero,
                  ).chain(CurveTween(curve: Curves.easeOutCubic)),
                ),
                child: child,
              ),
            );
          },
          child: SizedBox.expand(key: ValueKey(_currentScreen), child: screen),
        ),
      ),
    );
  }
}

// --- SCREEN: L0 LANDING ---
class L0LandingScreen extends StatelessWidget {
  final Function(String) onSelect;
  const L0LandingScreen({super.key, required this.onSelect});

  void _handleContextTap(
    BuildContext context, {
    required String id,
    required String title,
    required String description,
  }) {
    if (id == 'workspace') {
      Navigator.push(context, buildResetSlideRoute(const ResetApp()));
      return;
    }

    if (id == 'relationships') {
      Navigator.push(
        context,
        buildResetSlideRoute(
          const EmotionPage(l0Slug: 'relationships', title: 'Relationships'),
        ),
      );
      return;
    }

    if (id == 'emotions') {
      onSelect(id);
      return;
    }

    Navigator.push(
      context,
      buildResetSlideRoute(
        ComingSoonPage(
          featureTitle: title,
          subtitle:
              '$title support for $description is coming in a future update.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final contexts =
        <
          ({
            String id,
            String title,
            String desc,
            FaIconData? icon,
            String? svgAsset,
            Color color,
          })
        >[
          (
            id: 'workspace',
            title: 'Workspace',
            desc: 'Office & career',
            icon: FontAwesomeIcons.briefcase,
            svgAsset: null,
            color: const Color(0xFFF97316),
          ),
          (
            id: 'relationships',
            title: 'Relationships',
            desc: 'People & bonds',
            icon: FontAwesomeIcons.users,
            svgAsset: null,
            color: const Color(0xFFCA8A04),
          ),
          (
            id: 'emotions',
            title: 'Grounding',
            desc: 'Stabilize your emotions',
            icon: null,
            svgAsset: 'assets/images/Emotions.svg',
            color: const Color(0xFF3B82F6),
          ),
          (
            id: 'social',
            title: 'Social',
            desc: 'Groups & spaces',
            icon: FontAwesomeIcons.userGroup,
            svgAsset: null,
            color: const Color(0xFF16A34A),
          ),
        ];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 30),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hello!',
                        style: TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF0F172A),
                          letterSpacing: -0.5,
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            'Where are you stuck today?',
                            style: TextStyle(
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.w500,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(width: 16),
                          const _BreakLoopHeaderBadge(
                            icon: Icons.multitrack_audio_rounded,
                            backgroundColor: Color(0xFFE0ECFF),
                            iconColor: Color(0xFF2563EB),
                          ),
                          const SizedBox(width: 10),
                          const _BreakLoopHeaderBadge(
                            icon: Icons.park_outlined,
                            backgroundColor: Color(0xFFE4F9EC),
                            iconColor: Color(0xFF059669),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 32),
            const _BreakLoopBurnItCard(),
            const SizedBox(height: 18),
            Expanded(
              child: ListView.separated(
                itemCount: contexts.length,
                separatorBuilder: (_, __) => const SizedBox(height: 16),
                itemBuilder: (context, index) {
                  final ctx = contexts[index];
                  return GestureDetector(
                    onTap: () => _handleContextTap(
                      context,
                      id: ctx.id,
                      title: ctx.title,
                      description: ctx.desc,
                    ),
                    child: Container(
                      height: 128,
                      decoration: BoxDecoration(
                        color: ctx.color,
                        borderRadius: BorderRadius.circular(28),
                        boxShadow: [
                          BoxShadow(
                            color: ctx.color.withOpacity(0.3),
                            blurRadius: 20,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          Positioned(
                            right: 6,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: Opacity(
                                opacity: 0.2,
                                child: ctx.svgAsset != null
                                    ? SvgPicture.asset(
                                        ctx.svgAsset!,
                                        width: 90,
                                        height: 90,
                                        colorFilter: const ColorFilter.mode(
                                          Colors.white,
                                          BlendMode.srcIn,
                                        ),
                                      )
                                    : FaIcon(
                                        ctx.icon,
                                        size: 100,
                                        color: Colors.white,
                                      ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(24.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  ctx.title,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  ctx.desc,
                                  style: TextStyle(
                                    color: Colors.white.withOpacity(0.9),
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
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
    );
  }
}

class _BreakLoopHeaderBadge extends StatelessWidget {
  final IconData icon;
  final Color backgroundColor;
  final Color iconColor;

  const _BreakLoopHeaderBadge({
    required this.icon,
    required this.backgroundColor,
    required this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: backgroundColor, shape: BoxShape.circle),
      child: Icon(icon, color: iconColor, size: 24),
    );
  }
}

class _BreakLoopBurnItCard extends StatelessWidget {
  const _BreakLoopBurnItCard();

  @override
  Widget build(BuildContext context) {
    const cardColor = Color(0xFF6E3824);
    const accentColor = Color(0xFFFF8A1D);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ScreenBurnPit()),
        ),
        borderRadius: BorderRadius.circular(28),
        child: Ink(
          height: 132,
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: cardColor.withOpacity(0.22),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Stack(
            children: [
              Positioned(
                right: 18,
                bottom: -6,
                child: Opacity(
                  opacity: 0.16,
                  child: Icon(
                    Icons.local_fire_department_outlined,
                    size: 92,
                    color: Colors.white,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 20,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: accentColor.withOpacity(0.14),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.local_fire_department_outlined,
                        color: accentColor,
                        size: 31,
                      ),
                    ),
                    const SizedBox(width: 18),
                    const Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Burn It',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            'Type it out and burn it',
                            style: TextStyle(
                              color: Color(0xFFF6D7C4),
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: accentColor,
                      size: 34,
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

// --- SCREEN: GATE ---
class GateScreen extends StatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;
  const GateScreen({super.key, required this.onNext, required this.onBack});

  @override
  State<GateScreen> createState() => _GateScreenState();
}

class _GateScreenState extends State<GateScreen> {
  bool _isSidebarVisible = true;
  final List<Map<String, dynamic>> items = [
    {'id': 'calm', 'pos': true},
    {'id': 'growth', 'pos': true},
    {'id': 'ideas', 'pos': true},
    {'id': 'focus', 'pos': true},
    {'id': 'stress', 'pos': false},
    {'id': 'toxic', 'pos': false},
    {'id': 'pressure', 'pos': false},
    {'id': 'burnout', 'pos': false},
  ];

  void _toggle(String id) {
    setState(() {
      if (AppState.gateElements.contains(id)) {
        AppState.gateElements.remove(id);
      } else if (AppState.gateElements.length < 8) {
        AppState.gateElements.add(id);
      }
    });
  }

  void _toggleSidebar() {
    setState(() {
      _isSidebarVisible = !_isSidebarVisible;
    });
  }

  void _handleSidebarDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -100 && _isSidebarVisible) {
      setState(() {
        _isSidebarVisible = false;
      });
    } else if (velocity > 100 && !_isSidebarVisible) {
      setState(() {
        _isSidebarVisible = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 16,
              left: 16,
              right: 16,
              bottom: 16,
            ),
            color: Colors.white,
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
                    'Reset Space',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ),
                const SizedBox(width: 48), // balance
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                // Desk Background
                Positioned.fill(
                  child: Opacity(
                    opacity: 0.4,
                    child: CustomPaint(painter: DeskBackgroundPainter()),
                  ),
                ),
                // Instructions
                const Positioned(
                  top: 32,
                  left: 32,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Map your\nsurroundings',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'ADD ELEMENTS TO THE BOARD',
                        style: TextStyle(
                          color: Color(0xFF94A3B8),
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                          letterSpacing: 1,
                        ),
                      ),
                    ],
                  ),
                ),
                // Dropped Elements
                ...AppState.gateElements.asMap().entries.map((entry) {
                  final id = entry.value;
                  return AnimatedPositioned(
                    duration: const Duration(milliseconds: 500),
                    curve: Curves.easeOutBack,
                    left: 40.0 + (entry.key * 45) % 180,
                    top: 150.0 + (entry.key * 35) % 300,
                    child: SizedBox(
                      width: 60,
                      height: 60,
                      child: CustomPaint(painter: GateIconPainter(id)),
                    ),
                  );
                }),
                // Sidebar Selection
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  right: _isSidebarVisible ? 0 : -80,
                  top: 40,
                  bottom: 40,
                  child: Container(
                    width: 80,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.7),
                      border: const Border(
                        left: BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                    ),
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 8,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final item = items[i];
                        final isSelected = AppState.gateElements.contains(
                          item['id'],
                        );
                        return GestureDetector(
                          onTap: () => _toggle(item['id']),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.only(bottom: 12),
                            height: 64,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? (item['pos']
                                        ? const Color(0xFFF0FDF4)
                                        : const Color(0xFFFFF7ED))
                                  : Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: isSelected
                                    ? (item['pos']
                                          ? Colors.green
                                          : Colors.orange)
                                    : Colors.transparent,
                                width: 2,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black12,
                                  blurRadius: 4,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Center(
                              child: SizedBox(
                                width: 32,
                                height: 32,
                                child: CustomPaint(
                                  painter: GateIconPainter(item['id']),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  right: _isSidebarVisible ? 92 : 12,
                  top: 48,
                  child: GestureDetector(
                    onTap: _toggleSidebar,
                    onHorizontalDragEnd: _handleSidebarDragEnd,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black26,
                            blurRadius: 8,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Icon(
                          _isSidebarVisible
                              ? Icons.chevron_right
                              : Icons.chevron_left,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(24.0),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFF1F5F9))),
            ),
            child: ElevatedButton(
              onPressed: AppState.gateElements.length >= 2
                  ? widget.onNext
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _breakTheLoopCtaColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                minimumSize: const Size(double.infinity, 64),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                elevation: 0,
              ),
              child: const Text(
                'Confirm Space',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- SCREEN: TUNER ---
class TunerScreen extends StatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;
  const TunerScreen({super.key, required this.onNext, required this.onBack});

  @override
  State<TunerScreen> createState() => _TunerScreenState();
}

class _TunerScreenState extends State<TunerScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _playTuneStateEntryFeedback();
    });
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  Future<void> _playTuneStateEntryFeedback() async {
    await HapticFeedback.selectionClick();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await HapticFeedback.mediumImpact();
  }

  void _handleSetBaselineTap() {
    unawaited(HapticFeedback.mediumImpact());
    widget.onNext();
  }

  @override
  Widget build(BuildContext context) {
    int hz = (174 + (AppState.turbulence * 3) + (AppState.intensity * 2))
        .round();

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 16,
              left: 16,
              right: 16,
              bottom: 8,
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
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(40),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 40,
                      offset: Offset(0, 20),
                    ),
                  ],
                  border: Border.all(color: const Color(0xFFF1F5F9)),
                ),
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Color(0xFF14AE5C),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'LIVE OUTPUT',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                          ],
                        ),
                        Container(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '$hz Hz',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w300,
                                  color: Color(0xFFF97316),
                                ),
                              ),
                              const Text(
                                'CALIBRATING',
                                style: TextStyle(
                                  fontSize: 8,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    // Waveform Scope
                    Container(
                      height: 160,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0xFFF1F5F9)),
                      ),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: AnimatedBuilder(
                              animation: _waveController,
                              builder: (context, child) {
                                return CustomPaint(
                                  painter: WavePainter(
                                    _waveController.value,
                                    AppState.intensity,
                                    AppState.turbulence,
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 40),
                    // Dials
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        DialWidget(
                          label: 'TURBULENCE',
                          value: AppState.turbulence,
                          onChanged: (v) =>
                              setState(() => AppState.turbulence = v),
                        ),
                        DialWidget(
                          label: 'INTENSITY',
                          value: AppState.intensity,
                          onChanged: (v) =>
                              setState(() => AppState.intensity = v),
                        ),
                      ],
                    ),
                    const Spacer(),
                    // Baseline Button
                    GestureDetector(
                      onTap: _handleSetBaselineTap,
                      child: Column(
                        children: [
                          Container(
                            width: 90,
                            height: 90,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  _breakTheLoopCtaColor,
                                  _breakTheLoopCtaColor,
                                ],
                              ),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _breakTheLoopCtaColor,
                                width: 3,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: _breakTheLoopCtaColor.withOpacity(0.5),
                                  blurRadius: 20,
                                  offset: const Offset(0, 5),
                                ),
                              ],
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.power_settings_new,
                                color: Colors.white,
                                size: 40,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'SET BASELINE',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: _breakTheLoopCtaColor,
                              letterSpacing: 2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DialWidget extends StatefulWidget {
  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  const DialWidget({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  State<DialWidget> createState() => _DialWidgetState();
}

class _DialWidgetState extends State<DialWidget> {
  static const double _hapticStepSize = 5.0;
  static const Duration _minimumTickGap = Duration(milliseconds: 50);
  int? _lastHapticStep;
  DateTime? _lastTickAt;

  @override
  void initState() {
    super.initState();
    _lastHapticStep = _toHapticStep(widget.value);
  }

  @override
  void didUpdateWidget(covariant DialWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _lastHapticStep = _toHapticStep(widget.value);
  }

  int _toHapticStep(double value) {
    final maxStep = (100 / _hapticStepSize).floor();
    return (value / _hapticStepSize).floor().clamp(0, maxStep) as int;
  }

  void _triggerDialTickFeedback() {
    final now = DateTime.now();
    if (_lastTickAt != null && now.difference(_lastTickAt!) < _minimumTickGap) {
      return;
    }

    _lastTickAt = now;
    unawaited(HapticFeedback.selectionClick());
  }

  void _handleDialPanUpdate(DragUpdateDetails details) {
    final renderObject = context.findRenderObject();
    if (renderObject is! RenderBox) return;

    final center = renderObject.size.center(Offset.zero);
    final pos = details.localPosition;
    final angle = math.atan2(pos.dy - center.dy, pos.dx - center.dx);
    final degrees = (angle * 180 / math.pi + 90 + 360) % 360;
    final nextValue = (degrees / 3.6).clamp(0.0, 100.0) as double;

    final nextStep = _toHapticStep(nextValue);
    if (_lastHapticStep != nextStep) {
      _triggerDialTickFeedback();
      _lastHapticStep = nextStep;
    }

    widget.onChanged(nextValue);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        GestureDetector(
          onPanStart: (_) {
            _lastHapticStep = _toHapticStep(widget.value);
            _lastTickAt = null;
          },
          onPanUpdate: _handleDialPanUpdate,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(112, 112),
                painter: DialTicksPainter(widget.value),
              ),
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF1E293B), Color(0xFF020617)],
                  ),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF334155)),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black45,
                      blurRadius: 10,
                      offset: Offset(0, 5),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    Transform.rotate(
                      angle: (widget.value * 3.6) * math.pi / 180,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Container(
                          margin: const EdgeInsets.only(top: 8),
                          width: 4,
                          height: 12,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF97316),
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0xCCF97316),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Center(
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.3),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(
                            '${widget.value.round()}%',
                            style: TextStyle(
                              color: Color(0xFFF97316),
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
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

// --- SCREEN: L1 EMOTIONS ---
class L1EmotionScreen extends StatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;
  const L1EmotionScreen({
    super.key,
    required this.onNext,
    required this.onBack,
  });

  @override
  State<L1EmotionScreen> createState() => _L1EmotionScreenState();
}

class _L1EmotionScreenState extends State<L1EmotionScreen> {
  final emotions = [
    {'id': 'Anxiety', 'icon': '😟', 'color': const Color(0xFF3B82F6)},
    {'id': 'Burnout', 'icon': '🔥', 'color': const Color(0xFFF97316)},
    {'id': 'Shame', 'icon': '🫣', 'color': const Color(0xFFEC4899)},
    {'id': 'Helplessness', 'icon': '⛓️', 'color': const Color(0xFF64748B)},
    {'id': 'Frustration', 'icon': '💻', 'color': const Color(0xFFF59E0B)},
    {'id': 'Fear', 'icon': '👻', 'color': const Color(0xFFEF4444)},
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 16,
              left: 16,
              right: 16,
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
                    'Reset',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24.0, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Emotions are\nreally heavy',
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                    height: 1.1,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'Which emotion is most dominant right now?',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                childAspectRatio: 0.9,
              ),
              itemCount: emotions.length,
              itemBuilder: (context, i) {
                final emo = emotions[i];
                final isSelected = AppState.selectedEmotion == emo['id'];
                return GestureDetector(
                  onTap: () => setState(() {
                    AppState.selectedEmotion = emo['id'] as String;
                    AppState.selectedEmotionColor = emo['color'] as Color;
                  }),
                  child: Container(
                    decoration: BoxDecoration(
                      color: emo['color'] as Color,
                      borderRadius: BorderRadius.circular(32),
                      border: isSelected
                          ? Border.all(color: const Color(0xFF0F172A), width: 4)
                          : null,
                    ),
                    child: Stack(
                      children: [
                        Positioned(
                          right: -10,
                          bottom: -10,
                          child: Opacity(
                            opacity: 0.1,
                            child: Text(
                              emo['icon'] as String,
                              style: const TextStyle(fontSize: 80),
                            ),
                          ),
                        ),
                        Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                emo['id'] as String,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 18,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                emo['icon'] as String,
                                style: const TextStyle(fontSize: 48),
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
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: ElevatedButton(
              onPressed: AppState.selectedEmotion != null
                  ? widget.onNext
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _breakTheLoopCtaColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                minimumSize: const Size(double.infinity, 64),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                elevation: 0,
              ),
              child: const Text(
                'Continue',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- SCREEN: L2 THOUGHTS ---
class L2ThoughtScreen extends StatefulWidget {
  final VoidCallback onNext;
  final VoidCallback onBack;
  const L2ThoughtScreen({
    super.key,
    required this.onNext,
    required this.onBack,
  });

  @override
  State<L2ThoughtScreen> createState() => _L2ThoughtScreenState();
}

class _L2ThoughtScreenState extends State<L2ThoughtScreen> {
  final List<_ThoughtOption> _thoughts = [];
  bool _loading = true;
  String? _error;

  static const _cardColors = [
    Color(0xFFF59E0B),
    Color(0xFF64748B),
    Color(0xFFF97316),
    Color(0xFF3B82F6),
    Color(0xFFEF4444),
    Color(0xFFEC4899),
  ];

  static const _cardIcons = [
    FontAwesomeIcons.wrench,
    FontAwesomeIcons.weightHanging,
    FontAwesomeIcons.chartLine,
    FontAwesomeIcons.rotate,
    FontAwesomeIcons.anchor,
    FontAwesomeIcons.arrowsSplitUpAndLeft,
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_loadThoughts());
  }

  Future<void> _loadThoughts() async {
    if (_thoughts.isEmpty && !ThoughtsService.hasMemoryCachedMap) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      // 1. Fast path: try cached/bulk ThoughtMap
      try {
        final map = await ThoughtsService.getMap();
        final wantedContext = _normalize(AppState.context);
        ThoughtMapCategory? mapCategory;
        for (final c in map.categories) {
          if (_normalize(c.slug) == wantedContext) {
            mapCategory = c;
            break;
          }
        }

        if (mapCategory != null) {
          final selectedEmotion = AppState.selectedEmotion;
          ThoughtMapSignal? mapSignal;
          if (selectedEmotion != null && selectedEmotion.trim().isNotEmpty) {
            final wantedEmotion = _normalize(selectedEmotion);
            for (final s in mapCategory.signals) {
              if (_normalize(s.slug) == wantedEmotion ||
                  _normalize(s.name) == wantedEmotion) {
                mapSignal = s;
                break;
              }
            }
          } else if (mapCategory.signals.isNotEmpty) {
            mapSignal = mapCategory.signals.first;
          }

          final thoughts = mapSignal?.thoughts ??
              mapCategory.signals.expand((s) => s.thoughts).toList();

          if (thoughts.isNotEmpty) {
            final options = <_ThoughtOption>[];
            for (var i = 0; i < thoughts.length; i++) {
              final thought = thoughts[i];
              final text = _cardText(thought);
              if (text.isEmpty) continue;
              options.add(
                _ThoughtOption(
                  text: text,
                  color: _cardColors[i % _cardColors.length],
                  icon: _cardIcons[i % _cardIcons.length],
                  battleCopy: ThoughtBattleCopy(
                    ground: thought.ground,
                    reframe: thought.reframe,
                    release: thought.release,
                    takeAction: thought.takeAction,
                    lottieUrl: thought.lottieUrl,
                  ),
                ),
              );
            }

            if (options.isNotEmpty) {
              if (!mounted) return;
              setState(() {
                _thoughts
                  ..clear()
                  ..addAll(options);
                AppState.selectedThoughts = [];
                AppState.selectedThoughtBattleCopies = {};
                _loading = false;
              });
              return;
            }
          }
        }
      } catch (_) {
        // Fall back to individual endpoints
      }

      final categories = await ThoughtsService.getCategories();
      final category = _pickCategory(categories);
      if (category == null) {
        throw Exception(
          'No thought category configured for ${AppState.context}.',
        );
      }

      ThoughtSignal? signal;
      final selectedEmotion = AppState.selectedEmotion;
      if (selectedEmotion != null && selectedEmotion.trim().isNotEmpty) {
        final signals = await ThoughtsService.getSignals(l0Id: category.id);
        signal = _pickSignal(signals, selectedEmotion);
        if (signal == null) {
          throw Exception('No thought signal configured for $selectedEmotion.');
        }
      }

      final apiThoughts = await ThoughtsService.listThoughts(
        l0Id: category.id,
        l1Id: signal?.id,
      );
      AppState.selectedThoughtColor =
          _parseHexColor(signal?.themeColor) ?? AppState.selectedThoughtColor;
      if (apiThoughts.isEmpty) {
        throw Exception('No thoughts available for this selection.');
      }

      final options = <_ThoughtOption>[];
      for (var i = 0; i < apiThoughts.length; i++) {
        final thought = apiThoughts[i];
        final text = _cardText(thought);
        if (text.isEmpty) continue;
        options.add(
          _ThoughtOption(
            text: text,
            color: _cardColors[i % _cardColors.length],
            icon: _cardIcons[i % _cardIcons.length],
            battleCopy: ThoughtBattleCopy(
              ground: thought.ground,
              reframe: thought.reframe,
              release: thought.release,
              takeAction: thought.takeAction,
              lottieUrl: thought.lottieUrl,
            ),
          ),
        );
      }
      if (options.isEmpty) {
        throw Exception('Thought API returned empty thought text.');
      }

      if (!mounted) return;
      setState(() {
        _thoughts
          ..clear()
          ..addAll(options);
        AppState.selectedThoughts = [];
        AppState.selectedThoughtBattleCopies = {};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _thoughts.clear();
        AppState.selectedThoughts = [];
        AppState.selectedThoughtBattleCopies = {};
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  ThoughtCategory? _pickCategory(List<ThoughtCategory> categories) {
    final wanted = _normalize(AppState.context);
    for (final category in categories) {
      if (_normalize(category.slug) == wanted) return category;
    }
    for (final category in categories) {
      if (_normalize(category.name) == wanted) return category;
    }
    return null;
  }

  ThoughtSignal? _pickSignal(List<ThoughtSignal> signals, String emotion) {
    final wanted = _normalize(emotion);
    for (final signal in signals) {
      final slug = _normalize(signal.slug);
      final name = _normalize(signal.name);
      if (slug == wanted || name == wanted) return signal;
      if (slug.contains(wanted) || wanted.contains(slug)) return signal;
      if (name.contains(wanted) || wanted.contains(name)) return signal;
    }
    return null;
  }

  String _normalize(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  Color? _parseHexColor(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    var value = hex.trim();
    if (value.startsWith('#')) value = value.substring(1);
    if (value.length == 3) {
      value = value.split('').map((c) => '$c$c').join();
    }
    if (value.length == 6) value = 'FF$value';
    if (value.length != 8) return null;
    final parsed = int.tryParse(value, radix: 16);
    return parsed == null ? null : Color(parsed);
  }

  String _cardText(Thought thought) {
    final title = thought.title.trim();
    if (title.isNotEmpty) return title;
    return thought.ground.trim();
  }

  void _toggle(_ThoughtOption thought) {
    setState(() {
      if (AppState.selectedThoughts.contains(thought.text)) {
        AppState.selectedThoughts.remove(thought.text);
        AppState.selectedThoughtBattleCopies.remove(thought.text);
      } else {
        AppState.selectedThoughts.clear();
        AppState.selectedThoughtBattleCopies.clear();
        AppState.selectedThoughts.add(thought.text);
        AppState.selectedThoughtBattleCopies[thought.text] = thought.battleCopy;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 16,
              left: 16,
              right: 16,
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
                    'Reset',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The Repeating Loop',
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Select 1 thought feeding your state.',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _buildThoughtGrid()),
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: ElevatedButton(
              onPressed: AppState.selectedThoughts.length == 1
                  ? widget.onNext
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _breakTheLoopCtaColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                minimumSize: const Size(double.infinity, 64),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                elevation: 0,
              ),
              child: Text(
                AppState.selectedThoughts.length == 1
                    ? 'Continue'
                    : 'Select 1 thought',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThoughtGrid() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: _breakTheLoopCtaColor),
      );
    }

    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                size: 36,
                color: Colors.black45,
              ),
              const SizedBox(height: 12),
              Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 14),
              ),
              const SizedBox(height: 16),
              TextButton.icon(
                onPressed: _loadThoughts,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        childAspectRatio: 1,
      ),
      itemCount: _thoughts.length,
      itemBuilder: (context, i) {
        final t = _thoughts[i];
        final isSelected = AppState.selectedThoughts.contains(t.text);
        return GestureDetector(
          onTap: () => _toggle(t),
          child: Container(
            decoration: BoxDecoration(
              color: t.color,
              borderRadius: BorderRadius.circular(32),
              border: isSelected
                  ? Border.all(color: const Color(0xFF0F172A), width: 4)
                  : null,
            ),
            padding: const EdgeInsets.all(16),
            child: Stack(
              children: [
                if (isSelected)
                  const Positioned(
                    top: 0,
                    left: 0,
                    child: CircleAvatar(
                      radius: 10,
                      backgroundColor: Colors.white,
                      child: Icon(Icons.check, size: 12, color: Colors.black),
                    ),
                  ),
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FaIcon(
                        t.icon,
                        size: 28,
                        color: Colors.white.withOpacity(0.9),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        t.text,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          height: 1.2,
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
    );
  }
}

class _ThoughtOption {
  final String text;
  final Color color;
  final FaIconData icon;
  final ThoughtBattleCopy battleCopy;

  const _ThoughtOption({
    required this.text,
    required this.color,
    required this.icon,
    required this.battleCopy,
  });
}

// --- SCREEN: BREATHE ---
class BreatheScreen extends StatefulWidget {
  final VoidCallback onNext;
  const BreatheScreen({super.key, required this.onNext});

  @override
  State<BreatheScreen> createState() => _BreatheScreenState();
}

class _BreatheScreenState extends State<BreatheScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;
  late Animation<double> _opacityAnimation;
  int _counter = 4;
  String _label = "Inhale";
  int _round = 1;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    _scaleAnimation = Tween<double>(
      begin: 0.9,
      end: 1.25,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
    _opacityAnimation = Tween<double>(
      begin: 0.6,
      end: 0.9,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
    _startCycle();
  }

  void _startCycle() {
    if (_round > 3) {
      if (mounted)
        setState(() {
          _label = "Mind Tuned";
          _counter = 0;
        });
      return;
    }
    _label = "Inhale";
    _counter = 4;
    _controller.forward();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() {
        _counter--;
        if (_counter <= 0) {
          t.cancel();
          _label = "Exhale";
          _counter = 6;
          _controller.reverse();
          _timer = Timer.periodic(const Duration(seconds: 1), (t2) {
            if (!mounted) return;
            setState(() {
              _counter--;
              if (_counter <= 0) {
                t2.cancel();
                _round++;
                _startCycle();
              }
            });
          });
        }
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        children: [
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 16.0, top: 16.0),
                child: TextButton(
                  onPressed: widget.onNext,
                  child: const Text(
                    'Skip',
                    style: TextStyle(
                      color: Color(0xFF94A3B8),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'Clear your mind',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text(
            'Sync with the expanding rhythm.',
            style: TextStyle(
              color: Color(0xFF64748B),
              fontWeight: FontWeight.w500,
            ),
          ),
          const Spacer(),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              return Transform.scale(
                scale: _scaleAnimation.value,
                child: Opacity(
                  opacity: _opacityAnimation.value,
                  child: Container(
                    width: 240,
                    height: 240,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                        colors: [Color(0xFF34D399), Color(0xFF3B82F6)],
                      ),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.blueAccent,
                          blurRadius: 40,
                          spreadRadius: 10,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        _counter > 0 ? '$_counter' : '✓',
                        style: const TextStyle(
                          fontSize: 72,
                          color: Colors.white,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 80),
          Text(
            _label.toUpperCase(),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              letterSpacing: 4,
              color: Color(0xFF94A3B8),
            ),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: ElevatedButton(
              onPressed: _round > 3 ? widget.onNext : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _breakTheLoopCtaColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                minimumSize: const Size(double.infinity, 64),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                elevation: 0,
              ),
              child: const Text(
                'Proceed',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class BattleHubFlowScreen extends StatefulWidget {
  final List<String> selectedThoughts;

  const BattleHubFlowScreen({super.key, required this.selectedThoughts});

  @override
  State<BattleHubFlowScreen> createState() => _BattleHubFlowScreenState();
}

class _BattleHubFlowScreenState extends State<BattleHubFlowScreen> {
  bool _sessionCompleted = false;
  late final String _battleSessionKey;

  @override
  void initState() {
    super.initState();
    AppState.selectedThoughts = List<String>.from(widget.selectedThoughts);
    _battleSessionKey = _buildBattleSessionKey(widget.selectedThoughts);
    AppState.defeatedGhosts = [];
    unawaited(_loadDefeatedGhosts());
  }

  String _buildBattleSessionKey(List<String> thoughts) {
    final sortedThoughts = List<String>.from(thoughts)..sort();
    return [
      'break_the_loop_defeated_ghosts',
      AppState.context,
      AppState.selectedEmotion ?? '',
      ...sortedThoughts,
    ].join('|');
  }

  Future<void> _loadDefeatedGhosts() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_battleSessionKey) ?? const <String>[];
    final selected = AppState.selectedThoughts.toSet();
    if (!mounted) return;
    setState(() {
      AppState.defeatedGhosts = saved
          .where((thought) => selected.contains(thought))
          .toList(growable: true);
    });
  }

  Future<void> _saveDefeatedGhosts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_battleSessionKey, AppState.defeatedGhosts);
  }

  Future<void> _openBattleArena(String thought) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: const Color(0xFF00112C),
          body: BattleArenaScreen(
            thought: thought,
            onFinish: () {
              if (!AppState.defeatedGhosts.contains(thought)) {
                AppState.defeatedGhosts.add(thought);
                unawaited(_saveDefeatedGhosts());
              }
              Navigator.of(context).pop();
            },
          ),
        ),
      ),
    );

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openVictory() async {
    if (_sessionCompleted) return;
    setState(() {
      _sessionCompleted = true;
    });
    unawaited(_saveBreakTheLoopSession());
    if (!mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (context) => const GreenSplashScreen()));
    if (mounted) {
      setState(() {
        _sessionCompleted = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: BattleHubScreen(
        onEnterArena: _openBattleArena,
        onVictory: () => unawaited(_openVictory()),
      ),
    );
  }
}

Future<void> _saveBreakTheLoopSession() async {
  if (AppState.selectedThoughts.isEmpty) return;

  try {
    await GardenStatsService.plantTree(
      context: AppState.context,
      emotion: AppState.selectedEmotion ?? AppState.context,
      thoughts: AppState.selectedThoughts,
    );
  } catch (_) {
    // Saving stats should not block the user from completing the reset flow.
  }
}

// --- SCREEN: BATTLE HUB ---
class BattleHubScreen extends StatelessWidget {
  final Function(String) onEnterArena;
  final VoidCallback onVictory;
  const BattleHubScreen({
    super.key,
    required this.onEnterArena,
    required this.onVictory,
  });

  @override
  Widget build(BuildContext context) {
    final allDone =
        AppState.defeatedGhosts.length == AppState.selectedThoughts.length;
    const backgroundColor = Color(0xFFF8FAFC);
    final accent = AppState.selectedThoughtColor ?? const Color(0xFF1E293B);
    final title = AppState.selectedEmotion?.isNotEmpty == true
        ? AppState.selectedEmotion!
        : '';

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          const SizedBox(height: 12),
          ResetStepProgressHeader(
            currentStep: 3,
            totalSteps: 5,
            title: 'Slash Patterns',
            onBack: () => Navigator.pop(context),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: AppState.selectedThoughts.length,
              itemBuilder: (context, i) {
                final t = AppState.selectedThoughts[i];
                final isDone = AppState.defeatedGhosts.contains(t);
                return GestureDetector(
                  onTap: isDone ? null : () => onEnterArena(t),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: isDone ? const Color(0xFFF8FAFC) : Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      boxShadow: isDone
                          ? null
                          : const [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 4,
                                offset: Offset(0, 2),
                              ),
                            ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: isDone
                                ? const Color(0xFFE2E8F0)
                                : accent.withOpacity(0.14),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: FaIcon(
                              FontAwesomeIcons.ghost,
                              color: isDone ? const Color(0xFF94A3B8) : accent,
                              size: 28,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '"$t"',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: isDone
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF1E293B),
                                  decoration: isDone
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                isDone ? 'Completed' : 'PENDING',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1,
                                  color: isDone
                                      ? _breakTheLoopCtaColor
                                      : accent,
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
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: ElevatedButton(
              onPressed: allDone ? onVictory : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _breakTheLoopCtaColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                minimumSize: const Size(double.infinity, 64),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                elevation: 0,
              ),
              child: const Text(
                'Complete Session',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- SCREEN: BATTLE ARENA ---
class BattleArenaScreen extends StatefulWidget {
  final String thought;
  final VoidCallback onFinish;
  const BattleArenaScreen({
    super.key,
    required this.thought,
    required this.onFinish,
  });

  @override
  State<BattleArenaScreen> createState() => _BattleArenaScreenState();
}

class _BattleArenaScreenState extends State<BattleArenaScreen>
    with TickerProviderStateMixin {
  int _slashes = 0;
  final List<double> _slashAngles = [-35, -7, 21];
  final Set<int> _visibleSlashLines = {};

  late AnimationController _chaosController;
  late AnimationController _swingController;

  @override
  void initState() {
    super.initState();
    _chaosController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();
    _swingController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
  }

  @override
  void dispose() {
    _chaosController.dispose();
    _swingController.dispose();
    super.dispose();
  }

  void _slash() {
    if (_slashes >= 3) return;

    // Light feedback instantly on tap when the swing begins
    HapticFeedback.lightImpact();
    SystemSound.play(SystemSoundType.click);

    final slashIndex = _slashes;

    // Show the slash line and increment counter
    setState(() {
      _slashes++;
      _visibleSlashLines.add(slashIndex);
    });
    _swingController.forward(from: 0.0);

    // Heavy impact haptics delayed to align with the sword hitting the ghost (~100ms)
    Future.delayed(const Duration(milliseconds: 100), () {
      HapticFeedback.heavyImpact();
      unawaited(_playShortDeviceVibration(durationMs: 40));
    });

    // Extra haptic burst for a more satisfying multi-hit feel
    Future.delayed(const Duration(milliseconds: 200), () {
      HapticFeedback.mediumImpact();
    });

    // Third vibration pulse to complete the impact sequence
    Future.delayed(const Duration(milliseconds: 350), () {
      unawaited(_playShortDeviceVibration(durationMs: 25));
    });

    // Fade out the slash line after it flashes briefly
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted) {
        setState(() => _visibleSlashLines.remove(slashIndex));
      }
    });
  }

  String _battleTextForSlash(int slash) {
    final apiText = AppState.selectedThoughtBattleCopies[widget.thought]
        ?.textForSlash(slash);
    if (apiText != null && apiText.isNotEmpty) return apiText;

    return 'Response unavailable';
  }

  @override
  Widget build(BuildContext context) {
    final displayText = _slashes == 0
        ? widget.thought
        : _battleTextForSlash(_slashes);
    final displayTitle = switch (_slashes) {
      0 => 'The Narrative',
      1 => 'Grounding',
      2 => 'Reframe',
      _ => 'Release',
    };
    final isResponseStep = _slashes > 0;

    return SafeArea(
      top: false,
      child: Container(
        color: const Color(0xFF00112C),
        child: Column(
          children: [
            SafeArea(
              child: ResetStepProgressHeader(
                currentStep: _slashes < 2 ? 3 : (_slashes == 2 ? 4 : 5),
                totalSteps: 5,
                title: _slashes < 2
                    ? 'Slash Patterns'
                    : (_slashes == 2 ? 'Reframe Thought' : 'Take Action'),
                isDark: true,
                onBack: () => Navigator.pop(context),
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(minHeight: 96),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        boxShadow: const [
                          BoxShadow(
                            color: Colors.black12,
                            blurRadius: 8,
                            offset: Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              displayTitle,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.8,
                                color: Color(0xFFF97316),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _slashes == 0 ? '"$displayText"' : displayText,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 16,
                                height: 1.25,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: GestureDetector(
                          onTap: _slash,
                          child: SizedBox(
                            width: 220,
                            height: 220,
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.center,
                              children: [
                                // Animated Chaos Ghost Pieces
                                AnimatedBuilder(
                                  animation: _chaosController,
                                  builder: (context, child) {
                                    final t = _chaosController.value;
                                    double dx = 0, dy = 0, angle = 0;
                                    if (t < 0.25) {
                                      dx = 8 * t * 4;
                                      dy = -5 * t * 4;
                                      angle = 3 * t * 4;
                                    } else if (t < 0.5) {
                                      dx = 8 - 14 * (t - 0.25) * 4;
                                      dy = -5 + 13 * (t - 0.25) * 4;
                                      angle = 3 - 6 * (t - 0.25) * 4;
                                    } else if (t < 0.75) {
                                      dx = -6 + 10 * (t - 0.5) * 4;
                                      dy = 8 - 4 * (t - 0.5) * 4;
                                      angle = -3 + 5 * (t - 0.5) * 4;
                                    } else {
                                      dx = 4 - 4 * (t - 0.75) * 4;
                                      dy = 4 - 4 * (t - 0.75) * 4;
                                      angle = 2 - 2 * (t - 0.75) * 4;
                                    }

                                    return Transform.translate(
                                      offset: Offset(dx, dy),
                                      child: Transform.rotate(
                                        angle: angle * math.pi / 180,
                                        child: Stack(
                                          children: [
                                            _buildGhostPiece(
                                              GhostClipperTop(),
                                              _slashes >= 1
                                                  ? const Offset(-40, -50)
                                                  : Offset.zero,
                                              _slashes >= 1 ? -25 : 0,
                                            ),
                                            _buildGhostPiece(
                                              GhostClipperMiddle(),
                                              _slashes >= 2
                                                  ? const Offset(60, 20)
                                                  : Offset.zero,
                                              _slashes >= 2 ? 35 : 0,
                                            ),
                                            _buildGhostPiece(
                                              GhostClipperBottom(),
                                              _slashes >= 3
                                                  ? const Offset(-20, 70)
                                                  : Offset.zero,
                                              _slashes >= 3 ? -15 : 0,
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),

                                // Slash Lines (flash then fade out)
                                ...List.generate(
                                  _slashes,
                                  (i) => Positioned(
                                    child: AnimatedOpacity(
                                      duration: const Duration(
                                        milliseconds: 400,
                                      ),
                                      opacity: _visibleSlashLines.contains(i)
                                          ? 1.0
                                          : 0.0,
                                      child: Transform.rotate(
                                        angle: _slashAngles[i] * math.pi / 180,
                                        child: Container(
                                          width: 280,
                                          height: 2,
                                          decoration: BoxDecoration(
                                            gradient: const LinearGradient(
                                              colors: [
                                                Colors.transparent,
                                                Colors.white,
                                                Color(0xFFF97316),
                                                Colors.white,
                                                Colors.transparent,
                                              ],
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              2,
                                            ),
                                            boxShadow: const [
                                              BoxShadow(
                                                color: Color(0xFFEA580C),
                                                blurRadius: 8,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),

                                // Hovering/Swinging Sword
                                if (_slashes < 3)
                                  AnimatedBuilder(
                                    animation: Listenable.merge([
                                      _chaosController,
                                      _swingController,
                                    ]),
                                    builder: (context, child) {
                                      // Swing logic
                                      if (_swingController.isAnimating ||
                                          _swingController.value > 0) {
                                        final st = _swingController.value;
                                        double sdx,
                                            sdy,
                                            srot,
                                            sscale,
                                            sopacity = 1.0;
                                        if (st < 0.4) {
                                          double pt = st / 0.4;
                                          sdx = 60 + (-40 - 60) * pt;
                                          sdy = -70 + (30 - -70) * pt;
                                          srot = 45 + (-60 - 45) * pt;
                                          sscale = 1.2 + (1.4 - 1.2) * pt;
                                        } else {
                                          double pt = (st - 0.4) / 0.6;
                                          sdx = -40 + (-100 - -40) * pt;
                                          sdy = 30 + (100 - 30) * pt;
                                          srot = -60 + (-130 - -60) * pt;
                                          sscale = 1.4 + (1.0 - 1.4) * pt;
                                          sopacity = 1.0 - pt;
                                        }
                                        return Positioned(
                                          child: Opacity(
                                            opacity: sopacity,
                                            child: Transform.translate(
                                              offset: Offset(sdx, sdy),
                                              child: Transform.scale(
                                                scale: sscale,
                                                child: Transform.rotate(
                                                  angle: srot * math.pi / 180,
                                                  child: const CustomSword(),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }

                                      // Idle float logic
                                      final t = _chaosController.value;
                                      double hoverDy =
                                          math.sin(t * math.pi * 2) * 10;
                                      double hoverRot =
                                          math.sin(t * math.pi * 2) * 5;
                                      return Positioned(
                                        child: Transform.translate(
                                          offset: Offset(60, -60 + hoverDy),
                                          child: Transform.scale(
                                            scale: 1.2,
                                            child: Transform.rotate(
                                              angle:
                                                  (45 + hoverRot) *
                                                  math.pi /
                                                  180,
                                              child: const CustomSword(),
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_slashes < 3)
                      const Text(
                        'TAP GHOST TO SLASH',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 3,
                          color: Color(0xFFF97316),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: ElevatedButton(
                onPressed: _slashes >= 3 ? widget.onFinish : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _breakTheLoopCtaColor,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFCBD5E1),
                  minimumSize: const Size(double.infinity, 64),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(24),
                  ),
                  elevation: 0,
                ),
                child: const Text(
                  'Defeated',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGhostPiece(
    CustomClipper<Path> clipper,
    Offset targetOffset,
    double targetRotation,
  ) {
    final ghostColor =
        AppState.selectedEmotionColor ??
        AppState.selectedThoughtColor ??
        const Color(0xFFF97316);
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeOutBack,
      left: 0,
      top: 0,
      right: 0,
      bottom: 0,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        curve: Curves.easeOutBack,
        transform: Matrix4.identity()
          ..translate(targetOffset.dx, targetOffset.dy)
          ..rotateZ(targetRotation * math.pi / 180)
          ..scale(_slashes >= 3 ? 0.7 : 1.0),
        transformAlignment: Alignment.center,
        child: Opacity(
          opacity: _slashes >= 3 ? 0.2 : 1.0,
          child: ClipPath(
            clipper: clipper,
            child: FaIcon(
              FontAwesomeIcons.ghost,
              size: 220,
              color: ghostColor,
              shadows: [
                Shadow(
                  color: ghostColor.withOpacity(0.2),
                  blurRadius: 15,
                  offset: Offset(0, 10),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --- CUSTOM PAINTERS & CLIPPERS ---

class WavePainter extends CustomPainter {
  final double time;
  final double intensity;
  final double turbulence;
  WavePainter(this.time, this.intensity, this.turbulence);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFF97316)
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    final amp = (intensity / 100.0) * (size.height / 3);
    final noise = turbulence / 100.0;

    path.moveTo(0, size.height / 2);
    for (double x = 0; x <= size.width; x += 2) {
      double angle = (x / size.width) * math.pi * 4;
      double y = size.height / 2;
      double wave = math.sin(angle + time * math.pi * 2);
      if (noise > 0.3) wave += 0.5 * math.sin(angle * 2.1 + time * 5);
      if (noise > 0.6) wave += 0.3 * math.sin(angle * 3.7 - time * 8);
      path.lineTo(x, y + wave * amp);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class DialTicksPainter extends CustomPainter {
  final double value;
  DialTicksPainter(this.value);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < 40; i++) {
      final angle = (i * 9) * math.pi / 180;
      final isFilled = (i / 40.0) <= (value / 100.0);
      paint.color = isFilled
          ? const Color(0xFFF97316)
          : const Color(0xFF334155);

      final start = Offset(
        center.dx + 46 * math.cos(angle - math.pi / 2),
        center.dy + 46 * math.sin(angle - math.pi / 2),
      );
      final end = Offset(
        center.dx + 54 * math.cos(angle - math.pi / 2),
        center.dy + 54 * math.sin(angle - math.pi / 2),
      );
      canvas.drawLine(start, end, paint);
    }
  }

  @override
  bool shouldRepaint(DialTicksPainter old) => old.value != value;
}

class DeskBackgroundPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFCBD5E1)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    double w = size.width;
    double h = size.height;
    double scaleX = w / 400;
    double scaleY = h / 300;
    canvas.scale(scaleX, scaleY);

    final path = Path()
      ..moveTo(40, 200)
      ..lineTo(360, 200)
      ..moveTo(80, 200)
      ..lineTo(60, 280)
      ..moveTo(320, 200)
      ..lineTo(340, 280)
      ..moveTo(150, 200)
      ..lineTo(150, 280)
      ..moveTo(250, 200)
      ..lineTo(250, 280)
      ..moveTo(180, 170)
      ..lineTo(180, 200)
      ..moveTo(220, 170)
      ..lineTo(220, 200)
      ..moveTo(160, 200)
      ..lineTo(240, 200)
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(130, 80, 140, 90),
          const Radius.circular(8),
        ),
      );

    canvas.drawPath(path, paint);
    final fillPath = Path()
      ..moveTo(300, 200)
      ..quadraticBezierTo(280, 150, 320, 120)
      ..quadraticBezierTo(340, 170, 300, 200);
    canvas.drawPath(
      fillPath,
      Paint()
        ..color = const Color(0xFFF1F5F9)
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Gate Icon SVG Translation
class GateIconPainter extends CustomPainter {
  final String id;
  GateIconPainter(this.id);

  @override
  void paint(Canvas canvas, Size size) {
    double scaleX = size.width / 100;
    double scaleY = size.height / 100;
    canvas.scale(scaleX, scaleY);

    if (id == 'calm') {
      canvas.drawPath(
        Path()
          ..moveTo(50, 90)
          ..cubicTo(30, 90, 20, 60, 50, 30)
          ..cubicTo(80, 60, 70, 90, 50, 90)
          ..close(),
        Paint()..color = const Color(0xFF86EFAC),
      );
      canvas.drawPath(
        Path()
          ..moveTo(50, 90)
          ..cubicTo(30, 90, 20, 60, 50, 30)
          ..cubicTo(50, 60, 40, 90, 50, 90)
          ..close(),
        Paint()..color = const Color(0xFF22C55E),
      );
    } else if (id == 'growth') {
      canvas.drawPath(
        Path()
          ..moveTo(50, 100)
          ..lineTo(50, 40)
          ..moveTo(50, 70)
          ..quadraticBezierTo(30, 70, 30, 40)
          ..moveTo(50, 60)
          ..quadraticBezierTo(70, 60, 70, 30),
        Paint()
          ..color = const Color(0xFF16A34A)
          ..strokeWidth = 6
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawCircle(
        const Offset(30, 40),
        8,
        Paint()..color = const Color(0xFF4ADE80),
      );
      canvas.drawCircle(
        const Offset(70, 30),
        8,
        Paint()..color = const Color(0xFF4ADE80),
      );
      canvas.drawCircle(
        const Offset(50, 40),
        10,
        Paint()..color = const Color(0xFF22C55E),
      );
    } else if (id == 'ideas') {
      canvas.drawCircle(
        const Offset(50, 45),
        20,
        Paint()..color = const Color(0xFFFCD34D),
      );
      canvas.drawPath(
        Path()
          ..moveTo(40, 70)
          ..lineTo(60, 70)
          ..lineTo(55, 85)
          ..lineTo(45, 85)
          ..close(),
        Paint()..color = const Color(0xFF9CA3AF),
      );
      canvas.drawPath(
        Path()
          ..moveTo(50, 25)
          ..lineTo(50, 15)
          ..moveTo(30, 45)
          ..lineTo(20, 45)
          ..moveTo(70, 45)
          ..lineTo(80, 45),
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..strokeWidth = 4
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round,
      );
    } else if (id == 'focus') {
      canvas.drawCircle(
        const Offset(50, 50),
        25,
        Paint()
          ..color = const Color(0xFF60A5FA)
          ..strokeWidth = 6
          ..style = PaintingStyle.stroke,
      );
      canvas.drawCircle(
        const Offset(50, 50),
        10,
        Paint()..color = const Color(0xFF3B82F6),
      );
    } else if (id == 'stress') {
      canvas.drawPath(
        Path()
          ..moveTo(60, 20)
          ..lineTo(30, 55)
          ..lineTo(50, 55)
          ..lineTo(40, 90)
          ..lineTo(70, 45)
          ..lineTo(50, 45)
          ..close(),
        Paint()..color = const Color(0xFFF87171),
      );
    } else if (id == 'toxic') {
      canvas.drawCircle(
        const Offset(50, 50),
        25,
        Paint()..color = const Color(0xFFA78BFA),
      );
      canvas.drawCircle(
        const Offset(40, 45),
        5,
        Paint()..color = const Color(0xFF4C1D95),
      );
      canvas.drawCircle(
        const Offset(60, 45),
        5,
        Paint()..color = const Color(0xFF4C1D95),
      );
      canvas.drawPath(
        Path()
          ..moveTo(45, 60)
          ..quadraticBezierTo(50, 55, 55, 60),
        Paint()
          ..color = const Color(0xFF4C1D95)
          ..strokeWidth = 3
          ..style = PaintingStyle.stroke,
      );
    } else if (id == 'pressure') {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(20, 40, 60, 40),
          const Radius.circular(5),
        ),
        Paint()..color = const Color(0xFF9CA3AF),
      );
      canvas.drawPath(
        Path()
          ..moveTo(30, 40)
          ..lineTo(40, 20)
          ..lineTo(60, 20)
          ..lineTo(70, 40),
        Paint()..color = const Color(0xFF6B7280),
      );
    } else if (id == 'burnout') {
      canvas.drawPath(
        Path()
          ..moveTo(50, 90)
          ..cubicTo(20, 90, 30, 40, 50, 20)
          ..cubicTo(70, 40, 80, 90, 50, 90)
          ..close(),
        Paint()..color = const Color(0xFFFB923C),
      );
      canvas.drawPath(
        Path()
          ..moveTo(50, 90)
          ..cubicTo(35, 90, 40, 60, 50, 40)
          ..cubicTo(60, 60, 65, 90, 50, 90)
          ..close(),
        Paint()..color = const Color(0xFFFCA5A5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Custom Sword Painter
class CustomSword extends StatelessWidget {
  const CustomSword({super.key});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 170,
      height: 170,
      child: CustomPaint(painter: _SwordPainter()),
    );
  }
}

class _SwordPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    double sx = size.width / 100;
    double sy = size.height / 100;
    canvas.scale(sx, sy);
    // Hilt shadow/glow
    canvas.drawRect(
      const Rect.fromLTWH(47, 65, 6, 25),
      Paint()..color = const Color(0xFF111827),
    );
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(50, 63), width: 24, height: 8),
      Paint()..color = const Color(0xFFF59E0B),
    );

    // Blade left side
    final bladeL = Path()
      ..moveTo(48, 63)
      ..lineTo(48, 10)
      ..quadraticBezierTo(50, 2, 52, 10)
      ..lineTo(52, 63)
      ..close();
    canvas.drawPath(bladeL, Paint()..color = const Color(0xFFE5E7EB));

    // Blade right side (shading)
    final bladeR = Path()
      ..moveTo(50, 63)
      ..lineTo(50, 8)
      ..quadraticBezierTo(52, 10, 52, 63)
      ..close();
    canvas.drawPath(bladeR, Paint()..color = const Color(0xFF9CA3AF));

    // Blade line
    canvas.drawLine(
      const Offset(49, 60),
      const Offset(49, 15),
      Paint()
        ..color = Colors.white.withOpacity(0.4)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Ghost Splitting Clippers
class GhostClipperTop extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height * 0.45)
      ..lineTo(0, size.height * 0.55)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class GhostClipperMiddle extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(0, size.height * 0.55)
      ..lineTo(size.width, size.height * 0.45)
      ..lineTo(size.width, size.height * 0.75)
      ..lineTo(0, size.height * 0.85)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class GhostClipperBottom extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(0, size.height * 0.85)
      ..lineTo(size.width, size.height * 0.75)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
