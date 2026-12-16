import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ht_official_join_test_');
    Hive.init(tempDir.path);
    await HiveService.instance.getBox('official_challenge_overviews_cache');
    await HiveService.instance.getBox('api_http_cache');
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await HiveService.instance.closeAll();
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('OfficialChallengeOverview enrollment parsing', () {
    test('parses enrollment_id, enrollment_status, and is_joined and applies to DiscoverChallenge', () {
      const base = DiscoverChallenge(
        id: 'c0a8010e-7f1b-4d32-9c44-554400000101',
        title: 'Hydration',
        description: 'Drink water',
        category: 'Challenge',
        isJoined: false,
      );

      final activeOverview = OfficialChallengeOverview.fromJson({
        'title': 'Hydration',
        'description': 'Drink water',
        'duration_days': 7,
        'joined_count': 15,
        'enrollment_id': 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
        'enrollment_status': 'ACTIVE',
        'is_joined': true,
      });

      expect(activeOverview.enrollmentId, 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee');
      expect(activeOverview.enrollmentStatus, 'ACTIVE');
      expect(activeOverview.isJoined, isTrue);

      final merged = base.applyOverview(activeOverview);
      expect(merged.isJoined, isTrue);
      expect(merged.overview?.enrollmentStatus, 'ACTIVE');

      final completedOverview = OfficialChallengeOverview.fromJson({
        'title': 'Hydration',
        'description': 'Drink water',
        'duration_days': 7,
        'joined_count': 15,
        'enrollment_id': 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
        'enrollment_status': 'COMPLETED',
        'is_joined': false,
      });
      expect(completedOverview.isJoined, isFalse);
      expect(completedOverview.enrollmentStatus, 'COMPLETED');
      expect(merged.applyOverview(completedOverview).isJoined, isFalse);
    });
  });

  group('OfficialChallengesService.joinOfficialChallenge', () {
    test('joins official challenge, updates overview cache, and deduplicates in-flight calls', () async {
      const cid = 'c0a8010e-7f1b-4d32-9c44-554400000202';
      await OfficialChallengesService.instance.clearCache();

      await HiveService.instance.putCache(
        'official_challenge_overviews_cache',
        cid,
        {
          'title': 'Walk 10k',
          'description': 'Daily steps',
          'duration_days': 14,
          'joined_count': 10,
          'enrollment_status': null,
          'is_joined': false,
        },
        ttl: const Duration(hours: 12),
      );

      int joinHits = 0;
      final gate = Completer<void>();
      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.method == 'POST' && options.path.contains('/official/$cid/join')) {
            joinHits++;
            await gate.future;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'success': true,
                  'challenge_id': cid,
                  'enrollment_id': 'ffffffff-ffff-4fff-8fff-ffffffffffff',
                  'status': 'ACTIVE',
                  'already_joined': false,
                },
              ),
            );
            return;
          }
          handler.next(options);
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final f1 = OfficialChallengesService.instance.joinOfficialChallenge(cid);
        final f2 = OfficialChallengesService.instance.joinOfficialChallenge(cid);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(joinHits, 1);

        gate.complete();
        final results = await Future.wait([f1, f2]);
        expect(results[0].success, isTrue);
        expect(results[0].status, 'ACTIVE');
        expect(results[0].alreadyJoined, isFalse);
        expect(results[1].enrollmentId, 'ffffffff-ffff-4fff-8fff-ffffffffffff');

        final cached = OfficialChallengesService.instance.getCachedOverview(cid);
        expect(cached?.isJoined, isTrue);
        expect(cached?.enrollmentStatus, 'ACTIVE');
        expect(cached?.joinedCount, 11);
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });

    test('returns conflict (409) and unavailable (404) details cleanly', () async {
      const conflictCid = 'c0a8010e-7f1b-4d32-9c44-554400000303';
      const missingCid = 'c0a8010e-7f1b-4d32-9c44-554400000404';
      await OfficialChallengesService.instance.clearCache();

      final dio = DioClient.instance.dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (options, handler) async {
          if (options.path.contains('/official/$conflictCid/join')) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 409,
                  data: {'detail': 'You have already completed or aborted this challenge'},
                ),
              ),
            );
            return;
          }
          if (options.path.contains('/official/$missingCid/join')) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 404,
                  data: {'detail': 'Challenge not found or enrollment unavailable'},
                ),
              ),
            );
            return;
          }
          if (options.path.contains('/overview')) {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'title': 'Done Challenge',
                  'description': 'Desc',
                  'duration_days': 7,
                  'joined_count': 5,
                  'enrollment_status': 'COMPLETED',
                  'is_joined': false,
                },
              ),
            );
            return;
          }
          handler.next(options);
        },
      );
      dio.interceptors.insert(0, interceptor);

      try {
        final conflict = await OfficialChallengesService.instance.joinOfficialChallenge(conflictCid);
        expect(conflict.success, isFalse);
        expect(conflict.isConflict, isTrue);
        expect(conflict.errorMessage, 'You have already completed or aborted this challenge');

        final missing = await OfficialChallengesService.instance.joinOfficialChallenge(missingCid);
        expect(missing.success, isFalse);
        expect(missing.isUnavailable, isTrue);
        expect(missing.errorMessage, 'Challenge not found or enrollment unavailable');
      } finally {
        dio.interceptors.remove(interceptor);
      }
    });
  });
}
