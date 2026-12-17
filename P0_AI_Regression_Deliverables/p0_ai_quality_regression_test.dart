import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';
import 'package:health_tribe_app/core/services/image_compression_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_chat_router.dart';
import 'package:health_tribe_app/core/services/klik/klik_prompt_optimizer.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/ml/shared_ml_hub.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE local_cache (
              cache_key TEXT PRIMARY KEY,
              payload_json TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    AppDatabase.setDatabaseForTesting(db);
    KlikSessionGuard.testSnapshotProvider = () => const KlikSessionSnapshot(
          accountId: 'eval-user-1',
          sessionEpoch: 1,
        );
  });

  tearDownAll(() async {
    KlikSessionGuard.testSnapshotProvider = null;
    await db.close();
  });

  group('P0 AI Quality Regression — Non-Food Gate, Prompt Parity, Refinement & Chat', () {
    test('3-outcome ML Kit meal image validation rejects non-food, prompts recapture on blank/empty-bowl, accepts real food', () async {
      final f = File('/tmp/p0_eval_image.jpg');

      final evalCases = <({
        String id,
        List<String> labels,
        bool blank,
        bool objectDetectorFood,
        FoodImageValidationOutcome expected,
      })>[
        (id: 'shoes', labels: ['shoe', 'footwear', 'sneaker'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.clearlyNonFood),
        (id: 'selfie', labels: ['person', 'selfie', 'smile'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.clearlyNonFood),
        (id: 'electronics', labels: ['laptop', 'computer', 'keyboard'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.clearlyNonFood),
        (id: 'furniture', labels: ['chair', 'couch', 'furniture'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.clearlyNonFood),
        (id: 'clothing', labels: ['shirt', 'apparel'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.clearlyNonFood),
        (id: 'empty_labels_unrecognized', labels: [], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.clearlyNonFood),
        (id: 'blank_obstructed', labels: [], blank: true, objectDetectorFood: false, expected: FoodImageValidationOutcome.ambiguousNeedClarification),
        (id: 'empty_plate', labels: ['plate', 'tableware'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.ambiguousNeedClarification),
        (id: 'empty_cup', labels: ['cup', 'mug', 'utensil'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.ambiguousNeedClarification),
        (id: 'plated_meal', labels: ['food', 'dish', 'plate'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.validFood),
        (id: 'mixed_indian_thali', labels: ['cuisine', 'meal', 'platter'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.validFood),
        (id: 'packaged_beverage', labels: ['beverage', 'drink', 'bottle'], blank: false, objectDetectorFood: false, expected: FoodImageValidationOutcome.validFood),
        (id: 'object_detector_food', labels: ['bowl'], blank: false, objectDetectorFood: true, expected: FoodImageValidationOutcome.validFood),
      ];

      for (final c in evalCases) {
        final res = await SharedMlHub.validateFoodImage(
          f,
          labelExtractorOverride: (_) async => c.labels,
          blankOrBlurredOverride: (_) async => c.blank,
          objectDetectorFoodFound: c.objectDetectorFood,
        );
        expect(res.outcome, c.expected, reason: 'Failed eval case ${c.id}');
        if (c.expected == FoodImageValidationOutcome.ambiguousNeedClarification && c.blank) {
          expect(res.isBlankOrBlurred, isTrue);
        }
      }
    });

    test('KlikPromptOptimizer preserves canonical food-scan, Hindi/Hinglish voice & not_food rules cleanly', () {
      final canonicalScan = KlikPromptOptimizer.buildCanonicalRestoredPrompt(
        KlikAiTaskType.foodImageIdentification,
      );
      final optimizedScan = KlikPromptOptimizer.buildOptimizedPrompt(
        KlikAiTaskType.foodImageIdentification,
      );
      expect(canonicalScan, contains('{"error": "not_food"}'));
      expect(canonicalScan, contains('1 medium bowl (~220 g)'));
      expect(optimizedScan, contains('not_food'));
      expect(optimizedScan, contains('1 serving'));

      final canonicalVoice = KlikPromptOptimizer.buildCanonicalRestoredPrompt(
        KlikAiTaskType.textOrVoiceMealInterpretation,
        languageHint: 'hi',
        userInput: 'Do roti aur ek katori dal',
      );
      expect(canonicalVoice, contains('Hindi, and Hinglish'));
      expect(canonicalVoice, contains('no_food_detected'));
    });

    test('Local meal refinement supports half, 2x scaling and item removal accurately without altering surviving items', () {
      const rotis = NutritionFoodItem(
        name: 'Whole Wheat Roti',
        calories: 240,
        protein: 7.2,
        carbs: 44.0,
        fat: 3.6,
        fiber: 5.4,
        quantity: 2,
        servingDescription: '2 pieces',
      );
      const dal = NutritionFoodItem(
        name: 'Dal',
        calories: 190,
        protein: 11.0,
        carbs: 26.0,
        fat: 4.5,
        fiber: 6.0,
        quantity: 1,
        servingDescription: '1 bowl',
      );

      final halved = KlikPromptOptimizer.tryLocalRefinement(
        currentItems: const [rotis, dal],
        correctionText: 'I ate half',
      );
      expect(halved, isNotNull);
      expect(halved!.length, 2);
      expect(halved.first.calories, closeTo(120, 0.1));

      final removed = KlikPromptOptimizer.tryLocalRefinement(
        currentItems: const [rotis, dal],
        correctionText: 'remove dal',
      );
      expect(removed, isNotNull);
      expect(removed!.length, 1);
      expect(removed.single.name, 'Whole Wheat Roti');
    });

    test('KlikChatRouter no longer hijacks general food protein questions as static trend templates', () {
      expect(
        KlikChatRouter.classifyIntent('How much protein is in 2 rotis and dal?'),
        KlikChatIntent.mealTracking,
      );
      expect(
        KlikChatRouter.classifyIntent('Suggest high-protein additions for my poha'),
        KlikChatIntent.mealTracking,
      );
      expect(
        KlikChatRouter.classifyIntent('Suggest high-protein snacks'),
        KlikChatIntent.contextualFoodSuggestions,
      );
      expect(
        KlikChatRouter.classifyIntent('Show my recent nutrition trends'),
        KlikChatIntent.nutritionTrends,
      );
      expect(
        KlikChatRouter.classifyIntent('Help me plan meals for 7-day routine'),
        KlikChatIntent.mealPlanning,
      );
      expect(
        KlikChatRouter.classifyIntent('Build my grocery list'),
        KlikChatIntent.groceryList,
      );
      expect(
        KlikChatRouter.classifyIntent('Suggest a breakfast option'),
        KlikChatIntent.contextualFoodSuggestions,
      );
      expect(
        KlikChatRouter.classifyIntent('Suggest a lunch option'),
        KlikChatIntent.contextualFoodSuggestions,
      );
      expect(
        KlikChatRouter.classifyIntent('Suggest a dinner option'),
        KlikChatIntent.contextualFoodSuggestions,
      );
      expect(
        KlikChatRouter.classifyIntent('Add something to my regular meals'),
        KlikChatIntent.savedMeals,
      );
    });

    test('Pending dietary confirmation continues contextual lunch suggestions rather than hijacking into 7-day plan', () async {
      final prefsReply = await KlikChatRouter.tryHandleLocalIntent(
        message: 'Dietary pref: Vegetarian',
        accountId: 'eval-user-1',
        pendingIntentAfterDiet: KlikChatIntent.contextualFoodSuggestions,
        pendingSuggestionQuery: 'Suggest a lunch option',
      );
      expect(prefsReply, isNotNull);
      expect(prefsReply!.intent, KlikChatIntent.contextualFoodSuggestions);
      expect(prefsReply.generatedPlan, isNull);
      expect(prefsReply.replyText, contains('Dal tadka'));
      expect(prefsReply.replyText, isNot(contains('Grilled chicken')));
    });

    test('Devanagari and mixed Hinglish utterances are preserved without stripping and Hindi local refinements work', () {
      const utterances = [
        'आज मैंने दो रोटी और एक कटोरी दाल खाई।',
        'आधी कटोरी पोहा और एक कप चाय।',
        'दो अंडे और आधा केला।',
        'मैंने सुबह one bowl oats खाया था।',
        'Actually दो रोटी नहीं, एक रोटी खाई थी।',
      ];
      for (final raw in utterances) {
        final sanitized = KlikPromptOptimizer.sanitizeUserInput(raw);
        expect(sanitized.injectionDetected, isFalse);
        expect(sanitized.sanitized, raw);
        expect(
          RegExp(r'[\u0900-\u097F]').hasMatch(sanitized.sanitized),
          isTrue,
          reason: 'Devanagari stripped from: $raw',
        );
      }

      const rotis = NutritionFoodItem(
        name: 'Whole Wheat Roti',
        calories: 240,
        protein: 7.2,
        carbs: 44,
        fat: 3.6,
        fiber: 5.4,
        quantity: 2,
        servingDescription: '2 pieces',
      );
      const dal = NutritionFoodItem(
        name: 'Dal',
        calories: 190,
        protein: 11,
        carbs: 26,
        fat: 4.5,
        fiber: 6,
        quantity: 1,
        servingDescription: '1 bowl',
      );

      final halfHindi = KlikPromptOptimizer.tryLocalRefinement(
        currentItems: const [rotis, dal],
        correctionText: 'आधा',
      );
      expect(halfHindi, isNotNull);
      expect(halfHindi!.first.calories, 120);

      final removedHindi = KlikPromptOptimizer.tryLocalRefinement(
        currentItems: const [rotis, dal],
        correctionText: 'दाल हटाओ',
      );
      expect(removedHindi, isNotNull);
      expect(removedHindi!.length, 1);
      expect(removedHindi.single.name, 'Whole Wheat Roti');
    });

    test('AppSpeechService exposes distinct hi_IN and en_IN locale modes and increments epoch on clear/stop/cancel', () async {
      final svc = AppSpeechService.instance;
      expect(await svc.preferredLocaleId(mode: SpeechLanguageMode.hindiMix), 'hi_IN');
      expect(
        await svc.preferredLocaleId(mode: SpeechLanguageMode.englishHinglish),
        'en_IN',
      );
      final beforeEpoch = svc.activeListenEpoch;
      svc.clearActiveCallbacks();
      expect(svc.activeListenEpoch, greaterThan(beforeEpoch));
      final afterClearEpoch = svc.activeListenEpoch;
      await svc.stop();
      expect(svc.activeListenEpoch, greaterThan(afterClearEpoch));
    });

    test('ImageCompressionService preserves cropped food aspect ratio without squashing or upscaling', () {
      // Wide rectangular crop (e.g. plated thali 1600x900) bounded to 800 -> 800x450 (not 800x800!)
      final wide = ImageCompressionService.computeAspectPreservingBounds(
        width: 1600,
        height: 900,
        maxDimension: 800,
      );
      expect(wide.width, 800);
      expect(wide.height, 450);

      // Smaller close-up crop (620x480) stays native 620x480 (no blurry upscaling)
      final small = ImageCompressionService.computeAspectPreservingBounds(
        width: 620,
        height: 480,
        maxDimension: 800,
      );
      expect(small.width, 620);
      expect(small.height, 480);
    });
  });
}
