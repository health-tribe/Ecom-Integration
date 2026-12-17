import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import 'package:health_tribe_app/core/services/klik/meal_pattern_engine.dart';
import 'package:health_tribe_app/core/services/meal_reminder_service.dart';

enum PersonalizationSuggestionType {
  oneClickRegularMeal('ONE_CLICK_REGULAR_MEAL'),
  recurringPatternReminder('RECURRING_PATTERN_REMINDER'),
  coffeeTimeSuggestion('COFFEE_TIME_SUGGESTION'),
  sundayBreakfastSuggestion('SUNDAY_BREAKFAST_SUGGESTION'),
  personalizedSavedMealCta('PERSONALIZED_SAVED_MEAL_CTA');

  const PersonalizationSuggestionType(this.wireValue);
  final String wireValue;
}

/// Reusable, privacy-safe personalization payload contract prepared for the
/// separately approved Widget & Notification phase.
///
/// Never embeds raw health observations, meal photos, or sensitive PII, and
/// always requires explicit user confirmation before logging a diary record.
class PersonalizationSuggestionPayload {
  const PersonalizationSuggestionPayload({
    required this.suggestionId,
    required this.accountScope,
    required this.suggestionType,
    required this.applicableWindowStartUtc,
    required this.applicableWindowEndUtc,
    required this.expiresAtUtc,
    required this.confidenceScore,
    required this.evidenceCount,
    required this.evidenceClassification,
    required this.actionRoute,
    required this.deduplicationKey,
    required this.dismissalSnoozeKey,
    required this.dismissalSuppressKey,
    this.savedMealId,
    this.savedMealDisplayName,
    this.requiresUserConfirmation = true,
  });

  final String suggestionId;
  final String accountScope;
  final PersonalizationSuggestionType suggestionType;
  final String? savedMealId;
  final String? savedMealDisplayName;
  final DateTime applicableWindowStartUtc;
  final DateTime applicableWindowEndUtc;
  final DateTime expiresAtUtc;
  final double confidenceScore;
  final int evidenceCount;
  final String evidenceClassification;
  final String actionRoute;
  final String deduplicationKey;
  final String dismissalSnoozeKey;
  final String dismissalSuppressKey;
  final bool requiresUserConfirmation;

  Map<String, dynamic> toJson() => {
    'suggestion_id': suggestionId,
    'account_scope': accountScope,
    'suggestion_type': suggestionType.wireValue,
    if (savedMealId != null) 'saved_meal_id': savedMealId,
    if (savedMealDisplayName != null)
      'saved_meal_display_name': savedMealDisplayName,
    'applicable_window_start_utc': applicableWindowStartUtc.toIso8601String(),
    'applicable_window_end_utc': applicableWindowEndUtc.toIso8601String(),
    'expires_at_utc': expiresAtUtc.toIso8601String(),
    'confidence_score': confidenceScore,
    'evidence_count': evidenceCount,
    'evidence_classification': evidenceClassification,
    'action_route': actionRoute,
    'deduplication_key': deduplicationKey,
    'dismissal_handling': {
      'snooze_key': dismissalSnoozeKey,
      'suppress_key': dismissalSuppressKey,
    },
    'requires_user_confirmation': requiresUserConfirmation,
  };
}

/// Gatekeeper evaluating whether a [PersonalizationSuggestionPayload] is
/// eligible for future Widget/Notification dispatch without enabling or
/// scheduling real notifications in Stage 1B.
class WidgetNotificationContract {
  const WidgetNotificationContract._();

