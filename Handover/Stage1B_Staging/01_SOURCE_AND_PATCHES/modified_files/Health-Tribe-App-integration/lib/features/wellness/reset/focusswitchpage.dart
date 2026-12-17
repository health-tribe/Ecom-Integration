// ============================================================
// RESET – Workplace Simulator  |  Flutter Port
// Single-file implementation
// ============================================================
// pubspec.yaml dependencies required:
//   http: ^1.2.0
// ============================================================

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:math' as math;
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';

// ============================================================
// CONSTANTS
// ============================================================

const int kGridSize = 12;

/// Optional test hook for server-proxied Pattern Break AI requests.
@visibleForTesting
Future<ApiResponse> Function(String endpoint, {dynamic body})?
    testPatternBreakAiPost;

// ============================================================
// DATA MODELS
// ============================================================

class NpcType {
  final String id, name, trait;
  final Color color;
  const NpcType({
    required this.id,
    required this.name,
    required this.color,
    required this.trait,
  });
}

class GridPlot {
  final int id;
  String type;
  String? subtype;
  bool hasEvent;
  bool isWorking;
  GridPlot({
    required this.id,
    this.type = 'empty',
    this.subtype,
    this.hasEvent = false,
    this.isWorking = false,
  });
}

class CharState {
  String emotion;
  bool hasPhone;
  CharState({this.emotion = 'normal', this.hasPhone = false});
  CharState copyWith({String? emotion, bool? hasPhone}) => CharState(
    emotion: emotion ?? this.emotion,
    hasPhone: hasPhone ?? this.hasPhone,
  );
}

class MsgData {
  final String role, text;
  const MsgData({required this.role, required this.text});
}

class DialogData {
  final int id, plotId;
  final NpcType npc;
  String? category;
  List<MsgData> messages;
  List<String> options;
  bool resolved, isTyping, hasSelectedCategory;
  Offset position;
  int zIndex;
  Map<String, dynamic>? feedback;

  DialogData({
    required this.id,
    required this.plotId,
    required this.npc,
    this.category,
    required this.messages,
    required this.options,
    this.resolved = false,
    this.isTyping = false,
    this.hasSelectedCategory = false,
    required this.position,
    required this.zIndex,
    this.feedback,
  });

  DialogData copyWith({
    String? category,
    List<MsgData>? messages,
    List<String>? options,
    bool? resolved,
    bool? isTyping,
    bool? hasSelectedCategory,
    Offset? position,
    int? zIndex,
    Map<String, dynamic>? feedback,
  }) => DialogData(
    id: id,
    plotId: plotId,
    npc: npc,
    category: category ?? this.category,
    messages: messages ?? this.messages,
    options: options ?? this.options,
    resolved: resolved ?? this.resolved,
    isTyping: isTyping ?? this.isTyping,
    hasSelectedCategory: hasSelectedCategory ?? this.hasSelectedCategory,
    position: position ?? this.position,
    zIndex: zIndex ?? this.zIndex,
    feedback: feedback ?? this.feedback,
  );
}

class ScriptStep {
  final String? type, speaker, text, action, facing;
  final List<String>? options;
  final List<Map<String, dynamic>>? gridUpdates;
  final Map<String, Map<String, dynamic>>? charStates;
  const ScriptStep({
    this.type,
    this.speaker,
    this.text,
    this.action,
    this.facing,
    this.options,
    this.gridUpdates,
    this.charStates,
  });
}

class ScenarioData {
  final String id, title, description, category;
  final NpcType npc;
  final List<ScriptStep> script;
  const ScenarioData({
    required this.id,
    required this.title,
    required this.description,
    required this.npc,
    required this.category,
    required this.script,
  });
}

// ============================================================
// NPC TYPES
// ============================================================

const Map<String, NpcType> kNpc = {
  'coworker': NpcType(
    id: 'coworker',
    name: 'Coworker',
    color: Color(0xFFec4899),
    trait: 'happy',
  ),
  'friend': NpcType(
    id: 'friend',
    name: 'Work Bestie',
    color: Color(0xFF3b82f6),
    trait: 'sleepy',
  ),
  'manager': NpcType(
    id: 'manager',
    name: 'Direct Manager',
    color: Color(0xFFeab308),
    trait: 'nerd',
  ),
  'hr': NpcType(
    id: 'hr',
    name: 'HR Rep',
    color: Color(0xFF8b5cf6),
    trait: 'innocent',
  ),
  'boss': NpcType(
    id: 'boss',
    name: 'The CEO',
    color: Color(0xFF14b8a6),
    trait: 'innocent',
  ),
};

const Map<String, String> kCategories = {
  'GOSSIP': '🗣️  Gossip',
  'COMPLAINING': '😤  Complain',
  'SUPPORT': '🫂  Support',
  'BESTIE_TALK': '✨  Bestie Talk',
  'FORMAL': '👔  Formal',
};

// ============================================================
// INITIAL PROMPTS
// ============================================================

