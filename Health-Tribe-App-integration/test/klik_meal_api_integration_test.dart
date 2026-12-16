import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:health_tribe_app/core/database/app_database.dart';
import 'package:health_tribe_app/core/database/sync_queue_store.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() async {
    NutritionService.testAuthGet = null;
    NutritionService.testAuthPost = null;
    NutritionService.testAuthPut = null;
    NutritionService.testAuthDelete = null;
    NutritionService.testMultipart = null;
    NutritionService.testUserId = null;
    final db = await AppDatabase.instance;
    await db.delete('sync_queue');
    await db.delete('local_cache');
  });

  test('toGroupedMealItemJson persists portions and omits extra serving key', () {
    const item = NutritionFoodItem(
      name: 'Oatmeal Bowl',
      calories: 320,
      protein: 12,
      carbs: 54,
      fat: 6,
      fiber: 8,
      quantity: 1.5,
      unit: 'bowl',
      servingDescription: '1.5 bowl',
    );
    final payload = item.toGroupedMealItemJson();
    expect(payload['name'], 'Oatmeal Bowl');
    expect(payload['quantity'], 1.5);
    expect(payload['unit'], 'bowl');
    expect(payload['serving_description'], '1.5 bowl');
    expect(payload.containsKey('serving'), isFalse);
  });

  test('formatKlikReward uses 1000 Silver = 1 Gold and independent XP', () {
    expect(
      formatKlikReward(totalSilver: 2500, xp: 40),
      '2 Gold 500 Silver · 40 XP',
    );
    expect(formatKlikReward(totalSilver: 1000, xp: 0), '1 HT Gold Coin');
    expect(formatKlikReward(totalSilver: 0, xp: 25), '25 XP');
  });

  test('createGroupedMeal sends stable client_key, rerun inference_id, and parses receipt', () async {
    NutritionService.testUserId = () async => 'user-1';
    Map<String, dynamic>? sentBody;
    NutritionService.testAuthPost = (endpoint, {body}) async {
      expect(endpoint, 'api/nutrition/meals');
      sentBody = Map<String, dynamic>.from(body as Map);
      return ApiResponse(
        success: true,
        statusCode: 201,
        data: {
          'meal_id': 'meal-uuid-1',
          'date': '2026-12-16',
          'meal_type': 'breakfast',
          'inference_id': 'inf-rerun-2',
          'image_url': '/api/nutrition/images/file/meal.jpg',
          'selfie_url': null,
          'story_id': null,
          'post_status': 'unposted',
          'items': [
            {
              'id': 'row-1',
              'name': 'Oatmeal Bowl',
              'calories': 320,
              'protein': 12,
              'carbs': 54,
              'fat': 6,
              'fiber': 8,
              'quantity': 1.5,
              'unit': 'bowl',
              'serving_description': '1.5 bowl',
            },
          ],
          'totals': {
            'calories': '320.0',
            'protein': '12.0',
            'carbs': '54.0',
            'fat': '6.0',
            'fiber': '8.0',
          },
          'challenge_slots': [
            {
              'challenge_id': 'chal-1',
              'activity_date': '2026-12-16',
              'activity_code': 'BREAKFAST_MEAL',
              'status': 'COMPLETED',
              'source_type': 'NUTRITION_DIARY',
            },
          ],
          'reward_claims': [
            {
              'claim_id': 'claim-1',
              'challenge_id': 'chal-1',
              'reward_code': 'MEAL_BONUS',
              'claim_key': 'event:p1:scan:inf-1',
              'coins_awarded': 2000,
              'xp_awarded': 30,
              'reversed_coins': 0,
              'reversed_xp': 0,
              'reversal_status': 'NONE',
            },
          ],
          'progress_changes': [],
        },
      );
    };

    final revBefore = NutritionService.diaryRevision.value;
    final receipt = await NutritionService.createGroupedMeal(
      clientKey: 'client-key-123',
      inferenceId: 'inf-rerun-2',
      date: DateTime(2026, 12, 16),
      mealType: NutritionMealType.breakfast,
      items: const [
        NutritionFoodItem(
          name: 'Oatmeal Bowl',
          calories: 320,
          protein: 12,
          carbs: 54,
          fat: 6,
          fiber: 8,
          quantity: 1.5,
          unit: 'bowl',
          servingDescription: '1.5 bowl',
        ),
      ],
    );

    expect(sentBody?['client_key'], 'client-key-123');
    expect(sentBody?['inference_id'], 'inf-rerun-2');
    expect(receipt.mealId, 'meal-uuid-1');
    expect(receipt.isPendingSync, isFalse);
    expect(receipt.netSilverAwarded, 2000);
    expect(receipt.netXpAwarded, 30);
    expect(receipt.imageUrl, endsWith('/api/nutrition/images/file/meal.jpg'));
    expect(NutritionService.diaryRevision.value, revBefore + 1);
  });

  test('offline grouped meal queues with client_key and replays idempotently; 409 stops retry', () async {
    NutritionService.testUserId = () async => 'user-sync';
    NutritionService.testAuthPost = (endpoint, {body}) async =>
        ApiResponse(success: false, statusCode: 0, error: 'offline');

    final pending = await NutritionService.createGroupedMeal(
      clientKey: 'stable-key-99',
      inferenceId: 'inf-1',
      date: DateTime(2026, 12, 16),
      mealType: NutritionMealType.lunch,
      items: const [
        NutritionFoodItem(
          name: 'Dal Rice',
          calories: 450,
          protein: 15,
          carbs: 70,
          fat: 10,
          fiber: 6,
        ),
      ],
    );
    expect(pending.isPendingSync, isTrue);
    expect(await NutritionService.hasPendingGroupedMeals(accountId: 'user-sync'), isTrue);

    // Replay succeeds with the exact same client_key
    String? replayedKey;
    NutritionService.testAuthPost = (endpoint, {body}) async {
      replayedKey = (body as Map)['client_key']?.toString();
      return ApiResponse(success: true, statusCode: 201, data: {'meal_id': 'm1'});
    };
    await NutritionService.syncPendingDiaryOperations(accountId: 'user-sync');
    expect(replayedKey, 'stable-key-99');
    expect(await NutritionService.hasPendingGroupedMeals(accountId: 'user-sync'), isFalse);

    // 409 conflict removes queued item instead of infinite retry loop
    await SyncQueueStore.enqueue(
      entityType: 'nutrition_meal',
      entityId: 'conflict-key',
      action: 'create',
      payload: {'client_key': 'conflict-key'},
      accountId: 'user-sync',
    );
    NutritionService.testAuthPost = (endpoint, {body}) async =>
        ApiResponse(success: false, statusCode: 409, error: 'Scan already saved');
    await NutritionService.syncPendingDiaryOperations(accountId: 'user-sync');
    expect(await NutritionService.hasPendingGroupedMeals(accountId: 'user-sync'), isFalse);
  });

  test('uploadMealSelfie, postMealToChallenge, and feeds parse server payloads', () async {
    NutritionService.testMultipart = ({
      required endpoint,
      required fileField,
      required file,
      method = 'POST',
    }) async {
      expect(endpoint, 'api/nutrition/meals/meal-1/selfie');
      expect(fileField, 'image');
      expect(method, 'PUT');
      return ApiResponse(
        success: true,
        statusCode: 200,
        data: {
          'meal_id': 'meal-1',
          'date': '2026-12-16',
          'meal_type': 'dinner',
          'image_url': '/api/nutrition/images/file/meal.jpg',
          'selfie_url': '/api/nutrition/images/file/selfie.jpg',
          'post_status': 'unposted',
          'items': [],
          'totals': {'calories': 400, 'protein': 20, 'carbs': 40, 'fat': 12, 'fiber': 5},
        },
      );
    };

    final selfieReceipt = await NutritionService.uploadMealSelfie(
      mealId: 'meal-1',
      imageFile: File('unused.jpg'),
    );
    expect(selfieReceipt.selfieUrl, endsWith('/api/nutrition/images/file/selfie.jpg'));
    expect(selfieReceipt.isPosted, isFalse);

    NutritionService.testAuthPost = (endpoint, {body}) async {
      expect(endpoint, 'api/nutrition/meals/meal-1/post');
      return ApiResponse(
        success: true,
        statusCode: 201,
        data: {
          'meal_id': 'meal-1',
          'date': '2026-12-16',
          'meal_type': 'dinner',
          'story_id': 'story-99',
          'post_status': 'posted',
          'items': [],
          'totals': {'calories': 400, 'protein': 20, 'carbs': 40, 'fat': 12, 'fiber': 5},
          'reward_claims': [
            {
              'claim_id': 'c2',
              'challenge_id': 'chal-1',
              'reward_code': 'SELFIE_POST',
              'claim_key': 'event:p1:selfie:meal-1',
              'coins_awarded': 3000,
              'xp_awarded': 20,
              'reversed_coins': 0,
              'reversed_xp': 0,
              'reversal_status': 'NONE',
            },
          ],
        },
      );
    };

    final posted = await NutritionService.postMealToChallenge(
      mealId: 'meal-1',
      challengeId: 'chal-1',
      audience: 'friends',
      caption: 'Dinner time',
    );
    expect(posted.isPosted, isTrue);
    expect(posted.storyId, 'story-99');
    expect(posted.netSilverAwarded, 3000);
    expect(posted.netXpAwarded, 20);

    NutritionService.testAuthGet = (endpoint, {params}) async {
      if (endpoint == 'api/nutrition/meal-activity/your-activity') {
        return ApiResponse(
          success: true,
          statusCode: 200,
          data: {
            'meals': [
              {
                'meal_id': 'meal-1',
                'date': '2026-12-16',
                'meal_type': 'dinner',
                'post_status': 'posted',
                'story_id': 'story-99',
                'items': [],
                'totals': {'calories': 400, 'protein': 20, 'carbs': 40, 'fat': 12, 'fiber': 5},
              },
            ],
            'page': 1,
            'has_more': true,
          },
        );
      }
      return ApiResponse(
        success: true,
        statusCode: 200,
        data: {
          'posts': [
            {
              'id': 'story-2',
              'authorName': 'Asha',
              'caption': 'Healthy lunch',
              'imageUrls': ['/api/nutrition/images/file/a.jpg'],
              'createdAt': '2026-12-16T10:00:00Z',
            },
          ],
          'page': 1,
          'has_more': false,
        },
      );
    };

    final yourActivity = await NutritionService.getYourMealActivity();
    expect(yourActivity.meals.length, 1);
    expect(yourActivity.hasMore, isTrue);

    final following = await NutritionService.getFollowingMealActivity();
    expect(following.posts.length, 1);
    expect(following.posts.first.authorName, 'Asha');
    expect(following.hasMore, isFalse);
  });

  test('OfficialChallengeDayProgress parses dynamic meals list', () {
    final day = OfficialChallengeDayProgress.fromJson(
      jsonDecode('''
      {
        "day": 1,
        "date": "2026-12-16",
        "status": "CURRENT",
        "completed_activities": 1,
        "total_activities": 2,
        "meals": [
          {
            "meal_id": "meal-77",
            "date": "2026-12-16",
            "challenge_date": "2026-12-16",
            "meal_type": "lunch",
            "image_url": "/api/nutrition/images/file/lunch.jpg",
            "post_status": "unposted",
            "items": [{"name": "Salad", "calories": 250, "protein": 10, "carbs": 20, "fat": 12, "fiber": 6}],
            "totals": {"calories": 250, "protein": 10, "carbs": 20, "fat": 12, "fiber": 6}
          }
        ]
      }
      ''') as Map<String, dynamic>,
    );
    expect(day.meals.length, 1);
    expect(day.meals.first.mealId, 'meal-77');
    expect(day.meals.first.challengeDate, '2026-12-16');
    expect(day.totalActivities, 2);
  });
}
