import 'dart:async';
import 'dart:math';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';

// --- Data Models ---

class EmotionTheme {
  final Color bgStart;
  final Color bgEnd;
  final Color cardBg;
  final Color cardBorder;
  final Color text;

  const EmotionTheme({
    required this.bgStart,
    required this.bgEnd,
    required this.cardBg,
    required this.cardBorder,
    required this.text,
  });
}

class EmotionChar {
  final int id;
  final String name;
  final String emotion;
  final EmotionTheme theme;
  final List<String> words;

  const EmotionChar({
    required this.id,
    required this.name,
    required this.emotion,
    required this.theme,
    required this.words,
  });
}

class JournalEntry {
  final int id;
  final String text;
  final String date;
  final EmotionChar char;

  JournalEntry({
    required this.id,
    required this.text,
    required this.date,
    required this.char,
  });
}

class MindfulnessExercise {
  final String title;
  final String description;
  final IconData icon;
  final Color iconColor;
  final Color bgColor;

  const MindfulnessExercise({
    required this.title,
    required this.description,
    required this.icon,
    required this.iconColor,
    required this.bgColor,
  });
}

class _Particle {
  final int id;
  final int charId;
  final double left;
  final int delay;

  _Particle({
    required this.id,
    required this.charId,
    required this.left,
    required this.delay,
  });
}

// --- Constants ---

const List<EmotionChar> characters = [
  EmotionChar(
    id: 1,
    name: "Joy Circle",
    emotion: "Happy",
    theme: EmotionTheme(
      bgStart: Color(0xFFFEF9C3),
      bgEnd: Color(0xFFFDE68A),
      cardBg: Color(0xFFFEFCE8),
      cardBorder: Color(0xFFFEF08A),
      text: Color(0xFFA16207),
    ),
    words: ["happy", "joy", "smile", "love", "great", "awesome", "good", "yay"],
  ),
  EmotionChar(
    id: 2,
    name: "Gloomy Drop",
    emotion: "Sad",
    theme: EmotionTheme(
      bgStart: Color(0xFFDBEAFE),
      bgEnd: Color(0xFFCBD5E1),
      cardBg: Color(0xFFEFF6FF),
      cardBorder: Color(0xFFBFDBFE),
      text: Color(0xFF1D4ED8),
    ),
    words: ["sad", "cry", "tears", "down", "depressed", "lonely", "upset"],
  ),
  EmotionChar(
    id: 3,
    name: "Furious Triangle",
    emotion: "Angry",
    theme: EmotionTheme(
      bgStart: Color(0xFFFECACA),
      bgEnd: Color(0xFFFDBA74),
      cardBg: Color(0xFFFEF2F2),
      cardBorder: Color(0xFFFECACA),
      text: Color(0xFFB91C1C),
    ),
    words: ["angry", "mad", "rage", "hate", "furious", "annoyed"],
  ),
  EmotionChar(
    id: 4,
    name: "Shadow Square",
    emotion: "Fear",
    theme: EmotionTheme(
      bgStart: Color(0xFFE9D5FF),
      bgEnd: Color(0xFF9CA3AF),
      cardBg: Color(0xFFFAF5FF),
      cardBorder: Color(0xFFE9D5FF),
      text: Color(0xFF7E22CE),
    ),
    words: ["fear", "scared", "afraid", "terrified", "spooky", "horror"],
  ),
  EmotionChar(
    id: 5,
    name: "Zen Oval",
    emotion: "Calm",
    theme: EmotionTheme(
      bgStart: Color(0xFFDCFCE7),
      bgEnd: Color(0xFFA7F3D0),
      cardBg: Color(0xFFF0FDF4),
      cardBorder: Color(0xFFBBF7D0),
      text: Color(0xFF15803D),
    ),
    words: ["calm", "peace", "relax", "breathe", "quiet", "serene", "chill"],
  ),
  EmotionChar(
    id: 6,
    name: "Spark Lightning",
    emotion: "Excited",
    theme: EmotionTheme(
      bgStart: Color(0xFFFBCFE8),
      bgEnd: Color(0xFFFDA4AF),
      cardBg: Color(0xFFFDF2F8),
      cardBorder: Color(0xFFFBCFE8),
      text: Color(0xFFBE185D),
    ),
    words: ["excited", "hype", "wow", "omg", "amazing", "thrilled"],
  ),
  EmotionChar(
    id: 7,
    name: "Sharp Prism",
    emotion: "Smart",
    theme: EmotionTheme(
      bgStart: Color(0xFFCFFAFE),
      bgEnd: Color(0xFFBFDBFE),
      cardBg: Color(0xFFECFEFF),
      cardBorder: Color(0xFFA5F3FC),
      text: Color(0xFF0E7490),
    ),
    words: ["think", "smart", "genius", "idea", "know", "brilliant"],
  ),
  EmotionChar(
    id: 8,
    name: "Slumber Arc",
    emotion: "Tired",
    theme: EmotionTheme(
      bgStart: Color(0xFFE0E7FF),
      bgEnd: Color(0xFFE9D5FF),
      cardBg: Color(0xFFEEF2FF),
      cardBorder: Color(0xFFC7D2FE),
      text: Color(0xFF4338CA),
    ),
    words: ["tired", "sleep", "exhausted", "bed", "nap", "sleepy"],
  ),
  EmotionChar(
    id: 9,
    name: "Solid Block",
    emotion: "Strong",
    theme: EmotionTheme(
      bgStart: Color(0xFFFED7AA),
      bgEnd: Color(0xFFFCD34D),
      cardBg: Color(0xFFFFF7ED),
      cardBorder: Color(0xFFFED7AA),
      text: Color(0xFFC2410C),
    ),
    words: ["strong", "tough", "power", "win", "beat", "champion"],
  ),
  EmotionChar(
    id: 10,
    name: "Silly Swirl",
    emotion: "Funny",
    theme: EmotionTheme(
      bgStart: Color(0xFFECFCCB),
      bgEnd: Color(0xFFBBF7D0),
      cardBg: Color(0xFFF7FEE7),
      cardBorder: Color(0xFFD9F99D),
      text: Color(0xFF4D7C0F),
    ),
    words: ["haha", "lol", "lmao", "funny", "joke", "hilarious"],
  ),
  EmotionChar(
    id: 11,
    name: "Loving Heart",
    emotion: "Romantic",
    theme: EmotionTheme(
      bgStart: Color(0xFFFECDD3),
      bgEnd: Color(0xFFF9A8D4),
      cardBg: Color(0xFFFFF1F2),
      cardBorder: Color(0xFFFECDD3),
      text: Color(0xFFBE123C),
    ),
    words: ["kiss", "heart", "romantic", "babe", "sweet", "darling"],
  ),
  EmotionChar(
    id: 12,
    name: "Dizzy Spiral",
    emotion: "Confused",
    theme: EmotionTheme(
      bgStart: Color(0xFFFAEAFF),
      bgEnd: Color(0xFFE9D5FF),
      cardBg: Color(0xFFFDF4FF),
      cardBorder: Color(0xFFF5D0FE),
      text: Color(0xFFA21CAF),
    ),
    words: ["what", "huh", "confused", "lost", "why", "weird"],
  ),
  EmotionChar(
    id: 13,
    name: "Queasy Blob",
    emotion: "Sick",
    theme: EmotionTheme(
      bgStart: Color(0xFFCCFBF1),
      bgEnd: Color(0xFFA7F3D0),
      cardBg: Color(0xFFF0FDFA),
      cardBorder: Color(0xFF99F6E4),
      text: Color(0xFF0F766E),
    ),
    words: ["sick", "ill", "gross", "vomit", "ew", "nauseous"],
  ),
  EmotionChar(
    id: 14,
    name: "Chill Cube",
    emotion: "Cool",
    theme: EmotionTheme(
      bgStart: Color(0xFFE0F2FE),
      bgEnd: Color(0xFFBFDBFE),
      cardBg: Color(0xFFF0F9FF),
      cardBorder: Color(0xFFBAE6FD),
      text: Color(0xFF0369A1),
    ),
    words: ["cool", "swag", "chill", "ice", "slick"],
  ),
  EmotionChar(
    id: 15,
    name: "Mystic Spark",
    emotion: "Magic",
    theme: EmotionTheme(
      bgStart: Color(0xFFDDD6FE),
      bgEnd: Color(0xFFF0ABFC),
      cardBg: Color(0xFFF5F3FF),
      cardBorder: Color(0xFFDDD6FE),
      text: Color(0xFF6D28D9),
    ),
    words: ["magic", "spell", "wizard", "witch", "illusion"],
  ),
  EmotionChar(
    id: 16,
    name: "Lucky Diamond",
    emotion: "Lucky",
    theme: EmotionTheme(
      bgStart: Color(0xFFA7F3D0),
      bgEnd: Color(0xFF99F6E4),
      cardBg: Color(0xFFECFDF5),
      cardBorder: Color(0xFFA7F3D0),
      text: Color(0xFF047857),
    ),
    words: ["luck", "lucky", "fortune", "chance", "blessed"],
  ),
  EmotionChar(
    id: 17,
    name: "Golden Gem",
    emotion: "Rich",
    theme: EmotionTheme(
      bgStart: Color(0xFFFDE68A),
      bgEnd: Color(0xFFFCD34D),
      cardBg: Color(0xFFFFFBEB),
      cardBorder: Color(0xFFFDE68A),
      text: Color(0xFFB45309),
    ),
    words: ["money", "rich", "cash", "wealth", "billion", "expensive"],
  ),
  EmotionChar(
    id: 18,
    name: "Empty Ring",
    emotion: "Hungry",
    theme: EmotionTheme(
      bgStart: Color(0xFFFFEDD5),
      bgEnd: Color(0xFFFECACA),
      cardBg: Color(0xFFFFF7ED),
      cardBorder: Color(0xFFFFEDD5),
      text: Color(0xFFC2410C),
    ),
    words: ["hungry", "food", "eat", "starving", "snack", "delicious"],
  ),
  EmotionChar(
    id: 19,
    name: "Melody Note",
    emotion: "Musical",
    theme: EmotionTheme(
      bgStart: Color(0xFFFCE7F3),
      bgEnd: Color(0xFFDDD6FE),
      cardBg: Color(0xFFFDF2F8),
      cardBorder: Color(0xFFFCE7F3),
      text: Color(0xFFBE185D),
    ),
    words: ["music", "song", "sing", "dance", "melody", "tune"],
  ),
  EmotionChar(
    id: 20,
    name: "Blank Square",
    emotion: "Neutral",
    theme: EmotionTheme(
      bgStart: Color(0xFFF3F4F6),
      bgEnd: Color(0xFFE5E7EB),
      cardBg: Color(0xFFF9FAFB),
      cardBorder: Color(0xFFE5E7EB),
      text: Color(0xFF374151),
    ),
    words: ["okay", "fine", "whatever", "normal", "boring", "meh"],
  ),
];