final Map<String, Map<String, List<Map<String, dynamic>>>> kPrompts = {
  'coworker': {
    'GOSSIP': [
      {
        'text': "Did you hear what management said about Alex? It's bad...",
        'options': [
          "No, what happened?",
          "I try to stay out of office drama.",
          "I heard they might get fired.",
        ],
      },
    ],
    'COMPLAINING': [
      {
        'text': "This new software update is completely ruining my workflow.",
        'options': [
          "I know, it's terrible!",
          "Have you asked IT for help?",
          "We just have to get used to it.",
        ],
      },
    ],
    'SUPPORT': [
      {
        'text': "You look like you need a coffee. Everything okay?",
        'options': [
          "I'm just really overwhelmed today.",
          "I'm fine, just focused.",
          "A coffee sounds amazing, thank you.",
        ],
      },
    ],
    'BESTIE_TALK': [
      {
        'text': "Okay, spill the tea, what happened at the mixer last night?",
        'options': [
          "You won't believe who showed up together...",
          "Nothing much, it was pretty boring.",
        ],
      },
    ],
    'FORMAL': [
      {
        'text':
            "Could you please review the attached documentation when you have a moment?",
        'options': ["I'll look at it by EOD.", "Can you summarize it for me?"],
      },
    ],
  },
  'friend': {
    'GOSSIP': [
      {
        'text':
            "Don't look now, but HR is definitely watching the marketing team.",
        'options': [
          "What did marketing do?",
          "They are always watching someone.",
        ],
      },
    ],
    'COMPLAINING': [
      {
        'text': "If they ask me to do one more weekend shift, I'm quitting.",
        'options': [
          "Don't quit, let's talk to management.",
          "I feel exactly the same way.",
        ],
      },
    ],
    'SUPPORT': [
      {
        'text':
            "You look so stressed out. Do you want to grab a coffee and vent?",
        'options': [
          "Yes please, I'm losing my mind.",
          "No, I just need to power through.",
        ],
      },
    ],
    'BESTIE_TALK': [
      {
        'text': "I saved you a seat in the meeting. You owe me big time.",
        'options': ["You're a lifesaver!", "I was hoping to skip it."],
      },
    ],
    'FORMAL': [
      {
        'text': "Please ensure your timesheet is submitted before noon.",
        'options': [
          "Done. Thanks for the reminder.",
          "I'll do it when I get to it.",
        ],
      },
    ],
  },
  'manager': {
    'GOSSIP': [
      {
        'text':
            "Just between us, there might be a reorg happening next quarter.",
        'options': ["Will our team be affected?", "Thanks for the heads up."],
      },
    ],
    'COMPLAINING': [
      {
        'text':
            "Upper management expects these numbers by EOD, it's impossible.",
        'options': ["Let's divide the work.", "We should push back."],
      },
    ],
    'SUPPORT': [
      {
        'text':
            "How is your workload right now? Let me know if you are overwhelmed.",
        'options': ["I have a lot on my plate.", "I'm managing fine, thanks."],
      },
    ],
    'BESTIE_TALK': [
      {
        'text': "I shouldn't say this, but you're my favorite on the team.",
        'options': ["I appreciate that!", "That feels a bit unprofessional."],
      },
    ],
    'FORMAL': [
      {
        'text': "Your performance review is scheduled for tomorrow at 10 AM.",
        'options': [
          "I'll be there prepared.",
          "Is there anything specific I should bring?",
        ],
      },
    ],
  },
  'hr': {
    'GOSSIP': [
      {
        'text':
            "I can't share details, but there's a reason security was on the 4th floor.",
        'options': ["Is everyone safe?", "I prefer not to speculate."],
      },
    ],
    'COMPLAINING': [
      {
        'text': "Nobody ever reads the updated employee handbook...",
        'options': ["It's 100 pages long!", "I read it thoroughly."],
      },
    ],
    'SUPPORT': [
      {
        'text':
            "We are doing a pulse check. How are you feeling about the culture?",
        'options': ["It's positive.", "There's some toxicity."],
      },
    ],
    'BESTIE_TALK': [
      {
        'text': "Off the record, the holiday party has an open bar.",
        'options': ["Best news ever!", "That sounds like a liability."],
      },
    ],
    'FORMAL': [
      {
        'text': "Please ensure your mandatory compliance training is done.",
        'options': ["I'll do it now.", "I didn't get the link."],
      },
    ],
  },
  'boss': {
    'GOSSIP': [
      {
        'text': "Our competitors are struggling. Word is they might fold.",
        'options': ["Great opportunity for us.", "We shouldn't celebrate."],
      },
    ],
    'COMPLAINING': [
      {
        'text': "These quarterly margins are unacceptable.",
        'options': ["I'm doing my best.", "How can I help improve them?"],
      },
    ],
    'SUPPORT': [
      {
        'text': "I appreciate your dedication. What do you need to succeed?",
        'options': ["Better software.", "I have everything, thanks."],
      },
    ],
    'BESTIE_TALK': [
      {
        'text': "Let's skip the boardroom and talk strategy over golf.",
        'options': ["I'd love to.", "I don't play golf."],
      },
    ],
    'FORMAL': [
      {
        'text': "I need a comprehensive analysis of the Q2 data by tomorrow.",
        'options': ["I will prioritize this.", "That timeline is tight."],
      },
    ],
  },
};

// ============================================================
// SCENARIOS
// ============================================================

final List<ScenarioData> kScenarios = [
  ScenarioData(
    id: 'sc1',
    title: 'The Missing Report',
    description:
        "Your manager is furious about a missed deadline. De-escalate before you get fired.",
    npc: kNpc['manager']!,
    category: 'FORMAL',
    script: [
      ScriptStep(
        gridUpdates: [
          {
            'id': 42,
            'type': 'worker',
            'subtype': 'manager',
            'isWorking': false,
          },
        ],
        charStates: {
          'manager': {'emotion': 'angry'},
        },
      ),
      const ScriptStep(
        speaker: 'manager',
        text:
            "Where is the Q3 report?! The board meeting started five minutes ago!",
      ),
      const ScriptStep(
        type: 'input',
        options: [
          "I sent it an hour ago. Check spam.",
          "I'm sorry, I was pulled into a crisis.",
          "Ten more minutes, please.",
        ],
      ),
    ],
  ),
  ScenarioData(
    id: 'sc5',
    title: 'The Chain of Screaming',
    description: "De-escalate a coworker who just got yelled at by the CEO.",
    npc: kNpc['coworker']!,
    category: 'SUPPORT',
    script: [
      ScriptStep(
        gridUpdates: [
          {
            'id': 78,
            'type': 'worker',
            'subtype': 'coworker',
            'isWorking': true,
          },
          {'id': 5, 'type': 'door'},
        ],
        charStates: {
          'coworker': {'emotion': 'normal'},
          'boss': {'emotion': 'angry'},
        },
      ),
      ScriptStep(
        action: "*The Boss slams the door open*",
        gridUpdates: [
          {'id': 66, 'type': 'worker', 'subtype': 'boss', 'isWorking': false},
        ],
      ),
      const ScriptStep(
        speaker: 'boss',
        text: "This is unacceptable! Do you even know your job?!",
        facing: 'coworker',
      ),
      ScriptStep(
        speaker: 'coworker',
        text: "I... I'm sorry, I'll fix it.",
        facing: 'boss',
        charStates: {
          'coworker': {'emotion': 'sad'},
        },
      ),
      ScriptStep(
        action: "*The Boss storms out*",
        gridUpdates: [
          {'id': 66, 'type': 'empty'},
        ],
      ),
      ScriptStep(
        action: "*Coworker's desk phone rings*",
        charStates: {
          'coworker': {'hasPhone': true, 'emotion': 'angry'},
        },
      ),
      const ScriptStep(speaker: 'coworker', text: "WHAT?! NO! LEAVE ME ALONE!"),
      const ScriptStep(
        type: 'input',
        options: [
          "Whoa, take a breath. It's okay.",
          "Hey, I saw that. Are you alright?",
          "You can't yell at people like that.",
        ],
      ),
    ],
  ),
];

// ============================================================
// GRID GENERATOR
// ============================================================

List<GridPlot> generateBaseGrid() {
  final g = List.generate(kGridSize * kGridSize, (i) => GridPlot(id: i));
  for (final i in [0, 11, 132, 143]) if (i < g.length) g[i].type = 'plant';
  if (5 < g.length) g[5].type = 'door';
  for (final i in [39, 42, 45, 75, 78, 81, 111, 114, 117])
    if (i < g.length) g[i].type = 'desk';
  return g;
}

// ============================================================
// PATTERN BREAK SERVER-PROXIED AI SERVICE
// ============================================================

