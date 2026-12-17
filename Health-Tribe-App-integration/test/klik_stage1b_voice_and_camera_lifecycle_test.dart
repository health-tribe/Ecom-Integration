import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_ai_contracts.dart';
import 'package:health_tribe_app/core/services/klik/klik_prompt_optimizer.dart';
import 'package:health_tribe_app/core/services/ml/host_speech_to_text_adapter.dart';
import 'package:health_tribe_app/core/services/ml/shared_ml_hub.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const speechChannel = MethodChannel('plugin.csdcorp.com/speech_to_text');
  final recordedSpeechCalls = <String>[];

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(speechChannel, (MethodCall call) async {
          recordedSpeechCalls.add(call.method);
          switch (call.method) {
            case 'initialize':
              return true;
            case 'has_permission':
              return true;
            case 'listen':
              return true;
            case 'stop':
              return true;
            case 'cancel':
              return true;
            default:
              return null;
          }
        });
  });

  setUp(() {
    recordedSpeechCalls.clear();
    AppSpeechService.instance.clearActiveCallbacks();
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(speechChannel, null);
  });

  group('Voice Input & Shared Speech Adapter Lifecycle', () {
    test(
      'AppSpeechService clearActiveCallbacks increments listen epoch and SharedMlHub cancelActiveSpeech stops safely',
      () async {
        final epochBefore = AppSpeechService.instance.activeListenEpoch;
        AppSpeechService.instance.clearActiveCallbacks();
        final epochAfter = AppSpeechService.instance.activeListenEpoch;
        expect(epochAfter, greaterThan(epochBefore));

        final adapter = HostSpeechToTextAdapter();
        final cancelToken = CareCancellationToken(jobId: 'voice_job_1')
          ..cancel('test_abort');
        final preCancelled = await adapter.transcribeOnce(
          scope: const CareSessionScope(
            accountId: 'acct_v1',
            sessionEpoch: 1,
          ),
          cancellationToken: cancelToken,
        );
        expect(preCancelled.status, AnalysisStatus.cancelled);

        // Must never crash on headless/cancelled lifecycle even without initialized plugin session
        await adapter.cancel();
        await SharedMlHub.cancelActiveSpeech();
      },
    );

    test(
      'Voice transcript partial -> final correction pipeline preserves user confirmation gate',
      () {
        // Simulates partial transcript vs uncertain noise vs final user-reviewed food text
        final noisy = KlikPromptOptimizer.validateMealModelResponse(
          '{"error":"no_food_detected","message":"Could not recognize food items."}',
        );
        expect(noisy.isFood, isFalse);
        expect(noisy.needsClarification, isTrue);

        final parsed = KlikPromptOptimizer.validateMealModelResponse(
          jsonEncode({
            'items': [
              {
                'name': 'Masala Dosa',
                'calories': 290,
                'protein': 6.5,
                'carbs': 42,
                'fat': 10,
                'fiber': 3.5,
                'serving_description': '1 crisp dosa + chutney',
                'confidence': 'high',
              },
            ],
            'clarification_question': null,
          }),
          valueSource: NutritionValueSource.aiEstimated,
        );
        expect(parsed.isFood, isTrue);
        expect(parsed.items.first.name, 'Masala Dosa');

        // Voice quantity correction handled deterministically without extra image call
        final doubled = KlikPromptOptimizer.tryLocalRefinement(
          currentItems: parsed.items,
          correctionText: '2x',
        );
        expect(doubled, isNotNull);
        expect(doubled!.first.calories, 580);
      },
    );
  });

  group('Representative Synthetic Accuracy Evaluation Dataset (20 scenarios)', () {
    test(
      'evaluates Indian meals, mixed dishes, portion ambiguity, packaged foods, multilingual input & corrections',
      () {
        final scenarios = <Map<String, dynamic>>[
          // 1-6: Common Indian meals
          {
            'id': 'eval_in_01',
            'category': 'indian_meal',
            'input': '2 idli with sambar and coconut chutney',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Idli', 'calories': 130, 'protein': 4, 'carbs': 26, 'fat': 0.8, 'fiber': 1.5, 'serving_description': '2 medium pieces', 'confidence': 'high'},
                {'name': 'Sambar', 'calories': 110, 'protein': 5, 'carbs': 16, 'fat': 2.5, 'fiber': 3.8, 'serving_description': '1 katori (150 ml)', 'confidence': 'high'},
                {'name': 'Coconut Chutney', 'calories': 75, 'protein': 1.2, 'carbs': 3.5, 'fat': 6.5, 'fiber': 1.8, 'serving_description': '2 tbsp', 'confidence': 'medium'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_in_02',
            'category': 'indian_meal',
            'input': 'poha with roasted peanuts',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Kanda Poha', 'calories': 260, 'protein': 5.8, 'carbs': 44, 'fat': 6.8, 'fiber': 3.6, 'serving_description': '1 medium plate', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_in_03',
            'category': 'indian_meal',
            'input': '2 phulka roti with palak paneer',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Whole Wheat Phulka Roti', 'calories': 170, 'protein': 5.6, 'carbs': 32, 'fat': 1.6, 'fiber': 4.4, 'serving_description': '2 phulkas', 'confidence': 'high'},
                {'name': 'Palak Paneer', 'calories': 240, 'protein': 13.5, 'carbs': 8.5, 'fat': 17, 'fiber': 3.9, 'serving_description': '1 katori', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_in_04',
            'category': 'indian_meal',
            'input': 'rajma chawal',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Rajma Curry', 'calories': 210, 'protein': 11, 'carbs': 30, 'fat': 4.5, 'fiber': 8.2, 'serving_description': '1 bowl', 'confidence': 'high'},
                {'name': 'Steamed Basmati Rice', 'calories': 205, 'protein': 4.2, 'carbs': 44, 'fat': 0.4, 'fiber': 0.6, 'serving_description': '1 cup cooked', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_in_05',
            'category': 'indian_meal',
            'input': 'filter coffee with milk and 2 boiled eggs',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Filter Coffee with Milk', 'calories': 85, 'protein': 3, 'carbs': 8, 'fat': 4, 'fiber': 0, 'serving_description': '1 cup', 'confidence': 'high'},
                {'name': 'Boiled Eggs', 'calories': 156, 'protein': 12.6, 'carbs': 1.2, 'fat': 10.6, 'fiber': 0, 'serving_description': '2 large eggs', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_in_06',
            'category': 'indian_meal',
            'input': 'besan chilla with mint chutney',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Besan Chilla', 'calories': 195, 'protein': 9.8, 'carbs': 24, 'fat': 6.2, 'fiber': 4.5, 'serving_description': '2 medium chillas', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },

          // 7-10: Mixed dishes & hidden calorie ingredients
          {
            'id': 'eval_mix_07',
            'category': 'mixed_dish',
            'input': 'chicken biryani single plate',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Chicken Biryani', 'calories': 490, 'protein': 24, 'carbs': 56, 'fat': 18, 'fiber': 2.5, 'serving_description': '1 regular plate (~300g est)', 'confidence': 'medium'},
              ],
              'clarification_question': 'Did this include raita or extra ghee on top?',
            }),
            'expect_food': true,
            'expect_clarification': true,
          },
          {
            'id': 'eval_mix_08',
            'category': 'mixed_dish',
            'input': 'paneer tikka wrap',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Paneer Tikka Roll', 'calories': 390, 'protein': 17, 'carbs': 42, 'fat': 16, 'fiber': 4.0, 'serving_description': '1 regular wrap', 'confidence': 'medium'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_mix_09',
            'category': 'mixed_dish',
            'input': 'sprouts chaat bowl',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Moong Sprouts Chaat', 'calories': 175, 'protein': 11, 'carbs': 27, 'fat': 2.2, 'fiber': 7.5, 'serving_description': '1 bowl', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_mix_10',
            'category': 'mixed_dish',
            'input': 'khichdi with curd',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Moong Dal Khichdi', 'calories': 250, 'protein': 9, 'carbs': 44, 'fat': 4.5, 'fiber': 4.2, 'serving_description': '1 bowl', 'confidence': 'medium'},
                {'name': 'Plain Curd', 'calories': 95, 'protein': 5, 'carbs': 7, 'fat': 5, 'fiber': 0, 'serving_description': '1 small cup', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },

          // 11-13: Portion ambiguity -> low confidence must ask clarification
          {
            'id': 'eval_amb_11',
            'category': 'portion_ambiguity',
            'input': 'had some dry fruits and chai',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Mixed Dry Fruits', 'calories': 160, 'protein': 4, 'carbs': 8, 'fat': 13, 'fiber': 2.5, 'serving_description': '1 small handful (~28g est)', 'confidence': 'low'},
                {'name': 'Masala Chai', 'calories': 80, 'protein': 2.5, 'carbs': 11, 'fat': 2.8, 'fiber': 0, 'serving_description': '1 cup est', 'confidence': 'low'},
              ],
              'clarification_question': 'About how many almonds/cashews and was sugar added to your chai?',
            }),
            'expect_food': true,
            'expect_clarification': true,
          },
          {
            'id': 'eval_amb_12',
            'category': 'portion_ambiguity',
            'input': 'dark opaque steel dabba image',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Sabzi (occluded)', 'calories': 150, 'protein': 4, 'carbs': 16, 'fat': 7, 'fiber': 3.5, 'serving_description': 'estimated 1 cup', 'confidence': 'low'},
              ],
              'clarification_question': 'What vegetable dish is in the container and how many rotis accompanied it?',
            }),
            'expect_food': true,
            'expect_clarification': true,
          },
          {
            'id': 'eval_amb_13',
            'category': 'non_food_rejection',
            'input': 'blurred desk keyboard',
            'model_json': '{"error":"not_food"}',
            'expect_food': false,
            'expect_clarification': true,
          },

          // 14-16: Packaged foods & barcode/nutrition panel assisted
          {
            'id': 'eval_pkg_14',
            'category': 'packaged_food',
            'input': 'Greek Yogurt Epigamia 90g cup',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Epigamia Natural Greek Yogurt', 'calories': 86, 'protein': 7.5, 'carbs': 5.4, 'fat': 3.6, 'fiber': 0, 'serving_description': '90g cup', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_pkg_15',
            'category': 'packaged_food',
            'input': 'protein bar 60g dark chocolate',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Dark Chocolate Protein Bar', 'calories': 225, 'protein': 20, 'carbs': 21, 'fat': 7.5, 'fiber': 6.0, 'serving_description': '1 bar (60g)', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_pkg_16',
            'category': 'packaged_food',
            'input': 'buttermilk tetra pack 200ml',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Spiced Chaas (Buttermilk)', 'calories': 52, 'protein': 2.6, 'carbs': 5.8, 'fat': 1.8, 'fiber': 0, 'serving_description': '200 ml pack', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },

          // 17-18: Multilingual Hindi / Hinglish / regional dish inputs
          {
            'id': 'eval_lang_17',
            'category': 'multilingual_hinglish',
            'input': 'subah 2 paratha aur dahi khaya',
            'lang': 'hi',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Wheat Paratha', 'calories': 320, 'protein': 7.2, 'carbs': 46, 'fat': 12, 'fiber': 4.8, 'serving_description': '2 pieces', 'confidence': 'high'},
                {'name': 'Dahi (Curd)', 'calories': 95, 'protein': 5, 'carbs': 7, 'fat': 5, 'fiber': 0, 'serving_description': '1 katori', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_lang_18',
            'category': 'multilingual_marathi_tamil',
            'input': '1 plate thalipeeth with loni',
            'lang': 'mr',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Thalipeeth with White Butter', 'calories': 285, 'protein': 7.8, 'carbs': 39, 'fat': 10.8, 'fiber': 5.4, 'serving_description': '1 piece + 1 tsp butter', 'confidence': 'medium'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },

          // 19-20: User corrections & malformed JSON resilience
          {
            'id': 'eval_corr_19',
            'category': 'local_correction',
            'input': 'half',
            'model_json': jsonEncode({
              'items': [
                {'name': 'Oats Bowl', 'calories': 300, 'protein': 12, 'carbs': 48, 'fat': 6, 'fiber': 7, 'serving_description': '1 bowl', 'confidence': 'high'},
              ],
            }),
            'expect_food': true,
            'expect_clarification': false,
          },
          {
            'id': 'eval_malformed_20',
            'category': 'malformed_fallback',
            'input': 'garbled response',
            'model_json': '{not valid json',
            'expect_food': false,
            'expect_clarification': true,
          },
        ];

        final results = <Map<String, dynamic>>[];
        int passedCount = 0;

        for (final s in scenarios) {
          final parsed = KlikPromptOptimizer.validateMealModelResponse(
            s['model_json'] as String,
          );
          final lang = s['lang'] as String?;
          final prompt = KlikPromptOptimizer.buildOptimizedPrompt(
            KlikAiTaskType.textOrVoiceMealInterpretation,
            userInput: s['input'] as String,
            languageHint: lang,
          );
          expect(prompt.isNotEmpty, isTrue);

          bool ok = parsed.isFood == (s['expect_food'] as bool) &&
              parsed.needsClarification == (s['expect_clarification'] as bool);

          if (s['id'] == 'eval_corr_19') {
            final scaled = KlikPromptOptimizer.tryLocalRefinement(
              currentItems: parsed.items,
              correctionText: s['input'] as String,
            );
            ok = ok && scaled != null && scaled.first.calories == 150;
          }

          if (ok) passedCount++;
          results.add({
            'id': s['id'],
            'category': s['category'],
            'is_food': parsed.isFood,
            'needs_clarification': parsed.needsClarification,
            'confidence': parsed.confidenceLevel.name,
            'calories_total': parsed.total.calories,
            'passed': ok,
          });
        }

        expect(passedCount, scenarios.length);

        final evalPayload = {
          'dataset': 'klik_synthetic_fixture_eval_v1',
          'disclaimer':
              'Deterministic schema/contract validation on recorded synthetic fixtures; live Gemini model accuracy pending staging key evaluation.',
          'total_scenarios': scenarios.length,
          'passed_scenarios': passedCount,
          'results': results,
        };
        // ignore: avoid_print
        print('KLIK_EVAL_DATASET_JSON=${jsonEncode(evalPayload)}');
      },
    );
  });
}
