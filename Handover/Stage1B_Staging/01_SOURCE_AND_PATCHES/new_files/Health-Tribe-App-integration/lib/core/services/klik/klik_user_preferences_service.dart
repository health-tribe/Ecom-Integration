import 'package:flutter/foundation.dart';
import 'package:health_tribe_app/core/database/local_cache_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/klik/nutrition_trend_engine.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/services/user_alias_service.dart';

/// Account-scoped preference resolver consolidating existing authoritative
/// sources (`OnboardingService`, `UserAliasService` extended profile,
/// `NutritionService.getGoals`, and `HealthProvider.diseaseProfile`) with
/// account-scoped KliK dietary allergies/exclusions.
///
/// - Never defaults unknown diet preferences to `'omnivore'`.
/// - Never persists guest preferences into shared `local_cache`.
class KlikUserPreferencesService {
  const KlikUserPreferencesService._();

  static const String _storagePrefix = 'klik_user_diet_prefs';
  static UserDietaryPreferences? _guestEphemeral;

  @visibleForTesting
  static Future<OnboardingResult> Function()? testOnboardingLoader;
  @visibleForTesting
  static Future<UserProfileExtended?> Function()? testProfileLoader;
  @visibleForTesting
  static Future<NutritionGoals> Function()? testGoalsLoader;
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function()? testDiseaseProfileLoader;

  /// Clears temporary guest preferences (e.g. on logout or login).
  static void clearGuestState() {
    _guestEphemeral = null;
  }

  /// Resolves unified preferences for [accountId]. When [accountId] is null or
  /// empty (unauthenticated/guest), returns non-persisted ephemeral preferences
  /// with `dietType = 'unspecified'` unless set in the active guest session.
  static Future<UserDietaryPreferences> loadForAccount({
    String? accountId,
    Map<String, dynamic>? diseaseProfile,
    NutritionGoals? goalsOverride,
  }) async {
    final cleanAccount = accountId?.trim();
    if (cleanAccount == null ||
        cleanAccount.isEmpty ||
        cleanAccount == 'local_guest') {
      return _guestEphemeral ??
          UserDietaryPreferences(nutritionGoals: goalsOverride);
    }

    final snapshot = KlikSessionGuard.capture();

    // 1. Account-scoped local KliK preferences / QA overrides
    Map<String, dynamic>? stored;
    try {
      stored = await LocalCacheStore.readMap('$_storagePrefix:$cleanAccount');
    } catch (_) {}
    if (!KlikSessionGuard.isStillValid(snapshot)) {
      return const UserDietaryPreferences();
    }

    var resolved = (stored != null && stored['account_id'] == cleanAccount)
        ? UserDietaryPreferences.fromJson(stored)
        : const UserDietaryPreferences();

    // 2. Onboarding authoritative diet/fitness/health answers
    try {
      final onboarding = await (testOnboardingLoader ?? OnboardingService.getOnboarding)();
      if (!KlikSessionGuard.isStillValid(snapshot)) {
        return const UserDietaryPreferences();
      }
      if (onboarding.success && onboarding.data != null) {
        final data = onboarding.data!;
        final nutritionMap = data['nutrition'];
        if (!resolved.hasConfiguredDiet && nutritionMap is Map) {
          final mapped = _mapOnboardingFoodPref(
            nutritionMap['food_pref']?.toString(),
          );
          if (mapped != null) {
            resolved = resolved.copyWith(dietType: mapped);
          }
        }
        final goalsMap = data['goals'];
        if (resolved.fitnessGoal == null && goalsMap is Map) {
          final fg = goalsMap['fit_goal']?.toString();
          if (fg != null && fg.isNotEmpty) {
            resolved = resolved.copyWith(fitnessGoal: fg);
          }
        }
        final healthMap = data['health'];
        if (healthMap is Map) {
          final rawIssues = healthMap['issues'] ?? healthMap['health_issues'];
          if (rawIssues is List) {
            final filtered = rawIssues
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty && e != 'none_reported')
                .toList();
            if (filtered.isNotEmpty) {
              resolved = resolved.copyWith(
                medicalConditions: {
                  ...resolved.medicalConditions,
                  ...filtered,
                }.toList(),
              );
            }
          }
        }
        final prefAllergies = (nutritionMap is Map) ? nutritionMap['allergies'] : null;
        if (prefAllergies is List) {
          final combinedAllergies = {
            ...resolved.allergies,
            ...prefAllergies.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
          }.toList();
          resolved = resolved.copyWith(
            allergies: combinedAllergies,
            allergenGroups: _extractGroups(
              combinedAllergies,
              resolved.excludedIngredients,
              resolved.allergenGroups,
            ),
          );
        }
      }
    } catch (_) {}