Future<Map<String, dynamic>> callAI(
  String npcRole,
  String category,
  List<MsgData> history,
  String userMsg,
) async {
  final sessionSnapshot = KlikSessionGuard.capture();
  final payload = <String, dynamic>{
    'npc_role': npcRole.trim().isEmpty ? 'colleague' : npcRole.trim(),
    'category': category.trim().isEmpty ? 'general' : category.trim(),
    'history': history
        .take(12)
        .map(
          (m) => <String, String>{
            'role': m.role == 'npc' ? 'npc' : 'user',
            'text': m.text,
          },
        )
        .toList(),
    'user_msg': userMsg.trim(),
  };

  try {
    final poster = testPatternBreakAiPost ?? ApiService.authPost;
    final res = await poster(
      'api/pattern-break/ai/chat',
      body: payload,
    ).timeout(const Duration(seconds: 15));

    if (!KlikSessionGuard.isStillValid(sessionSnapshot)) {
      return {
        'zenChange': 0,
        'influenceChange': 0,
        'feedback': 'Session changed.',
        'npcReply': null,
        'action': 'none',
        'staleSessionRejected': true,
      };
    }

    if (res.success && res.data is Map) {
      final data = Map<String, dynamic>.from(res.data as Map);
      final rawReply = data['response']?.toString().trim();
      if (data.containsKey('zenChange') || data.containsKey('npcReply')) {
        return {
          'zenChange': (data['zenChange'] as num?)?.toInt() ?? 0,
          'influenceChange': (data['influenceChange'] as num?)?.toInt() ?? 0,
          'feedback': data['feedback']?.toString() ?? 'Interaction analyzed.',
          'npcReply': data['npcReply']?.toString(),
          'action': data['action']?.toString() ?? 'none',
        };
      }
      if (rawReply != null && rawReply.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawReply);
          if (decoded is Map) {
            return {
              'zenChange': (decoded['zenChange'] as num?)?.toInt() ?? 0,
              'influenceChange':
                  (decoded['influenceChange'] as num?)?.toInt() ?? 0,
              'feedback':
                  decoded['feedback']?.toString() ?? 'Interaction analyzed.',
              'npcReply': decoded['npcReply']?.toString(),
              'action': decoded['action']?.toString() ?? 'none',
            };
          }
        } catch (_) {
          // Canonical backend `/api/pattern-break/ai/chat` currently returns
          // plain text `{response: "..."}`; surface it cleanly without exposing keys.
        }
        return {
          'zenChange': 0,
          'influenceChange': 0,
          'feedback': 'Response received.',
          'npcReply': rawReply,
          'action': 'none',
        };
      }
    }
  } catch (_) {}

  return {
    'zenChange': 0,
    'influenceChange': 0,
    'feedback': 'Unable to reach AI coach right now.',
    'npcReply': 'Let us revisit this once you are connected.',
    'action': 'none',
  };
}

// ============================================================
// PARAMETRIC ASSET PAINTER
// ============================================================

class AssetPainter extends CustomPainter {
  final String type;
  final String? subtype;
  final double tick;
  final String emotion;
  final bool isWorking, isOnBreak, hasPhone, isSpeaking, hasEvent;

