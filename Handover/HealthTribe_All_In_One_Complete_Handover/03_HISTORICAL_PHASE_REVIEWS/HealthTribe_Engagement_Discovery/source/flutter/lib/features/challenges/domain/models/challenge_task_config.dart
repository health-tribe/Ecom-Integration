import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';

/// Describes the daily check-in interaction pattern for a challenge.
enum ChallengeTaskKind {
  /// Multi-slot daily checklist (e.g., KLIK Your Meal: Breakfast, Lunch, Dinner).
  multiSlotChecklist,

  /// Biometric / sensor-synced daily goal (e.g., 10k steps, running distance, stairs).
  biometricSync,

  /// Single daily proof / habit check-in (e.g., video/photo proof or guided task).
  proofAction,
}

/// Supported biometric metrics for [ChallengeTaskKind.biometricSync].
enum ChallengeBiometricMetric {
  steps,
  distanceKm,
  flightsClimbed,
}

/// A single required daily slot inside a [ChallengeTaskKind.multiSlotChecklist] challenge.
@immutable
class ChallengeTaskSlot {
  final String id;
  final String title;
  final String timeWindowHint;
  final NutritionMealType? mealType;
  final String? svgAsset;
  final IconData icon;
  final Color accentColor;
  final bool isRequired;

  const ChallengeTaskSlot({
    required this.id,
    required this.title,
    required this.timeWindowHint,
    this.mealType,
    this.svgAsset,
    required this.icon,
    required this.accentColor,
    this.isRequired = true,
  });
}

/// Dynamic task configuration resolved from a [DiscoverChallenge] so the
/// `+` daily check-in page adapts cleanly to any challenge or task type.
@immutable
class ChallengeTaskConfig {
  final ChallengeTaskKind kind;
  final String headerTitle;
  final String taskHeadline;
  final String taskDescription;
  final List<ChallengeTaskSlot> slots;
  final ChallengeBiometricMetric? biometricMetric;
  final double? dailyTargetValue;
  final String? dailyTargetUnit;
  final bool allowVoiceAndSearchFallback;

  const ChallengeTaskConfig({
    required this.kind,
    required this.headerTitle,
    required this.taskHeadline,
    required this.taskDescription,
    this.slots = const [],
    this.biometricMetric,
    this.dailyTargetValue,
    this.dailyTargetUnit,
    this.allowVoiceAndSearchFallback = true,
  });

  /// Required daily meal slots for KLIK Your Meal (Breakfast, Lunch, Dinner — no Snacks).
  static const List<ChallengeTaskSlot> klikMealSlots = [
    ChallengeTaskSlot(
      id: 'breakfast',
      title: 'Breakfast',
      timeWindowHint: '7:00 – 11:00 AM',
      mealType: NutritionMealType.breakfast,
      svgAsset: 'assets/images/breakfast.svg',
      icon: Icons.wb_twilight_rounded,
      accentColor: Color(0xFFF59E0B),
    ),
    ChallengeTaskSlot(
      id: 'lunch',
      title: 'Lunch',
      timeWindowHint: '12:00 – 3:30 PM',
      mealType: NutritionMealType.lunch,
      svgAsset: 'assets/images/Lunch.svg',
      icon: Icons.wb_sunny_rounded,
      accentColor: Color(0xFF14AE5C),
    ),
    ChallengeTaskSlot(
      id: 'dinner',
      title: 'Dinner',
      timeWindowHint: '6:30 – 10:30 PM',
      mealType: NutritionMealType.dinner,
      svgAsset: 'assets/images/dinner.svg',
      icon: Icons.nights_stay_rounded,
      accentColor: Color(0xFF6366F1),
    ),
  ];

  static const Set<NutritionMealType> requiredMealTypes = {
    NutritionMealType.breakfast,
    NutritionMealType.lunch,
    NutritionMealType.dinner,
  };

  /// Returns true if raw challenge fields represent a KLIK / meal-logging challenge.
  static bool isMealText(
    String id, {
    String title = '',
    String category = '',
    List<String> tags = const [],
  }) {
    final lId = id.toLowerCase();
    final lTitle = title.toLowerCase();
    final lCat = category.toLowerCase();
    final lTags = tags.map((t) => t.toLowerCase()).toList();
    return lId.contains('meal') ||
        lId.contains('snap') ||
        lId.contains('klik') ||
        lTitle.contains('meal') ||
        lTitle.contains('snap') ||
        lTitle.contains('klik') ||
        lTitle.contains('nutrition') ||
        lCat.contains('nutrition') ||
        lTags.any((t) => t.contains('nutrition') || t.contains('klik'));
  }

  /// Returns true if [challenge] represents a KLIK / meal-logging challenge.
  static bool isMealChallenge(DiscoverChallenge challenge) {
    if (challenge.hasOfficialExperience) {
      return challenge.activitySourceTypes.contains('NUTRITION_DIARY') ||
          challenge.experienceHint == 'MEAL';
    }
    return isMealText(
      challenge.id,
      title: challenge.title,
      category: challenge.category,
      tags: challenge.tags,
    );
  }