    // 3. Extended profile fallback (fitness goal)
    try {
      if (resolved.fitnessGoal == null) {
        final profile = await (testProfileLoader ?? UserAliasService.getProfile)();
        if (!KlikSessionGuard.isStillValid(snapshot)) {
          return const UserDietaryPreferences();
        }
        if (profile != null && profile.fitnessGoal != FitnessGoal.unknown) {
          resolved = resolved.copyWith(fitnessGoal: profile.fitnessGoal.apiValue);
        }
      }
    } catch (_) {}

    // 4. Authoritative disease profile (if available via HealthProvider / API)
    try {
      final dp = diseaseProfile ?? await testDiseaseProfileLoader?.call();
      if (dp != null && dp.isNotEmpty) {
        final extraConditions = <String>{...resolved.medicalConditions};
        final extraAllergies = <String>{...resolved.allergies};
        for (final key in ['conditions', 'diseases', 'health_issues']) {
          final val = dp[key];
          if (val is List) {
            extraConditions.addAll(
              val.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
            );
          }
        }
        final rawAllergies = dp['allergies'];
        if (rawAllergies is List) {
          extraAllergies.addAll(
            rawAllergies.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
          );
        }
        resolved = resolved.copyWith(
          medicalConditions: extraConditions.toList(),
          allergies: extraAllergies.toList(),
          allergenGroups: _extractGroups(
            extraAllergies,
            resolved.excludedIngredients,
            resolved.allergenGroups,
          ),
        );
      }
    } catch (_) {}

    // 5. Nutrition goals
    try {
      final goals =
          goalsOverride ?? await (testGoalsLoader ?? NutritionService.getGoals)();
      if (!KlikSessionGuard.isStillValid(snapshot)) {
        return const UserDietaryPreferences();
      }
      if (goals.hasAnyTarget) {
        resolved = resolved.copyWith(nutritionGoals: goals);
      }
    } catch (_) {}

    return resolved;
  }

  /// Persists preferences strictly under authenticated [accountId].
  /// Guest sessions update only in-memory ephemeral state to avoid cross-user
  /// disk pollution.
  static Future<UserDietaryPreferences> saveForAccount({
    String? accountId,
    required UserDietaryPreferences preferences,
  }) async {
    final normalizedGroups = _extractGroups(
      preferences.allergies,
      preferences.excludedIngredients,
      preferences.allergenGroups,
    );
    final normalized = preferences.copyWith(allergenGroups: normalizedGroups);

    final clean = accountId?.trim();
    if (clean == null || clean.isEmpty || clean == 'local_guest') {
      _guestEphemeral = normalized;
      return normalized;
    }

    final snapshot = KlikSessionGuard.capture();
    if (snapshot.accountId != null &&
        snapshot.accountId!.trim().isNotEmpty &&
        snapshot.accountId!.trim() != clean) {
      throw StateError('Authenticated account mismatch saving preferences.');
    }

    await LocalCacheStore.writeMap('$_storagePrefix:$clean', {
      'account_id': clean,
      ...normalized.toJson(),
    });
    return normalized;
  }

  static Set<AllergenGroup> _extractGroups(
    Iterable<String> allergies,
    Iterable<String> exclusions,
    Set<AllergenGroup> existing,
  ) {
    final groups = <AllergenGroup>{...existing};
    for (final raw in [...allergies, ...exclusions]) {
      final g = AllergenGroup.fromToken(raw);
      if (g != null) groups.add(g);
    }
    return groups;
  }

  static String? _mapOnboardingFoodPref(String? raw) {
    final clean = raw?.trim().toLowerCase() ?? '';
    return switch (clean) {
      'vegetarian' => 'vegetarian',
      'vegetarian_with_eggs' || 'eggetarian' => 'eggetarian',
      'meat_poultry' || 'omnivore' || 'non_vegetarian' || 'non-vegetarian' => 'omnivore',
      'vegan' => 'vegan',
      _ => null,
    };
  }
}