  const AssetPainter({
    required this.type,
    this.subtype,
    required this.tick,
    this.emotion = 'normal',
    this.isWorking = false,
    this.isOnBreak = false,
    this.hasPhone = false,
    this.isSpeaking = false,
    this.hasEvent = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    switch (type) {
      case 'door':
        _door(canvas);
        break;
      case 'desk':
        _desk(canvas);
        break;
      case 'plant':
        _plant(canvas);
        break;
      case 'worker':
        _worker(canvas);
        break;
    }
    canvas.restore();
  }

  Paint _p(Color c) => Paint()..color = c;
  Paint _sp(Color c, {double w = 3}) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round;

  void _door(Canvas canvas) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(25, 10, 50, 90),
        const Radius.circular(4),
      ),
      _p(const Color(0xFF475569)),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(30, 15, 40, 85),
        const Radius.circular(3),
      ),
      _p(const Color(0xFF94a3b8)),
    );
    canvas.drawCircle(const Offset(60, 60), 4, _p(const Color(0xFF334155)));
  }

  void _desk(Canvas canvas) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(5, 65, 90, 20),
        const Radius.circular(3),
      ),
      _p(const Color(0xFFe2e8f0)),
    );
    canvas.drawRect(
      const Rect.fromLTWH(20, 60, 60, 5),
      _p(const Color(0xFFcbd5e1)),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(40, 55, 20, 5),
        const Radius.circular(2),
      ),
      _p(const Color(0xFF64748b)),
    );
  }

  void _plant(Canvas canvas) {
    canvas.drawCircle(
      const Offset(50, 80),
      15,
      _p(const Color(0xFF94a3b8).withOpacity(0.3)),
    );
    canvas.drawLine(
      const Offset(50, 80),
      const Offset(50, 40),
      _sp(const Color(0xFF15803d), w: 2),
    );
    canvas.drawCircle(
      const Offset(50, 40),
      20,
      _p(const Color(0xFF22c55e).withOpacity(0.8)),
    );
  }

  void _worker(Canvas canvas) {
    final npc = kNpc[subtype];
    final role = npc?.color ?? const Color(0xFFef4444);
    String trait = npc?.trait ?? 'innocent';
    if (emotion == 'angry') trait = 'angry';
    if (emotion == 'sad') trait = 'sad';

    final spd = isWorking ? 0.3 : 0.08;
    double bounce = math.sin(tick * spd) * 2;
    double shakeX = 0;
    if (trait == 'angry') {
      shakeX = math.sin(tick * 2) * 2;
      bounce = math.cos(tick * 2) * 2;
    }
    if (trait == 'sad') bounce = 4;

    final aL = (isWorking || trait == 'angry')
        ? math.cos(tick * spd * 2.5) * 3
        : math.cos(tick * spd * 2) * 1.5;
    final aR = (isWorking || trait == 'angry')
        ? math.sin(tick * spd * 3) * 3
        : math.cos(tick * spd * 2) * 1.5;

    final skin = trait == 'angry'
        ? const Color(0xFFfca5a5)
        : const Color(0xFFffccb6);
    final mask = trait == 'angry'
        ? const Color(0xFFfecaca)
        : const Color(0xFFffe4d6);
    final dim = isOnBreak ? 0.7 : 1.0;

    canvas.save();
    canvas.translate(shakeX, bounce - 5);

    // Shadow
    canvas.drawOval(
      const Rect.fromLTWH(30, 80, 40, 10),
      _p(Colors.black.withOpacity(0.2 * dim)),
    );

    // Chair post & base
    canvas.drawRect(
      const Rect.fromLTWH(47, 78, 6, 10),
      _p(const Color(0xFF334155).withOpacity(dim)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(35, 88)
        ..lineTo(65, 88)
        ..lineTo(60, 92)
        ..lineTo(40, 92)
        ..close(),
      _p(const Color(0xFF1e293b).withOpacity(dim)),
    );

    // Left arm
    canvas.save();
    canvas.translate(18, 62 + aL);
    canvas.rotate(10 * math.pi / 180);
    canvas.drawOval(
      const Rect.fromLTWH(-6, -14, 12, 28),
      _p(skin.withOpacity(dim)),
    );
    canvas.restore();

    // Body
    canvas.drawOval(
      const Rect.fromLTWH(20, 9, 60, 72),
      _p(skin.withOpacity(dim)),
    );

    // Suit
    canvas.drawPath(
      Path()
        ..moveTo(22, 55)
        ..lineTo(78, 55)
        ..lineTo(74, 80)
        ..lineTo(26, 80)
        ..close(),
      _p(const Color(0xFF1e293b).withOpacity(dim)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(38, 55)
        ..lineTo(62, 55)
        ..lineTo(50, 72)
        ..close(),
      _p(Colors.white.withOpacity(dim)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(47, 58)
        ..lineTo(53, 58)
        ..lineTo(55, 68)
        ..lineTo(50, 78)
        ..lineTo(45, 68)
        ..close(),
      _p(role.withOpacity(dim)),
    );

    // Face
    final face = Path()
      ..moveTo(50, 54)
      ..cubicTo(25, 65, 10, 35, 30, 20)
      ..cubicTo(45, 10, 50, 25, 50, 25)
      ..cubicTo(50, 25, 55, 10, 70, 20)
      ..cubicTo(90, 35, 75, 65, 50, 54)
      ..close();
    canvas.drawPath(face, _p(mask.withOpacity(dim)));

    // Eyes
    _eyes(canvas, trait, dim);

    // Blush
    if (trait != 'angry') {
      canvas.drawOval(
        const Rect.fromLTWH(24, 41.5, 8, 5),
        _p(const Color(0xFFfecaca).withOpacity(0.9 * dim)),
      );
      canvas.drawOval(
        const Rect.fromLTWH(68, 41.5, 8, 5),
        _p(const Color(0xFFfecaca).withOpacity(0.9 * dim)),
      );
    }

    // Nose
    canvas.drawPath(
      Path()
        ..moveTo(46, 45)
        ..lineTo(54, 45)
        ..lineTo(50, 52)
        ..close(),
      _p(
        (trait == 'angry' ? const Color(0xFFb91c1c) : const Color(0xFFe29578))
            .withOpacity(dim),
      ),
    );

    // Right arm / phone
    if (hasPhone) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(64, 30 + aR, 22, 40),
          const Radius.circular(4),
        ),
        _p(const Color(0xFF0f172a).withOpacity(dim)),
      );
    } else {
      canvas.save();
      canvas.translate(82, 62 + aR);
      canvas.rotate(-10 * math.pi / 180);
      canvas.drawOval(
        const Rect.fromLTWH(-6, -14, 12, 28),
        _p(skin.withOpacity(dim)),
      );
      canvas.restore();
    }

    // Speech bubble
    if (isSpeaking) {
      final bp = Path()
        ..moveTo(65, 30)
        ..lineTo(70, 22)
        ..cubicTo(60, 15, 70, 0, 85, 0)
        ..cubicTo(100, 0, 110, 15, 100, 25)
        ..cubicTo(90, 35, 75, 35, 65, 30)
        ..close();
      canvas.drawPath(bp, _p(Colors.white));
      canvas.drawPath(bp, _sp(const Color(0xFFcbd5e1), w: 1));
    }

    // Event ring + bounce
    if (hasEvent && !isOnBreak) {
      final ey = 10 + math.sin(tick * 0.3) * 5;
      canvas.drawCircle(Offset(50, ey), 12, _p(const Color(0xFFef4444)));
      canvas.drawCircle(Offset(50, ey), 7, _sp(Colors.white, w: 2));
    }

    canvas.restore();
  }

  void _eyes(Canvas canvas, String trait, double dim) {
    final dark = _p(const Color(0xFF1e293b).withOpacity(dim));
    final white = _p(Colors.white.withOpacity(dim));
    final str = _sp(const Color(0xFF1e293b).withOpacity(dim));

    switch (trait) {
      case 'happy':
        canvas.drawPath(
          Path()
            ..moveTo(28, 36)
            ..quadraticBezierTo(34, 28, 40, 36),
          str,
        );
        canvas.drawPath(
          Path()
            ..moveTo(60, 36)
            ..quadraticBezierTo(66, 28, 72, 36),
          str,
        );
        break;
      case 'sleepy':
        canvas.drawLine(const Offset(28, 36), const Offset(40, 36), str);
        canvas.drawLine(const Offset(60, 36), const Offset(72, 36), str);
        final zo = 0.5 + math.sin(tick * 0.1) * 0.5;
        _txt(
          canvas,
          'Z',
          const Offset(75, 15),
          12,
          const Color(0xFF1e293b).withOpacity(zo * dim),
        );
        _txt(
          canvas,
          'z',
          const Offset(65, 7),
          8,
          const Color(
            0xFF1e293b,
          ).withOpacity((0.5 + math.cos(tick * 0.1) * 0.5) * dim),
        );
        break;
      case 'innocent':
        canvas.drawCircle(const Offset(34, 36), 6, dark);
        canvas.drawCircle(const Offset(32, 34), 2, white);
        canvas.drawCircle(const Offset(66, 36), 6, dark);
        canvas.drawCircle(const Offset(64, 34), 2, white);
        break;
      case 'nerd':
        canvas.drawCircle(const Offset(34, 36), 4, dark);
        canvas.drawCircle(const Offset(66, 36), 4, dark);
        final g = _sp(const Color(0xFF1e293b).withOpacity(dim), w: 2.5);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(24, 28, 20, 16),
            const Radius.circular(4),
          ),
          g,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(56, 28, 20, 16),
            const Radius.circular(4),
          ),
          g,
        );
        canvas.drawLine(const Offset(44, 36), const Offset(56, 36), g);
        break;
      case 'angry':
        final as_ = _sp(const Color(0xFFef4444).withOpacity(dim), w: 4);
        canvas.drawLine(const Offset(28, 30), const Offset(40, 38), as_);
        canvas.drawLine(const Offset(72, 30), const Offset(60, 38), as_);
        canvas.drawCircle(const Offset(34, 38), 5, dark);
        canvas.drawCircle(const Offset(66, 38), 5, dark);
        break;
      case 'sad':
        final ss = _sp(const Color(0xFF1e293b).withOpacity(0.6 * dim), w: 2.5);
        canvas.drawLine(const Offset(28, 38), const Offset(40, 32), ss);
        canvas.drawLine(const Offset(72, 38), const Offset(60, 32), ss);
        canvas.drawCircle(const Offset(34, 38), 4, dark);
        canvas.drawCircle(const Offset(66, 38), 4, dark);
        canvas.drawPath(
          Path()
            ..moveTo(34, 46)
            ..quadraticBezierTo(34, 52, 38, 52)
            ..quadraticBezierTo(34, 52, 34, 46)
            ..close(),
          _p(const Color(0xFF38bdf8).withOpacity(dim)),
        );
        break;
    }
  }

  void _txt(Canvas canvas, String s, Offset pos, double fs, Color c) {
    (TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: c, fontSize: fs, fontWeight: FontWeight.bold),
      ),
      textDirection: TextDirection.ltr,
    )..layout()).paint(canvas, pos);
  }

  @override
  bool shouldRepaint(AssetPainter o) =>
      o.tick != tick ||
      o.emotion != emotion ||
      o.isWorking != isWorking ||
      o.isOnBreak != isOnBreak ||
      o.hasPhone != hasPhone ||
      o.isSpeaking != isSpeaking ||
      o.hasEvent != hasEvent;
}

// ============================================================
// ASSET WIDGET (wraps CustomPaint)
// ============================================================

class AssetWidget extends StatelessWidget {
  final GridPlot plot;
  final double tick;
  final bool isOnBreak;
  final String emotion;
  final bool hasPhone, isSpeaking;