  /// Builds a privacy-safe payload from a deterministic [MealPatternSuggestion].
  static PersonalizationSuggestionPayload fromPatternSuggestion(
    MealPatternSuggestion suggestion, {
    DateTime? nowUtc,
  }) {
    final baseUtc = (nowUtc ?? DateTime.now()).toUtc();
    final lowerName = suggestion.foodName.toLowerCase();
    final PersonalizationSuggestionType type;
    if (lowerName.contains('coffee')) {
      type = PersonalizationSuggestionType.coffeeTimeSuggestion;
    } else if (suggestion.targetWeekday == DateTime.sunday &&
        suggestion.mealType.apiValue == 'breakfast') {
      type = PersonalizationSuggestionType.sundayBreakfastSuggestion;
    } else if (suggestion.savedMealId != null) {
      type = PersonalizationSuggestionType.personalizedSavedMealCta;
    } else {
      type = PersonalizationSuggestionType.recurringPatternReminder;
    }

    final windowStart = baseUtc.subtract(const Duration(minutes: 30));
    final windowEnd = baseUtc.add(const Duration(minutes: 60));

    return PersonalizationSuggestionPayload(
      suggestionId: suggestion.suggestionId,
      accountScope: suggestion.accountId,
      suggestionType: type,
      savedMealId: suggestion.savedMealId,
      savedMealDisplayName: suggestion.foodName,
      applicableWindowStartUtc: windowStart,
      applicableWindowEndUtc: windowEnd,
      expiresAtUtc: windowEnd,
      confidenceScore: suggestion.confidence,
      evidenceCount: suggestion.evidenceCount,
      evidenceClassification: suggestion.patternType.wireValue,
      actionRoute: suggestion.savedMealId != null
          ? 'healthtribe://klik/saved-meal/track?id=${Uri.encodeComponent(suggestion.savedMealId!)}'
          : 'healthtribe://klik/voice-log?meal=${Uri.encodeComponent(suggestion.mealType.apiValue)}',
      deduplicationKey:
          '${suggestion.accountId}:${suggestion.deduplicationKey}:${baseUtc.toIso8601String().substring(0, 10)}',
      dismissalSnoozeKey: 'snooze:${suggestion.deduplicationKey}',
      dismissalSuppressKey: 'suppress:${suggestion.deduplicationKey}',
      requiresUserConfirmation: true,
    );
  }

  /// Checks all Engagement, Consent, Support Suppression, Quiet Hours, and
  /// Deduplication invariants before permitting future notification scheduling.
  /// Always returns `isEligible: false` when Engagement master switch is off.
  static Future<({bool isEligible, String reason})> evaluateDispatchGate({
    required PersonalizationSuggestionPayload payload,
    required bool userPersonalizationConsent,
    required bool hasPendingComplaintSuppression,
    required Set<String> alreadyDispatchedKeys,
    DateTime? localNow,
    bool? masterEnabledOverride,
    bool? accountEnabledOverride,
    int quietStartHour = 21,
    int quietEndHour = 8,
  }) async {
    final masterOn =
        masterEnabledOverride ?? EngagementCoordinator.instance.isMasterEnabled;
    if (!masterOn) {
      return (isEligible: false, reason: 'ENGAGEMENT_MASTER_DISABLED');
    }
    final acctOn =
        accountEnabledOverride ??
        EngagementCoordinator.instance.isEnabledForAccount(
          payload.accountScope,
        );
    if (!acctOn) {
      return (isEligible: false, reason: 'ACCOUNT_NOT_ELIGIBLE');
    }
    if (!userPersonalizationConsent) {
      return (isEligible: false, reason: 'USER_CONSENT_MISSING');
    }
    if (hasPendingComplaintSuppression) {
      return (isEligible: false, reason: 'PENDING_COMPLAINT_SUPPRESSED');
    }
    if (alreadyDispatchedKeys.contains(payload.deduplicationKey)) {
      return (isEligible: false, reason: 'DUPLICATE_SUPPRESSED');
    }

    final nowLocal = localNow ?? DateTime.now();
    final hour = nowLocal.hour;
    final inQuietHours = quietStartHour > quietEndHour
        ? (hour >= quietStartHour || hour < quietEndHour)
        : (hour >= quietStartHour && hour < quietEndHour);
    if (inQuietHours) {
      return (isEligible: false, reason: 'QUIET_HOURS_ACTIVE');
    }

    if (nowLocal.toUtc().isAfter(payload.expiresAtUtc)) {
      return (isEligible: false, reason: 'SUGGESTION_EXPIRED');
    }

    // Also respect MealReminderService daily skip markers when applicable.
    final skipped = await MealReminderService.instance.isMealSkipped(
      nowLocal,
      _inferMealTypeFromRoute(payload.actionRoute),
    );
    if (skipped) {
      return (isEligible: false, reason: 'MEAL_SKIPPED_BY_USER');
    }

    return (isEligible: true, reason: 'ELIGIBLE_CONTRACT_ONLY');
  }

  static NutritionMealType _inferMealTypeFromRoute(String route) {
    final uri = Uri.tryParse(route);
    final rawMeal = uri?.queryParameters['meal'] ?? 'snacks';
    return nutritionMealTypeFromValue(rawMeal);
  }
}