  /// Returns true when the provided challenge metadata represents a running challenge.
  static bool isRunningText(
    String id, {
    String title = '',
    String category = '',
    List<String> tags = const [],
  }) {
    final lowerId = id.toLowerCase();
    final lowerTitle = title.toLowerCase();
    final lowerCat = category.toLowerCase();
    final lowerTags = tags.map((t) => t.toLowerCase()).toList();
    return lowerId.contains('running') ||
        lowerId.contains('run') ||
        lowerTitle.contains('running') ||
        lowerTitle.contains('run') ||
        lowerCat.contains('running') ||
        lowerTags.contains('running');
  }

  static bool isRunningChallenge(DiscoverChallenge challenge) {
    if (challenge.hasOfficialExperience) return false;
    return isRunningText(
      challenge.id,
      title: challenge.title,
      category: challenge.category,
      tags: challenge.tags,
    );
  }

  /// Returns true when the provided challenge metadata represents a stair-climbing challenge.
  static bool isStairText(
    String id, {
    String title = '',
    String category = '',
    List<String> tags = const [],
  }) {
    final lowerId = id.toLowerCase();
    final lowerTitle = title.toLowerCase();
    final lowerCat = category.toLowerCase();
    final lowerTags = tags.map((t) => t.toLowerCase()).toList();
    return lowerId.contains('stair') ||
        lowerTitle.contains('stair') ||
        lowerCat.contains('stair') ||
        lowerTags.contains('stair') ||
        lowerTags.contains('stairs');
  }

  static bool isStairChallenge(DiscoverChallenge challenge) {
    return isStairText(
      challenge.id,
      title: challenge.title,
      category: challenge.category,
      tags: challenge.tags,
    );
  }

  /// Returns true when the provided challenge metadata represents a step/walking challenge.
  static bool isStepText(
    String id, {
    String title = '',
    String category = '',
    List<String> tags = const [],
  }) {
    if (isStairText(id, title: title, category: category, tags: tags)) {
      return false;
    }
    final lowerId = id.toLowerCase();
    final lowerTitle = title.toLowerCase();
    final lowerCat = category.toLowerCase();
    final lowerTags = tags.map((t) => t.toLowerCase()).toList();
    return lowerId.contains('step') ||
        lowerId.contains('walk') ||
        lowerId.contains('10k') ||
        lowerTitle.contains('step') ||
        lowerTitle.contains('walk') ||
        lowerTitle.contains('10k') ||
        lowerCat.contains('step') ||
        lowerCat.contains('walk') ||
        lowerTags.contains('steps') ||
        lowerTags.contains('walking');
  }

  static bool isStepChallenge(DiscoverChallenge challenge) {
    if (challenge.hasOfficialExperience) {
      return challenge.activitySourceTypes.contains('STEP_COUNT') ||
          challenge.experienceHint == 'STEPS';
    }
    return isStepText(
      challenge.id,
      title: challenge.title,
      category: challenge.category,
      tags: challenge.tags,
    );
  }

  /// Parses challenge duration day count from strings like `"30 Days"`, `"2 Weeks"`, or `"14d"`.
  static int parseDurationDays(String? duration, {int fallback = 14}) {
    if (duration == null || duration.trim().isEmpty) return fallback;
    final lower = duration.toLowerCase();
    final match = RegExp(r'(\d+)').firstMatch(lower);
    if (match == null) return fallback;
    final value = int.tryParse(match.group(1) ?? '');
    if (value == null || value <= 0) return fallback;
    if (lower.contains('week')) return value * 7;
    if (lower.contains('month')) return value * 30;
    return value;
  }

  /// Exposes step target parsing from challenge title/target label.
  static int parseDailyStepsTarget(String? text, {int fallback = 10000}) {
    if (text == null || text.trim().isEmpty) return fallback;
    return _parseTargetSteps(text, fallback: fallback);
  }