const List<MindfulnessExercise> exercises = [
  MindfulnessExercise(
    title: "Box Breathing",
    description:
        "Inhale for 4 seconds, hold for 4, exhale for 4, hold for 4. Repeat.",
    icon: Icons.air,
    iconColor: Color(0xFF0EA5E9),
    bgColor: Color(0xFFE0F2FE),
  ),
  MindfulnessExercise(
    title: "5-Senses Grounding",
    description:
        "Look around. Name 5 things you see, 4 you can touch, 3 you hear, 2 you smell, and 1 you taste.",
    icon: Icons.visibility,
    iconColor: Color(0xFF14AE5C),
    bgColor: Color(0xFFE8F7EE),
  ),
  MindfulnessExercise(
    title: "Gentle Body Scan",
    description:
        "Close your eyes. Slowly bring awareness from your toes all the way up to the top of your head. Relax each muscle.",
    icon: Icons.center_focus_strong,
    iconColor: Color(0xFF6366F1),
    bgColor: Color(0xFFE0E7FF),
  ),
  MindfulnessExercise(
    title: "Gratitude Anchor",
    description:
        "Think of three simple things you are grateful for right now. Hold that warm feeling in your chest.",
    icon: Icons.favorite,
    iconColor: Color(0xFFF43F5E),
    bgColor: Color(0xFFFFE4E6),
  ),
  MindfulnessExercise(
    title: "Golden Light",
    description:
        "Visualize a warm, glowing light in your chest. With every exhale, let it expand and fill your whole body.",
    icon: Icons.wb_sunny,
    iconColor: Color(0xFFF59E0B),
    bgColor: Color(0xFFFEF3C7),
  ),
];

// --- Main Screen Pit Widget ---

class ScreenBurnPit extends StatefulWidget {
  const ScreenBurnPit({super.key});

  @override
  State<ScreenBurnPit> createState() => _ScreenBurnPitState();
}

