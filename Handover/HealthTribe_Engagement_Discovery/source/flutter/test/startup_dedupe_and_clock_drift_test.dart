import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/config/feature_flags.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_block_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';

void main() {
  group('TokenVault.updateDrift', () {
    setUp(TokenVault.resetDriftForTesting);

    test('computes NTP-style midpoint drift and ignores higher-RTT jitter', () {
      final serverTime = DateTime.utc(2026, 12, 8, 12, 0, 0);
      final dateHeader = HttpDate.format(serverTime);

      // Sample 1: RTT = 100ms, midpoint = 11:59:58.050 -> drift = +1950ms
      final t0a = DateTime.utc(2026, 12, 8, 11, 59, 58, 0);
      final t1a = DateTime.utc(2026, 12, 8, 11, 59, 58, 100);
      TokenVault.updateDrift(
        dateHeader,
        requestSentAt: t0a,
        responseReceivedAt: t1a,
      );
      expect(TokenVault.drift.inMilliseconds, 1950);

      // Sample 2: Higher RTT (1200ms) within 5s threshold -> ignored
      final t0b = DateTime.utc(2026, 12, 8, 11, 59, 58, 0);
      final t1b = DateTime.utc(2026, 12, 8, 11, 59, 59, 200);
      TokenVault.updateDrift(
        dateHeader,
        requestSentAt: t0b,
        responseReceivedAt: t1b,
      );
      expect(TokenVault.drift.inMilliseconds, 1950);

      // Sample 3: Lower RTT (40ms) -> accepted
      final t0c = DateTime.utc(2026, 12, 8, 11, 59, 58, 0);
      final t1c = DateTime.utc(2026, 12, 8, 11, 59, 58, 40);
      TokenVault.updateDrift(
        dateHeader,
        requestSentAt: t0c,
        responseReceivedAt: t1c,
      );
      expect(TokenVault.drift.inMilliseconds, 1980);

      // Sample 4: Large jump (>= 5000ms) -> accepted even with higher RTT
      final t0d = DateTime.utc(2026, 12, 8, 11, 59, 50, 0);
      final t1d = DateTime.utc(2026, 12, 8, 11, 59, 50, 200);
      TokenVault.updateDrift(
        dateHeader,
        requestSentAt: t0d,
        responseReceivedAt: t1d,
      );
      expect(TokenVault.drift.inMilliseconds, 9900);
    });
  });

  group('In-flight request deduplication', () {
    test('ApiUserBlockService deduplicates concurrent getBlockedUsers calls', () async {
      var calls = 0;
      final completer = Completer<ApiResponse>();
      final service = ApiUserBlockService(
        fetchPage: (_) {
          calls++;
          return completer.future;
        },
      );

      final f1 = service.getBlockedUsers();
      final f2 = service.getBlockedUsers();

      completer.complete(
        ApiResponse(
          success: true,
          statusCode: 200,
          data: {
            'items': [
              {
                'blocked_user_id': '11111111-1111-4111-8111-111111111111',
                'full_name': 'Alice',
                'created_at': '2026-12-08T10:00:00Z',
              },
            ],
          },
        ),
      );

      final results = await Future.wait([f1, f2]);
      expect(calls, 1);
      expect(results[0].length, 1);
      expect(results[1].length, 1);
    });

    test('ApiUserMuteService deduplicates concurrent getMutedUsers calls', () async {
      var calls = 0;
      final completer = Completer<ApiResponse>();
      final service = ApiUserMuteService(
        request: (_, __, ___) {
          calls++;
          return completer.future;
        },
      );

      final f1 = service.getMutedUsers();
      final f2 = service.getMutedUsers();

      completer.complete(
        ApiResponse(
          success: true,
          statusCode: 200,
          data: {
            'items': [
              {
                'muted_user_id': '22222222-2222-4222-8222-222222222222',
                'full_name': 'Bob',
                'created_at': '2026-12-08T10:00:00Z',
              },
            ],
          },
        ),
      );

      final results = await Future.wait([f1, f2]);
      expect(calls, 1);
      expect(results[0].length, 1);
      expect(results[1].length, 1);
    });

    test('StoryProvider.initIfNeeded deduplicates concurrent startup calls', () async {
      final tempDir = await Directory.systemTemp.createTemp('story_dedupe_test');
      Hive.init(tempDir.path);
      SharedPreferences.setMockInitialValues({});
      addTearDown(() async {
        await Hive.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var challengeCalls = 0;
      var blockCalls = 0;
      var muteCalls = 0;
      final challengesCompleter = Completer<List<StoryPost>>();

      final provider = StoryProvider(
        loadFriends: ({int page = 1, int limit = 30}) async => const [],
        loadDiscover: ({int page = 1, int limit = 30}) async => const [],
        loadChallenges: ({int page = 1, int limit = 30}) {
          challengeCalls++;
          return challengesCompleter.future;
        },
        loadBlockedIds: () async {
          blockCalls++;
          return <String>{};
        },
        loadMutedIds: () async {
          muteCalls++;
          return <String>{};
        },
      );
      addTearDown(provider.dispose);

      final f1 = provider.initIfNeeded();
      final f2 = provider.initIfNeeded();

      challengesCompleter.complete(const []);
      await Future.wait([f1, f2]);

      expect(challengeCalls, 1);
      expect(blockCalls, 1);
      expect(muteCalls, 1);
    });

    test('FeatureFlagsNotifier.initIfNeeded deduplicates concurrent calls and falls back on null', () async {
      SharedPreferences.setMockInitialValues({});
      var fetchCalls = 0;
      final completer = Completer<Map<String, dynamic>?>();
      final notifier = FeatureFlagsNotifier(
        remoteFetcher: () {
          fetchCalls++;
          return completer.future;
        },
      );
      addTearDown(notifier.dispose);

      final f1 = notifier.initIfNeeded();
      final f2 = notifier.initIfNeeded();

      completer.complete(null);
      await Future.wait([f1, f2]);

      expect(fetchCalls, 1);
      expect(notifier.state.isLoading, false);
      expect(notifier.state.lastSyncedAt, isNotNull);
    });
  });
}