  /// Resolves a dynamic [ChallengeTaskConfig] for any [DiscoverChallenge].
  factory ChallengeTaskConfig.fromChallenge(DiscoverChallenge challenge) {
    final id = challenge.id.toLowerCase();
    final title = challenge.title.toLowerCase();
    final cat = challenge.category.toLowerCase();
    final tags = challenge.tags.map((t) => t.toLowerCase()).toList();

    if (isMealChallenge(challenge)) {
      return ChallengeTaskConfig(
        kind: ChallengeTaskKind.multiSlotChecklist,
        headerTitle: 'KLIK your meals',
        taskHeadline: 'Snap Breakfast, Lunch & Dinner',
        taskDescription:
            challenge.progressPromptText?.trim().isNotEmpty == true
                ? challenge.progressPromptText!.trim()
                : 'Snap all 3 daily meals to verify today.',
        slots: klikMealSlots,
        allowVoiceAndSearchFallback: false,
      );
    }

    if (isStairChallenge(challenge)) {
      final parsedFloors = _parsePositiveNumber(title, fallback: 12);
      return ChallengeTaskConfig(
        kind: ChallengeTaskKind.biometricSync,
        headerTitle: challenge.title.isNotEmpty ? challenge.title : 'Stair Challenge',
        taskHeadline: 'Climb ${parsedFloors.round()} floors today',
        taskDescription: challenge.description.isNotEmpty
            ? challenge.description
            : 'Sync your climbed floors and share your daily progress.',
        biometricMetric: ChallengeBiometricMetric.flightsClimbed,
        dailyTargetValue: parsedFloors,
        dailyTargetUnit: 'floors',
      );
    }

    if (isRunningChallenge(challenge)) {
      final parsedKm = _parseRunningKm(title, fallback: 5.0);
      return ChallengeTaskConfig(
        kind: ChallengeTaskKind.biometricSync,
        headerTitle: challenge.title.isNotEmpty ? challenge.title : 'Running Challenge',
        taskHeadline: 'Complete ${parsedKm.toStringAsFixed(1)} km today',
        taskDescription: challenge.description.isNotEmpty
            ? challenge.description
            : 'Track your daily run and post proof to keep your streak alive.',
        biometricMetric: ChallengeBiometricMetric.distanceKm,
        dailyTargetValue: parsedKm,
        dailyTargetUnit: 'km',
      );
    }

    final isStep = id.contains('step') ||
        id.contains('walk') ||
        id.contains('10k') ||
        title.contains('step') ||
        title.contains('walk') ||
        title.contains('10k') ||
        cat.contains('step') ||
        cat.contains('walk') ||
        tags.contains('steps') ||
        tags.contains('walking');
    if (isStep) {
      final parsedSteps = _parseTargetSteps(challenge.title);
      return ChallengeTaskConfig(
        kind: ChallengeTaskKind.biometricSync,
        headerTitle: challenge.title.isNotEmpty ? challenge.title : 'Steps Challenge',
        taskHeadline: 'Reach $parsedSteps steps today',
        taskDescription: challenge.description.isNotEmpty
            ? challenge.description
            : 'Sync steps from Health Hub or share your daily walk.',
        biometricMetric: ChallengeBiometricMetric.steps,
        dailyTargetValue: parsedSteps.toDouble(),
        dailyTargetUnit: 'steps',
      );
    }

    final prompt = challenge.progressPromptText?.trim().isNotEmpty == true
        ? challenge.progressPromptText!.trim()
        : (challenge.description.isNotEmpty
            ? challenge.description
            : 'Complete today\'s task and share proof to verify your day.');

    return ChallengeTaskConfig(
      kind: ChallengeTaskKind.proofAction,
      headerTitle: challenge.title.isNotEmpty ? challenge.title : 'Daily Challenge',
      taskHeadline: 'Today\'s Check-In',
      taskDescription: prompt,
    );
  }

  /// Picks the most likely current meal slot among Breakfast, Lunch, and Dinner
  /// based on the local time of day (never returns Snacks).
  static NutritionMealType suggestedMealTypeForTime(DateTime now) {
    final minutes = now.hour * 60 + now.minute;
    if (minutes < 11 * 60 + 30) {
      return NutritionMealType.breakfast;
    }
    if (minutes < 16 * 60 + 30) {
      return NutritionMealType.lunch;
    }
    return NutritionMealType.dinner;
  }

  /// Counts how many of Breakfast, Lunch, and Dinner have at least one logged entry.
  static int countCompletedMealSlots(
    Map<NutritionMealType, List<NutritionDiaryEntry>> diary,
  ) {
    var count = 0;
    for (final meal in requiredMealTypes) {
      if ((diary[meal] ?? const []).isNotEmpty) {
        count++;
      }
    }
    return count;
  }

  /// Returns true only when Breakfast, Lunch, and Dinner all have entries logged.
  static bool areAllRequiredMealSlotsLogged(
    Map<NutritionMealType, List<NutritionDiaryEntry>> diary,
  ) {
    return countCompletedMealSlots(diary) == requiredMealTypes.length;
  }

  static double _parsePositiveNumber(String title, {required double fallback}) {
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*(?:floor|floors|flight|flights)', caseSensitive: false)
        .firstMatch(title);
    if (match != null) {
      return double.tryParse(match.group(1) ?? '') ?? fallback;
    }
    return fallback;
  }

  static double _parseRunningKm(String title, {required double fallback}) {
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*km', caseSensitive: false).firstMatch(title);
    if (match != null) {
      return double.tryParse(match.group(1) ?? '') ?? fallback;
    }
    return fallback;
  }

  static int _parseTargetSteps(String title, {int fallback = 10000}) {
    final clean = title.replaceAll(',', '');
    final kMatch = RegExp(r'(\d+)\s*k\b', caseSensitive: false).firstMatch(clean);
    if (kMatch != null) {
      final kVal = int.tryParse(kMatch.group(1) ?? '');
      if (kVal != null && kVal > 0) return kVal * 1000;
    }
    final match = RegExp(r'(\d+)\s*(?:steps|daily steps)', caseSensitive: false).firstMatch(clean);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '') ?? fallback;
    }
    final numMatch = RegExp(r'(\d{4,})').firstMatch(clean);
    if (numMatch != null) {
      return int.tryParse(numMatch.group(1) ?? '') ?? fallback;
    }
    return fallback;
  }
}