class _ScreenBurnPitState extends State<ScreenBurnPit>
    with TickerProviderStateMixin {
  // State
  String _text = '';
  EmotionChar? _activeChar;
  final List<int> _unlockedIds = [1];
  bool _showLibrary = false;
  bool _showJournal = false;

  // Interactions & Layout
  bool _showSpeech = false;
  bool _isCharBouncing = true;
  final List<_Particle> _particles = [];
  int _lastDetectedCount = 0;
  bool _isTextExpanded = false;

  // Voice Recognition
  late stt.SpeechToText _speech;
  bool _isListening = false;
  bool _micError = false;
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  // Journal & Purpose
  final List<JournalEntry> _entries = [];

  // Burning Ritual & Splash
  bool _isReleasing = false;
  int _releaseStep = 0;
  bool _showSplash = false;
  String _textToBurn = '';

  // Animation Controllers
  late AnimationController _pulseController;
  late AnimationController _breatheController;

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();
    _initSpeech();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);

    _textController.addListener(() {
      _handleTextChange(_textController.text);
    });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _breatheController.dispose();
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _initSpeech() async {
    if (AppSpeechService.isSimulator) {
      if (mounted) {
        setState(() {
          _micError = true;
          _isListening = false;
        });
      }
      return;
    }

    try {
      final granted = await AppPermissionService.requestMicrophone();
      if (!granted) {
        setState(() {
          _micError = true;
          _isListening = false;
        });
        return;
      }

      bool available = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) setState(() => _isListening = false);
          }
        },
        onError: (errorNotification) {
          if (mounted) {
            setState(() {
              _isListening = false;
              _micError = true;
            });
          }
        },
      );
      if (!available) {
        setState(() => _micError = true);
      }
    } catch (e) {
      setState(() => _micError = true);
    }
  }

  void _toggleMic() async {
    if (AppSpeechService.isSimulator) {
      setState(() => _micError = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Speech recognition is not available on iOS Simulator. Please type instead.',
          ),
        ),
      );
      return;
    }

    if (_isListening) {
      _speech.stop();
      setState(() => _isListening = false);
    } else {
      setState(() => _micError = false);
      if (_text.trim().isEmpty) {
        _textController.clear();
        _text = '';
      }
      final String initialText = _textController.text;
      try {
        if (!_speech.isAvailable) {
          await _initSpeech();
        }
        if (_speech.isAvailable) {
          setState(() => _isListening = true);
          _speech.listen(
            onResult: (result) {
              setState(() {
                if (initialText.trim().isEmpty) {
                  _textController.text = result.recognizedWords;
                } else {
                  final String separator = initialText.endsWith(' ') ? '' : ' ';
                  _textController.text =
                      "$initialText$separator${result.recognizedWords}";
                }
                // Moves cursor to end
                _textController.selection = TextSelection.fromPosition(
                  TextPosition(offset: _textController.text.length),
                );
              });
            },
          );
        } else {
          setState(() {
            _micError = true;
            _isTextExpanded = true;
          });
        }
      } catch (e) {
        setState(() {
          _isListening = false;
          _micError = true;
          _isTextExpanded = true;
        });
      }
    }
  }

  void _handleTextChange(String val) {
    _text = val;
    if (_showSpeech) setState(() => _showSpeech = false);

    final words = _text.toLowerCase().split(RegExp(r'[\s,.-]+'));
    List<Map<String, dynamic>> currentMatches = [];

    for (var i = 0; i < words.length; i++) {
      final cleanWord = words[i].replaceAll(RegExp(r'[^a-z]'), '');
      if (cleanWord.isEmpty) continue;

      try {
        final match = characters.firstWhere((c) => c.words.contains(cleanWord));
        currentMatches.add({'char': match, 'word': cleanWord, 'index': i});
      } catch (_) {}
    }

    if (currentMatches.isNotEmpty) {
      final latestMatch = currentMatches.last['char'] as EmotionChar;
      setState(() {
        _activeChar = latestMatch;
        if (currentMatches.length > _lastDetectedCount) {
          _triggerParticleBurst(latestMatch.id);
          _isCharBouncing = true;
          _showSpeech = true;
          Future.delayed(const Duration(seconds: 2), () {
            if (mounted) setState(() => _showSpeech = false);
          });
        }
        _lastDetectedCount = currentMatches.length;
        if (!_unlockedIds.contains(latestMatch.id)) {
          _unlockedIds.add(latestMatch.id);
        }
      });
    } else if (_text.trim().isEmpty) {
      setState(() {
        _activeChar = null;
        _lastDetectedCount = 0;
      });
    } else {
      setState(() => _lastDetectedCount = currentMatches.length);
    }
  }

  void _triggerParticleBurst(int id) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (int i = 0; i < 3; i++) {
      final p = _Particle(
        id: now + i,
        charId: id,
        left: 20.0 + Random().nextDouble() * 60.0,
        delay: i * 100,
      );
      setState(() => _particles.add(p));
      Future.delayed(Duration(milliseconds: 1500 + p.delay), () {
        if (mounted) {
          setState(() => _particles.removeWhere((item) => item.id == p.id));
        }
      });
    }
  }

  void _handleActiveCharClick() {
    if (_activeChar == null) return;
    setState(() {
      _isCharBouncing = false;
      _showSpeech = true;
    });
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _isCharBouncing = true);
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) setState(() => _showSpeech = false);
      });
    });
  }

  void _handleLibraryCharClick(EmotionChar char) {
    if (_unlockedIds.contains(char.id)) {
      setState(() {
        _activeChar = char;
        _showLibrary = false;
        _showSpeech = true;
      });
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _showSpeech = false);
      });
    }
  }

  void _clearText() {
    _textController.clear();
    setState(() {
      _text = '';
      _activeChar = null;
      _showSpeech = false;
      _lastDetectedCount = 0;
      _isTextExpanded = false;
      _focusNode.unfocus();
    });
    if (_isListening) _toggleMic();
  }

  void _handleReleaseRitual() {
    if (_text.trim().isEmpty) return;

    if (_isListening) _toggleMic();
    setState(() {
      _textToBurn = _text.trim();
      _isReleasing = true;
      _isTextExpanded = false;
      _focusNode.unfocus();
    });

    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted) setState(() => _releaseStep = 2);
    });

    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _releaseStep = 3);
    });

    Future.delayed(const Duration(seconds: 5), () {
      if (mounted) setState(() => _releaseStep = 4);
    });

    Future.delayed(const Duration(milliseconds: 6500), () {
      if (mounted) {
        final now = DateTime.now();
        final dateStr =
            "${_getWeekday(now.weekday)}, ${_getMonth(now.month)} ${now.day}, ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";

        setState(() {
          _entries.insert(
            0,
            JournalEntry(
              id: now.millisecondsSinceEpoch,
              text: _text.trim(),
              date: dateStr,
              char: _activeChar ?? characters[19],
            ),
          );

          _clearText();
          _showSplash = true;
        });

        // Keep release overlay active for 400ms behind the fading-in splash screen
        Future.delayed(const Duration(milliseconds: 400), () {
          if (mounted) {
            setState(() {
              _isReleasing = false;
              _releaseStep = 0;
            });
          }
        });
      }
    });
  }

  String _getWeekday(int day) {
    switch (day) {
      case 1:
        return "Monday";
      case 2:
        return "Tuesday";
      case 3:
        return "Wednesday";
      case 4:
        return "Thursday";
      case 5:
        return "Friday";
      case 6:
        return "Saturday";
      default:
        return "Sunday";
    }
  }

  String _getMonth(int month) {
    switch (month) {
      case 1:
        return "Jan";
      case 2:
        return "Feb";
      case 3:
        return "Mar";
      case 4:
        return "Apr";
      case 5:
        return "May";
      case 6:
        return "Jun";
      case 7:
        return "Jul";
      case 8:
        return "Aug";
      case 9:
        return "Sep";
      case 10:
        return "Oct";
      case 11:
        return "Nov";
      default:
        return "Dec";
    }
  }

  // --- UI Builders ---

  @override
  Widget build(BuildContext context) {
    final bgColors = _activeChar != null
        ? [_activeChar!.theme.bgStart, _activeChar!.theme.bgEnd]
        : [const Color(0xFFFDFCFB), const Color(0xFFE2E1DD)];

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450), // Mobile container
          child: Stack(
            children: [
              // Background Gradient
              AnimatedContainer(
                duration: const Duration(seconds: 1),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: bgColors,
                  ),
                ),
              ),

              // Particles Overlay
              ..._particles.map((p) => _buildParticle(p)),

              // Main Content Layout
              SafeArea(
                child: Column(
                  children: [
                    _buildHeader(),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return SingleChildScrollView(
                            physics: const BouncingScrollPhysics(),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: constraints.maxHeight,
                              ),
                              child: IntrinsicHeight(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _buildActiveCharacterArea(),
                                    const SizedBox(height: 32),
                                    _buildMicButton(),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    _buildInteractiveTextBox(),
                  ],
                ),
              ),

              // Overlays
              _buildBurnOverlay(),
              if (_showSplash)
                const Positioned.fill(child: SplashScreenOverlay()),
              _buildLibrarySheet(),
              _buildJournalSheet(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildParticle(_Particle p) {
    return TweenAnimationBuilder<double>(
      key: ValueKey(p.id),
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 1500),
      curve: Curves.easeOut,
      builder: (context, value, child) {
        return Positioned(
          left: MediaQuery.of(context).size.width * (p.left / 100),
          top: MediaQuery.of(context).size.height * 0.4 - (value * 120),
          child: Opacity(
            opacity: 1.0 - value,
            child: Transform.scale(
              scale: 0.5 + value,
              child: SizedBox(
                width: 40,
                height: 40,
                child: SvgShape(id: p.charId),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 24, 24, 16),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: SvgPicture.asset(
              'assets/images/profile_back_button.svg',
              width: 11,
              height: 20,
              fit: BoxFit.contain,
              colorFilter: const ColorFilter.mode(
                Color(0xFF1F2937),
                BlendMode.srcIn,
              ),
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            splashRadius: 24,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    "Burn your thoughts",
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF1F2937),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  "CLEAR YOUR MIND",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    color: const Color(0xFF6B7280).withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _buildGlassButton(
            icon: Icons.history,
            badge: _entries.isNotEmpty ? _entries.length.toString() : null,
            onTap: () => setState(() => _showJournal = true),
          ),
          const SizedBox(width: 12),
          _buildGlassButton(
            icon: Icons.menu_book_rounded,
            badge: _unlockedIds.length.toString(),
            badgeColor: Colors.orange,
            onTap: () => setState(() => _showLibrary = true),
          ),
        ],
      ),
    );
  }

  Widget _buildGlassButton({
    required IconData icon,
    String? badge,
    Color? badgeColor,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.5),
                  ),
                ),
                child: Icon(icon, size: 20, color: const Color(0xFF374151)),
              ),
            ),
          ),
          if (badge != null)
            Positioned(
              top: -4,
              right: -4,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: badgeColor ?? const Color(0xFF111827),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  badge,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveCharacterArea() {
    return SizedBox(
      height: 240,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (_activeChar != null) ...[
            // Speech Bubble
            AnimatedPositioned(
              duration: const Duration(milliseconds: 300),
              top: _showSpeech ? -40 : 0,
              curve: Curves.easeOutBack,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: _showSpeech ? 1.0 : 0.0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    "I'm feeling ${_activeChar!.emotion}!",
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF1F2937),
                    ),
                  ),
                ),
              ),
            ),
            // Character Shape
            GestureDetector(
              onTap: _handleActiveCharClick,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: _isCharBouncing ? 1.0 : 0.0),
                duration: const Duration(milliseconds: 1000),
                curve: Curves.elasticOut,
                builder: (context, value, child) {
                  return Transform.translate(
                    offset: Offset(
                      0,
                      _isCharBouncing
                          ? sin(DateTime.now().millisecondsSinceEpoch / 200) * 5
                          : 0,
                    ),
                    child: Transform.scale(
                      scale: 1.0 + (value * 0.1),
                      child: child,
                    ),
                  );
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 144,
                      height: 144,
                      child: SvgShape(id: _activeChar!.id),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      _activeChar!.name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1F2937),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            "FEELING ${_activeChar!.emotion.toUpperCase()}",
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2,
                              color: Color(0xFFEA580C),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ] else ...[
            // Empty State
            Opacity(
              opacity: 0.5,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ColorFiltered(
                    colorFilter: const ColorFilter.matrix([
                      0.2126,
                      0.7152,
                      0.0722,
                      0,
                      0,
                      0.2126,
                      0.7152,
                      0.0722,
                      0,
                      0,
                      0.2126,
                      0.7152,
                      0.0722,
                      0,
                      0,
                      0,
                      0,
                      0,
                      1,
                      0,
                    ]),
                    child: Opacity(
                      opacity: 0.4,
                      child: SizedBox(
                        width: 128,
                        height: 128,
                        child: SvgShape(id: 20),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    "Speak your mind.\nI am listening...",
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF4B5563),
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPulsingRing(double maxScale, double maxOpacity) {
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, child) {
        final scale = 1.0 + (_pulseController.value * (maxScale - 1.0));
        final opacity = maxOpacity * (1.0 - _pulseController.value);
        return Transform.scale(
          scale: scale,
          child: Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.orange.withValues(alpha: opacity),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMicButton() {
    return Column(
      children: [
        Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (_isListening) ...[
              _buildPulsingRing(1.4, 0.4),
              _buildPulsingRing(1.8, 0.2),
              _buildPulsingRing(2.2, 0.1),
            ],
            GestureDetector(
              onTap: _toggleMic,
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  return Container(
                    width: 80,
                    height: 80,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _isListening ? Colors.orange : Colors.white,
                    ),
                    child: Icon(
                      _isListening ? Icons.mic : Icons.mic_off,
                      size: 32,
                      color: _isListening
                          ? Colors.white
                          : const Color(0xFF374151).withValues(alpha: 0.6),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 40,
          child: _isListening
              ? const Text(
                  "Listening to your voice...",
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFEA580C),
                  ),
                )
              : _micError
              ? const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.error_outline, size: 14, color: Colors.red),
                    SizedBox(width: 4),
                    Text(
                      "Mic blocked. Please type below.",
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.red,
                      ),
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildInteractiveTextBox() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
      child: Column(
        children: [
          GestureDetector(
            onTap: () {
              if (!_isTextExpanded) {
                setState(() => _isTextExpanded = true);
                _focusNode.requestFocus();
              }
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              curve: Curves.fastOutSlowIn,
              height: _isTextExpanded ? 160 : 56,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(_isTextExpanded ? 24 : 28),
                border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
              ),
              child: Stack(
                children: [
                  if (!_isTextExpanded && _text.isEmpty)
                    const Center(
                      child: Text(
                        "Tap here to type...",
                        style: TextStyle(
                          color: Color(0xFF9CA3AF),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  if (!_isTextExpanded && _text.isNotEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 24, right: 64),
                        child: Text(
                          _text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF1F2937),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  AnimatedOpacity(
                    opacity: _isTextExpanded ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 300),
                    child: IgnorePointer(
                      ignoring: !_isTextExpanded,
                      child: TextField(
                        key: const ValueKey('burn_thoughts_input_field'),
                        controller: _textController,
                        focusNode: _focusNode,
                        maxLines: null,
                        expands: true,
                        style: const TextStyle(
                          fontSize: 18,
                          color: Color(0xFF1F2937),
                        ),
                        decoration: const InputDecoration(
                          hintText: "Start typing your feelings here...",
                          hintStyle: TextStyle(color: Color(0xFFD1D5DB)),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.fromLTRB(24, 20, 48, 20),
                        ),
                      ),
                    ),
                  ),
                  if (_isTextExpanded)
                    Positioned(
                      top: 16,
                      right: 16,
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _isTextExpanded = false;
                          _focusNode.unfocus();
                        }),
                        child: const Icon(
                          Icons.keyboard_arrow_down,
                          color: Colors.black38,
                        ),
                      ),
                    ),
                  if (_isTextExpanded && _text.isNotEmpty)
                    Positioned(
                      bottom: 16,
                      right: 16,
                      child: GestureDetector(
                        onTap: _clearText,
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: Color(0xFFF3F4F6),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close,
                            size: 16,
                            color: Color(0xFF6B7280),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 400),
            height: _text.trim().isNotEmpty ? 80 : 0,
            curve: Curves.easeOut,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 300),
              opacity: _text.trim().isNotEmpty ? 1.0 : 0.0,
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: ElevatedButton(
                  onPressed: _handleReleaseRitual,
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.all(0),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(32),
                    ),
                    elevation: 0,
                  ),
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Colors.orange, Colors.red],
                      ),
                      borderRadius: BorderRadius.circular(32),
                    ),
                    child: const Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.local_fire_department,
                            color: Colors.white,
                          ),
                          SizedBox(width: 8),
                          Text(
                            "Burn & Let Go",
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBurnOverlay() {
    if (!_isReleasing && _releaseStep == 0) return const SizedBox.shrink();

    return Positioned.fill(
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 1000),
        opacity: _isReleasing ? 1.0 : 0.0,
        child: Container(
          color: const Color(0xFF030712), // gray-950
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      const Color(0xFF450A0A).withValues(alpha: 0.8),
                      const Color(0xFF030712),
                    ],
                  ),
                ),
              ),

              // Floating user thought text that burns away
              if (_textToBurn.isNotEmpty && _releaseStep >= 2)
                Positioned(
                  top: MediaQuery.of(context).size.height * 0.22,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 2000),
                    opacity: _releaseStep >= 3 ? 0.0 : 1.0,
                    child: AnimatedScale(
                      duration: const Duration(milliseconds: 2000),
                      scale: _releaseStep >= 3 ? 0.4 : 1.0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        width: MediaQuery.of(context).size.width,
                        child: Text(
                          _textToBurn,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Georgia',
                            fontSize: 22,
                            fontStyle: FontStyle.italic,
                            fontWeight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.95),
                            height: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

              // Fire & Sparkles area
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(height: 60),
                  SizedBox(
                    width: 320,
                    height: 320,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Soft pulsing orange glow behind the flame to blend it naturally
                        AnimatedBuilder(
                          animation: _pulseController,
                          builder: (context, child) {
                            return Container(
                              width: 260 + (_pulseController.value * 40),
                              height: 260 + (_pulseController.value * 40),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    Colors.orange.withValues(
                                      alpha:
                                          0.25 * (1.0 - _pulseController.value),
                                    ),
                                    Colors.red.withValues(
                                      alpha:
                                          0.1 * (1.0 - _pulseController.value),
                                    ),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.6, 1.0],
                                ),
                              ),
                            );
                          },
                        ),
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 1000),
                          opacity: (_releaseStep >= 2 && _releaseStep < 4)
                              ? 1.0
                              : 0.0,
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 1000),
                            scale: (_releaseStep >= 2 && _releaseStep < 4)
                                ? 1.3
                                : 0.6,
                            child: Lottie.asset(
                              'assets/animations/flamefire.lottie',
                              repeat: false,
                              decoder: (bytes) => LottieComposition.decodeZip(
                                bytes,
                                filePicker: (files) {
                                  return files.firstWhere(
                                    (f) =>
                                        f.name.startsWith('animations/') &&
                                        f.name.endsWith('.json'),
                                    orElse: () => files.firstWhere(
                                      (f) => f.name.endsWith('.json'),
                                    ),
                                  );
                                },
                              ),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 1000),
                          opacity: _releaseStep == 3 ? 1.0 : 0.0,
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 1000),
                            scale: _releaseStep == 3 ? 1.25 : 0.5,
                            child: const Icon(
                              Icons.auto_awesome,
                              color: Colors.yellowAccent,
                              size: 48,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
                  SizedBox(
                    height: 80,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 1000),
                          opacity: _releaseStep == 2 ? 1.0 : 0.0,
                          child: const Text(
                            "Burning the thought...",
                            style: TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 1000),
                          opacity: _releaseStep == 3 ? 1.0 : 0.0,
                          child: const Text(
                            "It's gone. Space is clear.",
                            style: TextStyle(
                              color: Colors.yellowAccent,
                              fontSize: 24,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              // Light Orb Transition (Step 4)
              AnimatedOpacity(
                duration: const Duration(milliseconds: 1000),
                opacity: _releaseStep == 4 ? 1.0 : 0.0,
                child: AnimatedScale(
                  duration: const Duration(milliseconds: 1500),
                  scale: _releaseStep == 4 ? 12.0 : 0.0,
                  curve: Curves.easeOutExpo,
                  child: Container(
                    width: 120,
                    height: 120,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          Colors.white,
                          const Color(0xFFE8F5E9).withValues(alpha: 0.85),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.5, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLibrarySheet() {
    if (!_showLibrary) return const SizedBox.shrink();

    return _buildBottomModalSheet(
      title: "Emotion Library",
      badgeText: "${_unlockedIds.length}/${characters.length}",
      onClose: () => setState(() => _showLibrary = false),
      child: GridView.builder(
        padding: const EdgeInsets.all(16),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 0.85,
        ),
        itemCount: characters.length,
        itemBuilder: (context, index) {
          final char = characters[index];
          final unlocked = _unlockedIds.contains(char.id);
          return GestureDetector(
            onTap: () => _handleLibraryCharClick(char),
            child: Opacity(
              opacity: unlocked ? 1.0 : 0.4,
              child: Container(
                decoration: BoxDecoration(
                  color: unlocked
                      ? char.theme.cardBg
                      : Colors.white.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: unlocked ? char.theme.cardBorder : Colors.black12,
                    width: 2,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 56,
                      height: 56,
                      child: unlocked
                          ? SvgShape(id: char.id)
                          : const Icon(
                              Icons.lock,
                              size: 28,
                              color: Colors.grey,
                            ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      unlocked ? char.name : "Locked",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: unlocked ? char.theme.text : Colors.grey,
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

  Widget _buildJournalSheet() {
    if (!_showJournal) return const SizedBox.shrink();

    return _buildBottomModalSheet(
      title: "Mind Logs History",
      badgeText: _entries.length.toString(),
      onClose: () => setState(() => _showJournal = false),
      child: _entries.isEmpty
          ? Container(
              padding: const EdgeInsets.symmetric(vertical: 64),
              alignment: Alignment.center,
              child: const Text(
                "No entries recorded yet. Type and burn to clear your mind.",
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey, fontSize: 16),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _entries.length,
              itemBuilder: (context, index) {
                final entry = _entries[index];
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: entry.char.theme.cardBg,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: entry.char.theme.cardBorder,
                            width: 1.5,
                          ),
                        ),
                        child: SvgShape(id: entry.char.id),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  entry.char.name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: entry.char.theme.text,
                                  ),
                                ),
                                Text(
                                  entry.date,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              entry.text,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF374151),
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Widget _buildBottomModalSheet({
    required String title,
    required String badgeText,
    required VoidCallback onClose,
    required Widget child,
  }) {
    return Positioned.fill(
      child: Stack(
        children: [
          // Semi-transparent backdrop
          GestureDetector(
            onTap: onClose,
            child: Container(color: Colors.black54),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              height: MediaQuery.of(context).size.height * 0.65,
              decoration: const BoxDecoration(
                color: Color(0xFFF6F5F2),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(32),
                  topRight: Radius.circular(32),
                ),
              ),
              child: Column(
                children: [
                  // Modal handle and title bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                    child: Column(
                      children: [
                        Container(
                          width: 40,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.grey[300],
                            borderRadius: BorderRadius.circular(2.5),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Text(
                                  title,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF1F2937),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1F2937),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    badgeText,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            GestureDetector(
                              onTap: onClose,
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: Colors.grey[200],
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: Colors.black54,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: child,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- SVG Vector Graphics Helper ---

class SvgShape extends StatelessWidget {
  final int id;
  const SvgShape({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    String svgString = _getSvgString(id);
    return SvgPicture.string(svgString);
  }

  String _getSvgString(int id) {
    switch (id) {
      case 1: // Joy Circle (Happy) - Yellow Circle
        return '''<svg viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="40" fill="#FDE68A" stroke="#FEF08A" stroke-width="4"/>
          <!-- Eyes -->
          <circle cx="35" cy="45" r="5" fill="#A16207"/>
          <circle cx="65" cy="45" r="5" fill="#A16207"/>
          <!-- Smile -->
          <path d="M 35 60 Q 50 75 65 60" fill="none" stroke="#A16207" stroke-width="4" stroke-linecap="round"/>
        </svg>''';
      case 2: // Gloomy Drop (Sad) - Blue Teardrop
        return '''<svg viewBox="0 0 100 100">
          <path d="M50 15 C30 45 25 65 25 75 C25 87 35 95 50 95 C65 95 75 87 75 75 C75 65 70 45 50 15 Z" fill="#CBD5E1" stroke="#BFDBFE" stroke-width="4"/>
          <!-- Eyes -->
          <circle cx="40" cy="65" r="5" fill="#1D4ED8"/>
          <circle cx="60" cy="65" r="5" fill="#1D4ED8"/>
          <!-- Sad Mouth -->
          <path d="M 40 80 Q 50 73 60 80" fill="none" stroke="#1D4ED8" stroke-width="4" stroke-linecap="round"/>
        </svg>''';
      case 3: // Furious Triangle (Angry) - Red Triangle
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,15 15,85 85,85" fill="#FDBA74" stroke="#FECACA" stroke-width="4"/>
          <!-- Angry Eyes (slanted brows) -->
          <path d="M 35 55 L 45 60" stroke="#B91C1C" stroke-width="4" stroke-linecap="round"/>
          <path d="M 65 55 L 55 60" stroke="#B91C1C" stroke-width="4" stroke-linecap="round"/>
          <circle cx="38" cy="63" r="4" fill="#B91C1C"/>
          <circle cx="62" cy="63" r="4" fill="#B91C1C"/>
          <!-- Angry Mouth -->
          <path d="M 40 78 Q 50 70 60 78" fill="none" stroke="#B91C1C" stroke-width="4" stroke-linecap="round"/>
        </svg>''';
      case 4: // Shadow Square (Fear) - Purple Square
        return '''<svg viewBox="0 0 100 100">
          <rect x="20" y="20" width="60" height="60" rx="10" fill="#9CA3AF" stroke="#E9D5FF" stroke-width="4"/>
          <!-- Scared Eyes -->
          <circle cx="38" cy="45" r="6" fill="#7E22CE"/>
          <circle cx="62" cy="45" r="6" fill="#7E22CE"/>
          <!-- Scared Mouth -->
          <ellipse cx="50" cy="65" rx="10" ry="6" fill="none" stroke="#7E22CE" stroke-width="4"/>
        </svg>''';
      case 5: // Zen Oval (Calm) - Green Oval
        return '''<svg viewBox="0 0 100 100">
          <ellipse cx="50" cy="50" rx="45" ry="30" fill="#A7F3D0" stroke="#BBF7D0" stroke-width="4"/>
          <!-- Peaceful closed eyes -->
          <path d="M 32 48 Q 40 54 44 48" fill="none" stroke="#15803D" stroke-width="3" stroke-linecap="round"/>
          <path d="M 56 48 Q 64 54 68 48" fill="none" stroke="#15803D" stroke-width="3" stroke-linecap="round"/>
          <!-- Gentle Smile -->
          <path d="M 45 62 Q 50 66 55 62" fill="none" stroke="#15803D" stroke-width="3" stroke-linecap="round"/>
        </svg>''';
      case 6: // Spark Lightning (Excited) - Pink Lightning/Star
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,5 60,35 95,35 68,57 78,92 50,70 22,92 32,57 5,35 40,35" fill="#FDA4AF" stroke="#FBCFE8" stroke-width="4"/>
          <!-- Excited Eyes -->
          <path d="M 38 42 L 44 48 L 38 54" fill="none" stroke="#BE185D" stroke-width="3" stroke-linecap="round"/>
          <path d="M 62 42 L 56 48 L 62 54" fill="none" stroke="#BE185D" stroke-width="3" stroke-linecap="round"/>
          <!-- Excited open mouth -->
          <path d="M 43 62 Q 50 72 57 62 Z" fill="#BE185D"/>
        </svg>''';
      case 7: // Sharp Prism (Smart) - Cyan Pentagon
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,15 85,45 70,85 30,85 15,45" fill="#BFDBFE" stroke="#A5F3FC" stroke-width="4"/>
          <!-- Thinking Eyes / Glasses -->
          <rect x="30" y="42" width="16" height="12" rx="3" fill="none" stroke="#0E7490" stroke-width="3"/>
          <rect x="54" y="42" width="16" height="12" rx="3" fill="none" stroke="#0E7490" stroke-width="3"/>
          <line x1="46" y1="48" x2="54" y2="48" stroke="#0E7490" stroke-width="3"/>
          <!-- Smirk -->
          <path d="M 48 68 Q 54 70 58 64" fill="none" stroke="#0E7490" stroke-width="3" stroke-linecap="round"/>
        </svg>''';
      case 8: // Slumber Arc (Tired) - Indigo Half Moon
        return '''<svg viewBox="0 0 100 100">
          <path d="M 25 50 A 25 25 0 1 1 75 50 A 25 15 0 1 0 25 50" fill="#E9D5FF" stroke="#C7D2FE" stroke-width="4"/>
          <!-- Sleepy eyes -->
          <line x1="38" y1="42" x2="48" y2="42" stroke="#4338CA" stroke-width="3" stroke-linecap="round"/>
          <line x1="58" y1="42" x2="68" y2="42" stroke="#4338CA" stroke-width="3" stroke-linecap="round"/>
          <!-- Sleepy mouth -->
          <circle cx="53" cy="55" r="4" fill="#4338CA"/>
        </svg>''';
      case 9: // Solid Block (Strong) - Orange Shield/Hexagon
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,15 85,25 80,75 50,90 20,75 15,25" fill="#FCD34D" stroke="#FED7AA" stroke-width="4"/>
          <!-- Determined Eyes -->
          <path d="M 33 42 Q 40 45 42 40" fill="none" stroke="#C2410C" stroke-width="3" stroke-linecap="round"/>
          <path d="M 67 42 Q 60 45 58 40" fill="none" stroke="#C2410C" stroke-width="3" stroke-linecap="round"/>
          <!-- Firm Mouth -->
          <line x1="42" y1="62" x2="58" y2="62" stroke="#C2410C" stroke-width="3" stroke-linecap="round"/>
        </svg>''';
      case 10: // Silly Swirl (Funny) - Lime Swirl
        return '''<svg viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="40" fill="#BBF7D0" stroke="#D9F99D" stroke-width="4"/>
          <path d="M 50 50 A 20 20 0 1 1 50 30" fill="none" stroke="#4D7C0F" stroke-width="4"/>
          <!-- Wacky Eyes -->
          <circle cx="34" cy="42" r="7" fill="white" stroke="#4D7C0F" stroke-width="2"/>
          <circle cx="34" cy="42" r="3" fill="#4D7C0F"/>
          <circle cx="62" cy="40" r="4" fill="white" stroke="#4D7C0F" stroke-width="2"/>
          <circle cx="62" cy="40" r="1.5" fill="#4D7C0F"/>
          <!-- Tongue out mouth -->
          <path d="M 40 60 Q 50 70 60 60" fill="none" stroke="#4D7C0F" stroke-width="3"/>
          <path d="M 46 64 Q 50 74 54 64 Z" fill="red"/>
        </svg>''';
      case 11: // Loving Heart (Romantic) - Pink Heart
        return '''<svg viewBox="0 0 100 100">
          <path d="M12,35 C12,15 38,15 50,32 C62,15 88,15 88,35 C88,60 50,85 50,85 C50,85 12,60 12,35 Z" fill="#F9A8D4" stroke="#FECDD3" stroke-width="4"/>
          <!-- Heart eyes -->
          <path d="M28,32 L36,44 L44,32 L40,28 L36,32 L32,28 Z" fill="#BE123C"/>
          <path d="M56,32 L64,44 L72,32 L68,28 L64,32 L60,28 Z" fill="#BE123C"/>
          <!-- Happy mouth -->
          <path d="M 42 55 Q 50 63 58 55" fill="none" stroke="#BE123C" stroke-width="3" stroke-linecap="round"/>
        </svg>''';
      case 12: // Dizzy Spiral (Confused) - Purple Spiral
        return '''<svg viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="40" fill="#E9D5FF" stroke="#F5D0FE" stroke-width="4"/>
          <!-- Spiral Eyes -->
          <path d="M 30 45 A 6 6 0 1 1 36 39 A 3 3 0 1 1 33 42" fill="none" stroke="#A21CAF" stroke-width="2"/>
          <path d="M 64 45 A 6 6 0 1 1 70 39 A 3 3 0 1 1 67 42" fill="none" stroke="#A21CAF" stroke-width="2"/>
          <!-- Confused wavy mouth -->
          <path d="M 38 65 Q 44 60 50 65 T 62 65" fill="none" stroke="#A21CAF" stroke-width="3"/>
        </svg>''';
      case 13: // Queasy Blob (Sick) - Teal Blob
        return '''<svg viewBox="0 0 100 100">
          <path d="M 50 15 C 75 12 90 35 85 55 C 80 75 65 85 50 85 C 30 85 10 75 15 55 C 20 35 25 18 50 15 Z" fill="#A7F3D0" stroke="#99F6E4" stroke-width="4"/>
          <!-- Sick/Sad eyes -->
          <line x1="32" y1="42" x2="42" y2="48" stroke="#0F766E" stroke-width="3" stroke-linecap="round"/>
          <line x1="68" y1="42" x2="58" y2="48" stroke="#0F766E" stroke-width="3" stroke-linecap="round"/>
          <!-- Sick mouth -->
          <path d="M 40 68 Q 50 58 60 68" fill="none" stroke="#0F766E" stroke-width="3"/>
        </svg>''';
      case 14: // Chill Cube (Cool) - Blue Cube/Square
        return '''<svg viewBox="0 0 100 100">
          <rect x="20" y="20" width="60" height="60" rx="8" fill="#BFDBFE" stroke="#BAE6FD" stroke-width="4"/>
          <!-- Sunglasses -->
          <polygon points="28,40 48,40 44,52 32,52" fill="#0369A1"/>
          <polygon points="52,40 72,40 68,52 56,52" fill="#0369A1"/>
          <line x1="48" y1="43" x2="52" y2="43" stroke="#0369A1" stroke-width="3"/>
          <!-- Cool smile -->
          <path d="M 45 64 Q 55 64 62 60" fill="none" stroke="#0369A1" stroke-width="3" stroke-linecap="round"/>
        </svg>''';
      case 15: // Mystic Spark (Magic) - Star/Sparkle
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,10 63,37 90,50 63,63 50,90 37,63 10,50 37,37" fill="#F0ABFC" stroke="#DDD6FE" stroke-width="4"/>
          <!-- Closed magical eyes -->
          <path d="M 38 48 Q 42 42 46 48" fill="none" stroke="#6D28D9" stroke-width="3"/>
          <path d="M 54 48 Q 58 42 62 48" fill="none" stroke="#6D28D9" stroke-width="3"/>
          <circle cx="50" cy="62" r="3" fill="#6D28D9"/>
        </svg>''';
      case 16: // Lucky Diamond (Lucky) - Green Diamond
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,15 85,50 50,85 15,50" fill="#99F6E4" stroke="#A7F3D0" stroke-width="4"/>
          <!-- Happy winking eyes -->
          <path d="M 30 46 A 4 4 0 1 1 38 46" fill="none" stroke="#047857" stroke-width="3"/>
          <line x1="58" y1="42" x2="68" y2="50" stroke="#047857" stroke-width="3" stroke-linecap="round"/>
          <line x1="68" y1="42" x2="58" y2="50" stroke="#047857" stroke-width="3" stroke-linecap="round"/>
          <!-- Smiling mouth -->
          <path d="M 42 64 Q 50 72 58 64" fill="none" stroke="#047857" stroke-width="3"/>
        </svg>''';
      case 17: // Golden Gem (Rich) - Amber Diamond/Gem
        return '''<svg viewBox="0 0 100 100">
          <polygon points="50,10 85,30 85,70 50,90 15,70 15,30" fill="#FCD34D" stroke="#FDE68A" stroke-width="4"/>
          <!-- Dollar eyes -->
          <text x="28" y="52" fill="#B45309" font-size="16" font-weight="bold">\$\$</text>
          <text x="56" y="52" fill="#B45309" font-size="16" font-weight="bold">\$\$</text>
          <!-- Happy mouth -->
          <path d="M 40 68 Q 50 76 60 68" fill="none" stroke="#B45309" stroke-width="3"/>
        </svg>''';
      case 18: // Empty Ring (Hungry) - Orange Ring
        return '''<svg viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="40" fill="#FECACA" stroke="#FFEDD5" stroke-width="4"/>
          <circle cx="50" cy="50" r="18" fill="#F6F5F2" stroke="#FFEDD5" stroke-width="4"/>
          <!-- Hungry eyes -->
          <ellipse cx="38" cy="40" rx="3" ry="5" fill="#C2410C"/>
          <ellipse cx="62" cy="40" rx="3" ry="5" fill="#C2410C"/>
          <!-- Licking chops tongue/mouth -->
          <path d="M 42 58 Q 50 64 58 58" fill="none" stroke="#C2410C" stroke-width="3"/>
        </svg>''';
      case 19: // Melody Note (Musical) - Musical Note shape
        return '''<svg viewBox="0 0 100 100">
          <path d="M35 75 A 12 8 0 1 1 23 67 L 23 20 L 70 10 L 70 55 A 12 8 0 1 1 58 47" fill="none" stroke="#DDD6FE" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/>
          <path d="M23 20 L 70 10 L 70 25 L 23 35 Z" fill="#DDD6FE"/>
          <!-- Cute face -->
          <circle cx="36" cy="46" r="3" fill="#BE185D"/>
          <circle cx="54" cy="40" r="3" fill="#BE185D"/>
          <path d="M 42 48 Q 45 52 48 48" fill="none" stroke="#BE185D" stroke-width="2"/>
        </svg>''';
      default: // case 20: Blank Square (Neutral) - Gray Square
        return '''<svg viewBox="0 0 100 100">
          <rect x="25" y="25" width="50" height="50" rx="6" fill="#E5E7EB" stroke="#F3F4F6" stroke-width="4"/>
          <!-- Neutral simple face -->
          <circle cx="42" cy="46" r="4" fill="#374151"/>
          <circle cx="58" cy="46" r="4" fill="#374151"/>
          <line x1="42" y1="58" x2="58" y2="58" stroke="#374151" stroke-width="3" stroke-linecap="round"/>
        </svg>''';
    }
  }
}

enum SplashPhase { intro, active, done }

// --- The Splash Screen Overlay ---
class SplashScreenOverlay extends StatefulWidget {
  const SplashScreenOverlay({super.key});

  @override
  State<SplashScreenOverlay> createState() => _SplashScreenOverlayState();
}

class _SplashScreenOverlayState extends State<SplashScreenOverlay>
    with SingleTickerProviderStateMixin {
  late MindfulnessExercise activeExercise;
  SplashPhase phase = SplashPhase.intro;
  int timeLeft = 120;
  Timer? _timer;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    // Pick a random exercise on load
    activeExercise = exercises[Random().nextInt(exercises.length)];

    // Setup the breathing/pulsing animation
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  void _startTimer() {
    setState(() {
      phase = SplashPhase.active;
    });

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() {
        if (timeLeft <= 1) {
          phase = SplashPhase.done;
          timer.cancel();
        } else {
          timeLeft--;
        }
      });
    });
  }

  String get _formattedTime {
    int m = timeLeft ~/ 60;
    int s = timeLeft % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
      builder: (context, opacityValue, child) {
        return Opacity(opacity: opacityValue, child: child);
      },
      child: Scaffold(
        // We set scaffold background to transparent so our custom gradient shows
        backgroundColor: Colors.transparent,
        body: Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [
                Color(0xFFE8F5E9), // Soothing Emerald-50 tint
                Color(0xFFFDFCFB),
                Colors.white,
              ],
            ),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 24.0,
                vertical: 32.0,
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                switchInCurve: Curves.easeInOut,
                switchOutCurve: Curves.easeInOut,
                child: phase == SplashPhase.intro
                    ? _buildIntro(key: const ValueKey('intro'))
                    : phase == SplashPhase.active
                    ? _buildActive(key: const ValueKey('active'))
                    : _buildDone(key: const ValueKey('done')),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIntro({Key? key}) {
    return Column(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            color: Colors.green.shade100,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.check, size: 40, color: Colors.green.shade700),
        ),
        const SizedBox(height: 32),
        const Text(
          "The space is clear.",
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.bold,
            color: Colors.black87,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          "Before moving on, let's take 2 minutes to return to a baseline state of mind.",
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, color: Colors.black54, height: 1.5),
        ),
        const SizedBox(height: 48),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: activeExercise.bgColor,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              Icon(
                activeExercise.icon,
                size: 36,
                color: activeExercise.iconColor,
              ),
              const SizedBox(height: 12),
              Text(
                activeExercise.title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: activeExercise.iconColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                activeExercise.description,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  color: Colors.black87,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 48),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: ElevatedButton.icon(
            onPressed: _startTimer,
            icon: const Icon(Icons.play_arrow, color: Colors.white),
            label: const Text(
              "Start 2-Min Reset",
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            "Skip for now",
            style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }

  Widget _buildActive({Key? key}) {
    return Column(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          width: 250,
          height: 250,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Pulsing Background Circle
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) {
                  return Transform.scale(
                    scale:
                        1.0 +
                        (_pulseController.value *
                            0.3), // Pulse between 1x and 1.3x scale
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: activeExercise.bgColor.withValues(
                          alpha: 0.5 - (_pulseController.value * 0.3),
                        ),
                      ),
                    ),
                  );
                },
              ),
              // Center White Circle
              Container(
                width: 180,
                height: 180,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 20,
                      spreadRadius: 5,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      activeExercise.icon,
                      size: 40,
                      color: activeExercise.iconColor,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      activeExercise.title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 48),
        Text(
          _formattedTime,
          style: const TextStyle(
            fontSize: 56,
            fontWeight: FontWeight.bold,
            letterSpacing: -2,
            color: Colors.black87,
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Text(
            activeExercise.description,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              color: Colors.black54,
              height: 1.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(height: 48),
        TextButton(
          onPressed: () {
            setState(() => phase = SplashPhase.done);
            _timer?.cancel();
          },
          style: TextButton.styleFrom(
            backgroundColor: Colors.grey.shade200,
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
          ),
          child: const Text(
            "End Early",
            style: TextStyle(
              color: Colors.black54,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDone({Key? key}) {
    return Column(
      key: key,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            color: Colors.yellow.shade300,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.yellow.withValues(alpha: 0.4),
                blurRadius: 40,
                spreadRadius: 10,
              ),
            ],
          ),
          child: Icon(
            Icons.wb_sunny_outlined,
            size: 50,
            color: Colors.yellow.shade800.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 48),
        const Text(
          "You are grounded.",
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.bold,
            color: Colors.black87,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          "Carry this lightness with you into the rest of your day.",
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, color: Colors.black54, height: 1.5),
        ),
        const SizedBox(height: 56),
        SizedBox(
          width: double.infinity,
          height: 64,
          child: ElevatedButton.icon(
            onPressed: () =>
                Navigator.of(context).pop(), // Closes the overlay entirely
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            label: const Text(
              "Back to Zen Breathing",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(32),
              ),
              elevation: 8,
              shadowColor: const Color(0xFF10B981).withValues(alpha: 0.5),
            ),
          ),
        ),
      ],
    );
  }
}