  const AssetWidget({
    super.key,
    required this.plot,
    required this.tick,
    this.isOnBreak = false,
    this.emotion = 'normal',
    this.hasPhone = false,
    this.isSpeaking = false,
  });

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: AssetPainter(
      type: plot.type,
      subtype: plot.subtype,
      tick: tick,
      emotion: emotion,
      isWorking: plot.isWorking,
      isOnBreak: isOnBreak,
      hasPhone: hasPhone,
      isSpeaking: isSpeaking,
      hasEvent: plot.hasEvent,
    ),
  );
}

// ============================================================
// ISO GRID (renders 12×12 isometric grid)
// ============================================================

class IsoGrid extends StatelessWidget {
  final List<GridPlot> grid;
  final double tick;
  final bool isOnBreak;
  final Map<String, CharState> charStates;
  final String? speakerSubtype;
  final void Function(int)? onTap;

  const IsoGrid({
    super.key,
    required this.grid,
    required this.tick,
    this.isOnBreak = false,
    this.charStates = const {},
    this.speakerSubtype,
    this.onTap,
  });

  static const double cellPx = 44.0;
  static const double cellPad = 3.0;
  static const double assetScale = 2.1;
  static const double assetLift = 18.0;

  @override
  Widget build(BuildContext context) {
    return Transform(
      alignment: Alignment.center,
      transform: Matrix4.identity()
        ..setEntry(3, 2, 0.001)
        ..rotateX(60 * math.pi / 180)
        ..rotateZ(-45 * math.pi / 180),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1e293b).withOpacity(0.5),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF334155)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(
            kGridSize,
            (row) => Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(kGridSize, (col) {
                final idx = row * kGridSize + col;
                final plot = grid[idx];
                final cs = plot.subtype != null
                    ? (charStates[plot.subtype] ?? CharState())
                    : CharState();
                final isSpeaking =
                    plot.subtype != null && plot.subtype == speakerSubtype;
                return GestureDetector(
                  onTap: onTap != null ? () => onTap!(idx) : null,
                  child: SizedBox(
                    width: cellPx,
                    height: cellPx,
                    child: Container(
                      margin: const EdgeInsets.all(cellPad / 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.05),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: plot.type != 'empty'
                          ? OverflowBox(
                              maxWidth: cellPx * assetScale,
                              maxHeight: cellPx * assetScale,
                              alignment: Alignment.bottomCenter,
                              child: Transform(
                                alignment: Alignment.bottomCenter,
                                transform: Matrix4.identity()
                                  ..rotateZ(45 * math.pi / 180)
                                  ..rotateX(-60 * math.pi / 180)
                                  ..scale(assetScale)
                                  ..translate(0.0, -assetLift),
                                child: SizedBox(
                                  width: cellPx,
                                  height: cellPx,
                                  child: AssetWidget(
                                    plot: plot,
                                    tick: tick,
                                    isOnBreak: isOnBreak,
                                    emotion: cs.emotion,
                                    hasPhone: cs.hasPhone,
                                    isSpeaking: isSpeaking,
                                  ),
                                ),
                              ),
                            )
                          : null,
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// TOOL BUTTON
// ============================================================

class ToolBtn extends StatelessWidget {
  final bool active, isGreen;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const ToolBtn({
    super.key,
    this.active = false,
    this.isGreen = false,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = active
        ? (isGreen ? const Color(0xFF16a34a) : const Color(0xFF4f46e5))
        : const Color(0xFF1e293b);
    final br = active
        ? (isGreen ? const Color(0xFF22c55e) : const Color(0xFF6366f1))
        : const Color(0xFF334155);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: br),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: active ? Colors.white : const Color(0xFF94a3b8),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 7,
                fontWeight: FontWeight.w900,
                letterSpacing: 1,
                color: active ? Colors.white : const Color(0xFF94a3b8),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================
// CINEMATIC PLAYER
// ============================================================

class CinematicPlayer extends StatefulWidget {
  final ScenarioData scenario;
  final VoidCallback onClose;
  final Future<Map<String, dynamic>> Function(
    String,
    String,
    List<MsgData>,
    String,
  )
  evaluateAI;
  final void Function(int, int) onComplete;

  const CinematicPlayer({
    super.key,
    required this.scenario,
    required this.onClose,
    required this.evaluateAI,
    required this.onComplete,
  });
  @override
  State<CinematicPlayer> createState() => _CinematicPlayerState();
}

class _CinematicPlayerState extends State<CinematicPlayer> {
  int _step = 0;
  String _displayed = '';
  bool _typing = false, _thinking = false;
  List<MsgData> _history = [];
  late List<ScriptStep> _script;
  final _inputCtrl = TextEditingController();
  double _tick = 0;
  Map<String, dynamic>? _feedback;
  late List<GridPlot> _grid;
  Map<String, CharState> _chars = {};
  Timer? _tickT, _typeT;

  @override
  void initState() {
    super.initState();
    _script = List.from(widget.scenario.script);
    _grid = generateBaseGrid();
    _tickT = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => setState(() => _tick++),
    );
    _processStep();
  }

  @override
  void dispose() {
    _tickT?.cancel();
    _typeT?.cancel();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _processStep() {
    if (_step >= _script.length) return;
    final s = _script[_step];

    if (s.gridUpdates != null) {
      setState(() {
        for (final u in s.gridUpdates!) {
          final id = u['id'] as int;
          if (u['type'] == 'empty') {
            _grid[id].type = 'empty';
            _grid[id].subtype = null;
          } else {
            _grid[id].type = u['type'] as String;
            if (u['subtype'] != null)
              _grid[id].subtype = u['subtype'] as String;
            if (u['isWorking'] != null)
              _grid[id].isWorking = u['isWorking'] as bool;
          }
        }
      });
    }
    if (s.charStates != null) {
      setState(() {
        for (final e in s.charStates!.entries) {
          final cur = _chars[e.key] ?? CharState();
          _chars[e.key] = cur.copyWith(
            emotion: e.value['emotion'] as String?,
            hasPhone: e.value['hasPhone'] as bool?,
          );
        }
      });
    }
    if (s.text != null && s.type == null)
      _typewriter(s.text!);
    else if (s.text != null)
      setState(() => _displayed = s.text!);
  }

  void _typewriter(String text) {
    _typeT?.cancel();
    setState(() {
      _typing = true;
      _displayed = '';
    });
    int i = 0;
    _typeT = Timer.periodic(const Duration(milliseconds: 30), (t) {
      if (i < text.length) {
        setState(() => _displayed += text[i++]);
      } else {
        t.cancel();
        setState(() => _typing = false);
      }
    });
  }

  void _advance() {
    if (_step >= _script.length) return;
    final s = _script[_step];
    if (_typing && s.text != null) {
      _typeT?.cancel();
      setState(() {
        _displayed = s.text!;
        _typing = false;
      });
      return;
    }
    if (s.type == 'input') return;
    if (_feedback != null) {
      widget.onClose();
      return;
    }
    if (_step < _script.length - 1) {
      setState(() => _step++);
      _processStep();
    }
  }

  Future<void> _send(String msg) async {
    if (_thinking || msg.trim().isEmpty) return;
    final sessionSnapshot = KlikSessionGuard.capture();
    setState(() => _thinking = true);
    final hist = [..._history, MsgData(role: 'player', text: msg)];
    setState(() => _history = hist);

    final res = await widget.evaluateAI(
      widget.scenario.npc.name,
      widget.scenario.category,
      hist,
      msg,
    );
    if (!mounted ||
        res['staleSessionRejected'] == true ||
        !KlikSessionGuard.isStillValid(sessionSnapshot)) {
      return;
    }
    widget.onComplete(
      (res['zenChange'] as int? ?? 0),
      (res['influenceChange'] as int? ?? 0),
    );

    final reply = res['npcReply'] as String?;
    if (reply != null) {
      setState(() {
        _script = [
          ..._script.sublist(0, _step + 1),
          ScriptStep(speaker: widget.scenario.npc.id, text: reply),
          const ScriptStep(type: 'input', options: []),
        ];
        _step++;
        _thinking = false;
      });
      _processStep();
    } else {
      setState(() {
        _feedback = res;
        _thinking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_step >= _script.length) return const SizedBox.shrink();
    final s = _script[_step];
    final speaker = s.speaker != null ? kNpc[s.speaker] : null;

    return Material(
      color: const Color(0xFF0f172a).withOpacity(0.97),
      child: SafeArea(
        child: Column(
          children: [
            // ── header
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'SCENARIO MODE',
                        style: TextStyle(
                          color: Color(0xFF22d3ee),
                          fontWeight: FontWeight.w900,
                          fontSize: 11,
                          letterSpacing: 2,
                        ),
                      ),
                      Text(
                        widget.scenario.title,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  GestureDetector(
                    onTap: widget.onClose,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1e293b),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ── iso grid (smaller variant)
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: IsoGrid(
                        grid: _grid,
                        tick: _tick,
                        charStates: _chars,
                        speakerSubtype: s.speaker,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ── dialogue area
            Padding(
              padding: const EdgeInsets.all(16),
              child: _feedback != null
                  ? _feedbackCard()
                  : s.type == 'input'
                  ? _inputCard(s)
                  : GestureDetector(
                      onTap: _advance,
                      child: _dialogCard(s, speaker),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _feedbackCard() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xFF1e293b),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: const Color(0xFF22c55e), width: 2),
    ),
    child: Column(
      children: [
        const Icon(Icons.check_circle, color: Color(0xFF22c55e), size: 36),
        const SizedBox(height: 12),
        const Text(
          'COMPLETE',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            color: Colors.white,
            fontSize: 18,
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '"${_feedback!['feedback']}"',
          style: const TextStyle(
            color: Color(0xFF94a3b8),
            fontStyle: FontStyle.italic,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: widget.onClose,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF16a34a),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Return',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _inputCard(ScriptStep s) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: const Color(0xFF1e293b),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: const Color(0xFF6366f1), width: 2),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'YOUR RESPONSE',
          style: TextStyle(
            color: Color(0xFF818cf8),
            fontWeight: FontWeight.w900,
            fontSize: 10,
            letterSpacing: 2,
          ),
        ),
        const SizedBox(height: 12),
        if (s.options != null)
          ...s.options!.map(
            (o) => GestureDetector(
              onTap: _thinking ? null : () => _send(o),
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF0f172a),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: Text(
                  o,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inputCtrl,
                enabled: !_thinking,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) {
                    _send(v);
                    _inputCtrl.clear();
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Type custom reply...',
                  hintStyle: const TextStyle(color: Color(0xFF64748b)),
                  filled: true,
                  fillColor: const Color(0xFF0f172a),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _thinking
                  ? null
                  : () {
                      if (_inputCtrl.text.trim().isNotEmpty) {
                        _send(_inputCtrl.text);
                        _inputCtrl.clear();
                      }
                    },
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF4f46e5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _thinking
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send, color: Colors.white, size: 20),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _dialogCard(ScriptStep s, NpcType? speaker) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 16),
    decoration: BoxDecoration(
      color: const Color(0xFF1e293b).withOpacity(0.95),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: const Color(0xFF334155)),
    ),
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        if (speaker != null)
          Positioned(
            top: -22,
            left: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF1e293b),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: speaker.color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    speaker.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _displayed,
              style: TextStyle(
                color: s.action != null && speaker == null
                    ? const Color(0xFF67e8f9)
                    : Colors.white,
                fontSize: 16,
                fontStyle: s.action != null && speaker == null
                    ? FontStyle.italic
                    : FontStyle.normal,
                height: 1.5,
              ),
            ),
            if (!_typing) ...[
              const SizedBox(height: 10),
              const Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    'Continue',
                    style: TextStyle(
                      color: Color(0xFF64748b),
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                  SizedBox(width: 4),
                  Icon(Icons.arrow_forward, size: 13, color: Color(0xFF64748b)),
                ],
              ),
            ],
          ],
        ),
      ],
    ),
  );
}

// ============================================================
// CHAT CARD (draggable dialog window)
// ============================================================

class ChatCard extends StatefulWidget {
  final DialogData dialog;
  final void Function(String) onSend;
  final void Function(String) onSelectCategory;
  final VoidCallback onClose, bringToFront;
  final void Function(Offset) updatePosition;
  final int zIndex;

  const ChatCard({
    super.key,
    required this.dialog,
    required this.onSend,
    required this.onSelectCategory,
    required this.onClose,
    required this.bringToFront,
    required this.updatePosition,
    required this.zIndex,
  });
  @override
  State<ChatCard> createState() => _ChatCardState();
}

class _ChatCardState extends State<ChatCard> {
  final _ctrl = TextEditingController();
  Offset _rel = Offset.zero;
  final _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ChatCard old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients)
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (d) {
        widget.bringToFront();
        _rel = d.globalPosition - widget.dialog.position;
      },
      onPanUpdate: (d) => widget.updatePosition(d.globalPosition - _rel),
      onTapDown: (_) => widget.bringToFront(),
      child: SizedBox(
        width: 300,
        child: Material(
          color: Colors.transparent,
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1e293b),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF334155)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.5),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            clipBehavior: Clip.hardEdge,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // header
                Container(
                  color: const Color(0xFF334155).withOpacity(0.5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: widget.dialog.npc.color,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(
                              _icon(widget.dialog.npc.id),
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            widget.dialog.npc.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      GestureDetector(
                        onTap: widget.onClose,
                        child: const Icon(
                          Icons.close,
                          size: 18,
                          color: Color(0xFF94a3b8),
                        ),
                      ),
                    ],
                  ),
                ),

                // body
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: !widget.dialog.hasSelectedCategory
                        ? _categoryGrid()
                        : _messages(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _categoryGrid() => GridView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 2,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      childAspectRatio: 2.2,
    ),
    itemCount: kCategories.length,
    itemBuilder: (_, i) {
      final e = kCategories.entries.elementAt(i);
      return GestureDetector(
        onTap: () => widget.onSelectCategory(e.key),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF0f172a),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: Center(
            child: Text(
              e.value,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    },
  );

  Widget _messages() => Column(
    children: [
      Flexible(
        child: ListView(
          controller: _scrollCtrl,
          shrinkWrap: true,
          children: [
            ...widget.dialog.messages.map(
              (m) => Align(
                alignment: m.role == 'player'
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  constraints: const BoxConstraints(maxWidth: 230),
                  decoration: BoxDecoration(
                    color: m.role == 'player'
                        ? const Color(0xFF4f46e5)
                        : const Color(0xFF334155),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    m.text,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
            if (widget.dialog.isTyping)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Typing...',
                  style: TextStyle(
                    color: Color(0xFF64748b),
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
          ],
        ),
      ),
      if (!widget.dialog.resolved) ...[
        const SizedBox(height: 8),
        ...widget.dialog.options.map(
          (o) => GestureDetector(
            onTap: () => widget.onSend(o),
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xFF0f172a),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Text(
                o,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                onSubmitted: (v) {
                  if (v.trim().isNotEmpty) {
                    widget.onSend(v);
                    _ctrl.clear();
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Custom reply...',
                  hintStyle: const TextStyle(
                    color: Color(0xFF64748b),
                    fontSize: 12,
                  ),
                  filled: true,
                  fillColor: const Color(0xFF0f172a),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () {
                final v = _ctrl.text;
                if (v.trim().isNotEmpty) {
                  widget.onSend(v);
                  _ctrl.clear();
                }
              },
              child: Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: const Color(0xFF4f46e5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.send, size: 16, color: Colors.white),
              ),
            ),
          ],
        ),
      ],
    ],
  );

  IconData _icon(String id) {
    switch (id) {
      case 'coworker':
        return Icons.people;
      case 'friend':
        return Icons.favorite;
      case 'manager':
        return Icons.work;
      case 'hr':
        return Icons.verified_user;
      case 'boss':
        return Icons.star;
      default:
        return Icons.person;
    }
  }
}

// ============================================================
// MAIN APP
// ============================================================

class ResetApp extends StatelessWidget {
  const ResetApp({super.key});
  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'Roboto',
      useMaterial3: true,
    ),
    child: const AppShell(),
  );
}

// ============================================================
// APP SHELL
// ============================================================

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  String _mode = 'menu'; // menu | narrative | scenario
  ScenarioData? _cinematic;
  double _zen = 50;
  int _influence = 100, _score = 0, _dayCount = 1;
  bool _isOnBreak = false;
  String _activeTool = 'cursor';
  double _tick = 0;
  String _gameState = 'playing';
  int _zCtr = 100;
  late List<GridPlot> _grid;
  List<DialogData> _dialogs = [];
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _grid = _buildGrid();
    _startTick();
  }

  void _startTick() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (_mode == 'menu' || _gameState != 'playing' || _cinematic != null)
        return;
      setState(() {
        _tick++;
        if (math.Random().nextDouble() < 0.01) _spawnEvent();
      });
    });
  }

  void _spawnEvent() {
    final workers = _grid
        .where((p) => p.subtype != null && !p.hasEvent)
        .toList();
    if (workers.isEmpty) return;
    final t = workers[math.Random().nextInt(workers.length)];
    t.hasEvent = true;
  }

  List<GridPlot> _buildGrid() {
    final g = generateBaseGrid();
    final slots = [39, 42, 45, 75, 78, 81, 111, 114, 117]..shuffle();
    final ids = kNpc.keys.toList();
    for (int i = 0; i < ids.length; i++) {
      if (i < slots.length) {
        g[slots[i]].type = 'worker';
        g[slots[i]].subtype = ids[i];
        g[slots[i]].isWorking = true;
      }
    }
    return g;
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }

  void _rewards(int z, int inf) {
    setState(() {
      _zen = (_zen + z).clamp(0, 100).toDouble();
      _influence = (_influence + inf).clamp(0, 9999);
      if (z > 0) _score += z * 10;
      if (_zen >= 100)
        _gameState = 'won';
      else if (_zen <= 0)
        _gameState = 'lost';
    });
  }

  void _plotTap(int idx) {
    final plot = _grid[idx];
    if (_activeTool != 'cursor' || plot.subtype == null) return;
    if (_dialogs.any((d) => d.plotId == idx)) return;

    final npcId = plot.subtype!;
    final npc = kNpc[npcId]!;
    final requiresCat = npcId == 'coworker' || npcId == 'friend';
    final off = (_dialogs.length % 5) * 22.0;

    String? cat;
    List<MsgData> msgs = [];
    List<String> opts = [];
    bool hasCat = false;

    if (!requiresCat) {
      final keys = kPrompts[npcId]!.keys.toList();
      cat = keys[math.Random().nextInt(keys.length)];
      final prompt = kPrompts[npcId]![cat]![0];
      msgs = [MsgData(role: 'npc', text: prompt['text'] as String)];
      opts = List<String>.from(prompt['options'] as List);
      hasCat = true;
    }

    setState(() {
      _zCtr++;
      _dialogs = [
        ..._dialogs,
        DialogData(
          id: DateTime.now().millisecondsSinceEpoch + idx,
          plotId: idx,
          npc: npc,
          category: cat,
          messages: msgs,
          options: opts,
          hasSelectedCategory: hasCat,
          position: Offset(80 + off, 160 + off),
          zIndex: _zCtr,
        ),
      ];
      plot.hasEvent = false;
    });
  }

  Future<void> _dialogSend(int did, String msg) async {
    final idx = _dialogs.indexWhere((d) => d.id == did);
    if (idx < 0) return;
    final dlg = _dialogs[idx];
    final sessionSnapshot = KlikSessionGuard.capture();

    setState(() {
      _dialogs = _dialogs
          .map(
            (d) => d.id == did
                ? d.copyWith(
                    isTyping: true,
                    messages: [
                      ...d.messages,
                      MsgData(role: 'player', text: msg),
                    ],
                    options: [],
                  )
                : d,
          )
          .toList();
    });

    final res = await callAI(
      dlg.npc.name,
      dlg.category ?? '',
      dlg.messages,
      msg,
    );
    if (!mounted ||
        res['staleSessionRejected'] == true ||
        !KlikSessionGuard.isStillValid(sessionSnapshot)) {
      return;
    }
    _rewards(
      res['zenChange'] as int? ?? 0,
      res['influenceChange'] as int? ?? 0,
    );

    if (res['action'] == 'resign')
      setState(() => _gameState = 'resigned');
    else if (res['action'] == 'remove')
      setState(() {
        _grid[dlg.plotId].type = 'empty';
        _grid[dlg.plotId].subtype = null;
      });

    final reply = res['npcReply'] as String?;
    setState(() {
      _dialogs = _dialogs
          .map(
            (d) => d.id != did
                ? d
                : d.copyWith(
                    isTyping: false,
                    resolved: reply == null,
                    feedback: res,
                    messages: reply != null
                        ? [...d.messages, MsgData(role: 'npc', text: reply)]
                        : d.messages,
                    options: [],
                  ),
          )
          .toList();
    });
  }

  void _bringToFront(int did) {
    setState(() {
      _zCtr++;
      _dialogs = _dialogs
          .map((d) => d.id == did ? d.copyWith(zIndex: _zCtr) : d)
          .toList();
    });
  }

  // ────────────────────────────────────────────────────────────
  // BUILD
  // ────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (_mode == 'menu') return _menu();
    return Scaffold(
      backgroundColor: const Color(0xFF0f172a),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            children: [
              _header(),
              if (_mode == 'narrative') Expanded(child: _narrativeGrid()),
              if (_mode == 'scenario') Expanded(child: _scenarioList()),
            ],
          ),

          // Dialog cards sorted by z-index
          ...(_dialogs.toList()..sort((a, b) => a.zIndex.compareTo(b.zIndex)))
              .map(
                (d) => Positioned(
                  left: d.position.dx,
                  top: d.position.dy,
                  child: ChatCard(
                    key: ValueKey(d.id),
                    dialog: d,
                    onSend: (m) => _dialogSend(d.id, m),
                    onSelectCategory: (cid) {
                      final p = kPrompts[d.npc.id]?[cid]?[0];
                      if (p == null) return;
                      setState(() {
                        _dialogs = _dialogs
                            .map(
                              (dlg) => dlg.id != d.id
                                  ? dlg
                                  : dlg.copyWith(
                                      category: cid,
                                      hasSelectedCategory: true,
                                      messages: [
                                        MsgData(
                                          role: 'npc',
                                          text: p['text'] as String,
                                        ),
                                      ],
                                      options: List<String>.from(
                                        p['options'] as List,
                                      ),
                                    ),
                            )
                            .toList();
                      });
                    },
                    onClose: () => setState(
                      () => _dialogs = _dialogs
                          .where((dlg) => dlg.id != d.id)
                          .toList(),
                    ),
                    bringToFront: () => _bringToFront(d.id),
                    updatePosition: (pos) => setState(() {
                      _dialogs = _dialogs
                          .map(
                            (dlg) => dlg.id != d.id
                                ? dlg
                                : dlg.copyWith(position: pos),
                          )
                          .toList();
                    }),
                    zIndex: d.zIndex,
                  ),
                ),
              ),

          // Cinematic player
          if (_cinematic != null)
            Positioned.fill(
              child: CinematicPlayer(
                scenario: _cinematic!,
                onClose: () => setState(() => _cinematic = null),
                evaluateAI: callAI,
                onComplete: _rewards,
              ),
            ),

          // Game over overlay
          if (_gameState != 'playing') _gameOverOverlay(),
        ],
      ),
    );
  }

  // ── Menu ──────────────────────────────────────────────────
  Widget _menu() => Scaffold(
    backgroundColor: const Color(0xFF0f172a),
    body: Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ShaderMask(
            shaderCallback: (b) => const LinearGradient(
              colors: [Color(0xFF818cf8), Color(0xFF22d3ee)],
            ).createShader(b),
            child: const Text(
              'R E S E T',
              style: TextStyle(
                fontSize: 60,
                fontWeight: FontWeight.w900,
                color: Colors.white,
                letterSpacing: 6,
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Workplace Simulator: Navigate the corporate grind.',
            style: TextStyle(color: Color(0xFF94a3b8), fontSize: 13),
          ),
          const SizedBox(height: 40),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _menuBtn(
                'Free Roam',
                'Survive the daily shift.',
                const Color(0xFF818cf8),
                () => setState(() => _mode = 'narrative'),
              ),
              const SizedBox(width: 20),
              _menuBtn(
                'Scenarios',
                'High-stakes crises.',
                const Color(0xFF22d3ee),
                () => setState(() => _mode = 'scenario'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _menuBtn(String t, String sub, Color acc, VoidCallback fn) =>
      GestureDetector(
        onTap: fn,
        child: Container(
          width: 156,
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: const Color(0xFF1e293b),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFF334155)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                sub,
                style: const TextStyle(fontSize: 11, color: Color(0xFF94a3b8)),
              ),
            ],
          ),
        ),
      );

  // ── Header bar ────────────────────────────────────────────
  Widget _header() => Container(
    color: const Color(0xFF1e293b),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: SafeArea(
      bottom: false,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => setState(() => _mode = 'menu'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'R E S E T',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      'DAY $_dayCount',
                      style: const TextStyle(
                        fontSize: 9,
                        color: Color(0xFF94a3b8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF4f46e5),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.emoji_events,
                      size: 13,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$_score',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Row(
            children: [
              // Zen bar
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MENTAL ZEN',
                    style: TextStyle(
                      fontSize: 7,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF94a3b8),
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(
                        Icons.favorite,
                        size: 12,
                        color: Color(0xFFef4444),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 80,
                        height: 6,
                        decoration: BoxDecoration(
                          color: const Color(0xFF334155),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: FractionallySizedBox(
                          widthFactor: _zen / 100,
                          alignment: Alignment.centerLeft,
                          child: Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFFef4444),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(width: 16),
              Row(
                children: [
                  const Icon(Icons.bolt, size: 13, color: Color(0xFFF59e0b)),
                  const SizedBox(width: 3),
                  Text(
                    '$_influence',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ),
  );

  // ── Narrative grid ────────────────────────────────────────
  Widget _narrativeGrid() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            // Tool strip
            Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF1e293b),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ToolBtn(
                    active: _activeTool == 'cursor',
                    icon: Icons.message_outlined,
                    label: 'Talk',
                    onTap: () => setState(() => _activeTool = 'cursor'),
                  ),
                  const SizedBox(width: 8),
                  ToolBtn(
                    active: _isOnBreak,
                    isGreen: true,
                    icon: Icons.weekend_outlined,
                    label: 'Rest',
                    onTap: () => setState(() => _isOnBreak = !_isOnBreak),
                  ),
                  const SizedBox(width: 8),
                  ToolBtn(
                    icon: Icons.refresh,
                    label: 'Menu',
                    onTap: () => setState(() => _mode = 'menu'),
                  ),
                ],
              ),
            ),

            // Grid
            IsoGrid(
              grid: _grid,
              tick: _tick,
              isOnBreak: _isOnBreak,
              onTap: _plotTap,
            ),
          ],
        ),
      ),
    ),
  );

  // ── Scenario list ─────────────────────────────────────────
  Widget _scenarioList() => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Crisis Center',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 16),
        ...kScenarios.map(
          (sc) => GestureDetector(
            onTap: () => setState(() => _cinematic = sc),
            child: Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF1e293b),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: const Color(0xFF334155)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: sc.npc.color,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _npcIcon(sc.npc.id),
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sc.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          sc.description,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF94a3b8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  // ── Game over overlay ─────────────────────────────────────
  Widget _gameOverOverlay() => Container(
    color: const Color(0xFF0f172a).withOpacity(0.92),
    child: Center(
      child: Container(
        margin: const EdgeInsets.all(32),
        padding: const EdgeInsets.all(36),
        decoration: BoxDecoration(
          color: const Color(0xFF1e293b),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF334155)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _gameState.toUpperCase(),
              style: const TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => setState(() {
                  _gameState = 'playing';
                  _zen = 50;
                  _influence = 100;
                  _score = 0;
                  _grid = _buildGrid();
                  _dialogs = [];
                }),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF4f46e5),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Restart Simulation',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  IconData _npcIcon(String id) {
    switch (id) {
      case 'coworker':
        return Icons.people;
      case 'friend':
        return Icons.favorite;
      case 'manager':
        return Icons.work;
      case 'hr':
        return Icons.verified_user;
      case 'boss':
        return Icons.star;
      default:
        return Icons.person;
    }
  }
}
