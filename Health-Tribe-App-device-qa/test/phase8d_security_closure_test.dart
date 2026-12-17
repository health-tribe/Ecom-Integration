import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/models/tribe_match_model.dart';
import 'package:health_tribe_app/core/providers/follow_provider.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/features/auth/domain/onboarding_routing_snapshot.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_service.dart';

class _BlockingSnapshotAdapter implements SnapshotKeyValueAdapter {
  final Map<String, String> store = {};
  Completer<void>? writeGate;

  @override
  Future<String?> read(String key) async => store[key];

  @override
  Future<void> write(String key, String value) async {
    store[key] = value;
    if (writeGate != null) {
      await writeGate!.future;
    }
  }

  @override
  Future<void> delete(String key) async => store.remove(key);
}

class _BlockingReportService implements IContentReportService {
  final requests = <ContentReportRequest>[];
  bool shouldSucceed = false;

  @override
  Future<ContentReportResult> submitReport(ContentReportRequest request) async {
    requests.add(request);
    if (shouldSucceed) {
      return ContentReportResult.success(
        reportId: '11111111-1111-4111-8111-111111111111',
        isServerConfirmed: true,
      );
    }
    return ContentReportResult.failure('Retry me');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 8D Task 10 Security Closure', () {
    test('10.2: Android network_security_config enforces HTTPS in release and allows cleartext only in debug/profile', () {
      final mainXml = File('android/app/src/main/res/xml/network_security_config.xml').readAsStringSync();
      final debugXml = File('android/app/src/debug/res/xml/network_security_config.xml').readAsStringSync();
      final profileXml = File('android/app/src/profile/res/xml/network_security_config.xml').readAsStringSync();

      expect(mainXml.contains('cleartextTrafficPermitted="false"'), isTrue);
      expect(mainXml.contains('cleartextTrafficPermitted="true"'), isFalse);
      expect(mainXml.contains('up.railway.app'), isFalse);
      expect(debugXml.contains('cleartextTrafficPermitted="true"'), isTrue);
      expect(profileXml.contains('cleartextTrafficPermitted="true"'), isTrue);
    });

    test('10.3 & 10.5: In-flight onboarding revalidation and snapshot writes cannot recreate invalidated snapshot', () async {
      SharedPreferences.setMockInitialValues({});
      final adapter = _BlockingSnapshotAdapter();
      OnboardingSnapshotStore.instance.setAdapterForTesting(adapter);
      OnboardingRevalidationCoordinator.instance.resetForTesting();
      addTearDown(() {
        OnboardingSnapshotStore.instance.setAdapterForTesting(null);
        OnboardingRevalidationCoordinator.instance.resetForTesting();
      });

      final membershipGate = Completer<String?>();
      OnboardingRevalidationCoordinator.instance.configureForTesting(
        getCurrentUserId: () async => 'user-race',
        getOnboarding: () async => const OnboardingResult(
          success: true,
          progress: OnboardingProgress(completed: true),
          tribeMatches: [
            TribeMatch(
              archetypeKey: 'metabolic_rebuilder',
              tribeId: 'f658835d-8bd7-42f1-9955-5cde6014d91b',
              tribeName: 'Metabolic Rebuilder',
              matchPercentage: 90,
              matchRank: 1,
              recommended: true,
            ),
          ],
        ),
        checkMembership: (_) => membershipGate.future,
      );

      final resolveFuture = OnboardingRevalidationCoordinator.instance.resolveAuthoritative('user-race');
      // Mutation occurs while revalidation is still awaiting membership
      await OnboardingSnapshotStore.instance.clearForAccount('user-race');
      membershipGate.complete('f658835d-8bd7-42f1-9955-5cde6014d91b');
      await resolveFuture;

      expect(adapter.store.containsKey('ht.onboarding_snapshot_v1.user-race'), isFalse);

      // Overlapping write barrier: invalidation during an active adapter write cleans up after write completes
      adapter.writeGate = Completer<void>();
      final writeFuture = OnboardingSnapshotStore.instance.saveVerifiedHomeSnapshot(accountId: 'user-race');
      await OnboardingSnapshotStore.instance.clearForAccount('user-race');
      adapter.writeGate!.complete();
      await writeFuture;
      expect(adapter.store.containsKey('ht.onboarding_snapshot_v1.user-race'), isFalse);
    });

    test('10.5: Overlapping invalidation during active TokenVault SecureStore write leaves no stale tokens', () async {
      final secureData = <String, String>{};
      Completer<void>? writeGate;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async {
          final args = Map<String, dynamic>.from((call.arguments as Map?) ?? {});
          final key = args['key']?.toString();
          if (call.method == 'read' && key != null) {
            return secureData[key];
          }
          if (call.method == 'write' && key != null) {
            final gate = writeGate;
            if (gate != null) {
              await gate.future;
            }
            secureData[key] = args['value']?.toString() ?? '';
            return null;
          }
          if (call.method == 'delete' && key != null) {
            secureData.remove(key);
            return null;
          }
          return null;
        },
      );
      addTearDown(() async {
        await TokenVault.instance.clear();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
      });

      writeGate = Completer<void>();
      final saveFuture = TokenVault.instance.save(
        AuthTokens(
          accessToken: 'stale-access',
          refreshToken: 'stale-refresh',
          userId: 'acct-stale',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
      );

      // Clear / logout starts while SecureStore write is still suspended in-flight
      await TokenVault.instance.clear();
      final gate = writeGate;
      writeGate = null; // allow cleanup delete to finish immediately
      gate.complete();
      await saveFuture;

      expect(secureData.containsKey(TokenVault.kAuthBundle), isFalse);
      expect(await TokenVault.instance.read(), isNull);
    });

    test('10.5: Persistent write barriers clear/ignore HealthProvider, TribeRewardsService, and BuddyService stale Hive writes', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('phase8d_sec_');
      Hive.init(tempDir.path);
      addTearDown(() async {
        TribeRewardsService.accountIdLoaderForTesting = null;
        TribeRewardsService.dioOverrideForTesting = null;
        BuddyService.templatesLoaderForTesting = null;
        await HiveService.instance.closeAll();
        await Hive.close();
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      // HealthProvider overlapping invalidation
      final hpGate = Completer<ApiResponse>();
      final hp = HealthProvider(
        accountIdLoader: () async => 'acct-a',
        authGetOverride: (path, {params}) => hpGate.future,
      );
      final hpFetch = hp.fetchVitalsFast(forceReload: true);
      await HealthProvider.clearCache();
      hpGate.complete(ApiResponse(success: true, data: [{'id': 'v1', 'type': 'hr', 'value': 72}]));
      await hpFetch;
      expect(
        await HiveService.instance.getValidCache('health_cache', 'vitals_fast_cache_acct-a'),
        isNull,
      );
      hp.dispose();

      // TribeRewardsService overlapping invalidation
      TribeRewardsService.accountIdLoaderForTesting = () async => 'acct-a';
      final dio = Dio();
      final rewardsEntered = Completer<void>();
      final rewardsGate = Completer<Response>();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            if (!rewardsEntered.isCompleted) rewardsEntered.complete();
            final res = await rewardsGate.future;
            handler.resolve(res);
          },
        ),
      );
      TribeRewardsService.dioOverrideForTesting = dio;
      final rewardsFetch = TribeRewardsService.getSummary(forceRefresh: true);
      await rewardsEntered.future;
      await TribeRewardsService.clearCache();
      rewardsGate.complete(
        Response(
          requestOptions: RequestOptions(path: '/api/v1/gamification/summary'),
          statusCode: 200,
          data: {'available_balance': 999, 'lifetime_points': 999},
        ),
      );
      await rewardsFetch;
      final rewardsBox = await HiveService.instance.getBox('tribe_rewards_cache');
      expect(rewardsBox.get('summary_acct-a'), isNull);

      // BuddyService overlapping invalidation
      final buddyGate = Completer<List<ChallengeTemplate>>();
      BuddyService.templatesLoaderForTesting = () => buddyGate.future;
      final buddyFetch = BuddyService.getChallengeTemplates(forceRefresh: true);
      await BuddyService.clearChallengeCaches();
      buddyGate.complete([
        const ChallengeTemplate(id: 'stale-tmpl', title: 'Stale'),
      ]);
      await buddyFetch;
      final templatesBox = await HiveService.instance.getBox('challenge_templates_cache');
      expect(templatesBox.get('templates'), isNull);
    });

    test('10.6: FollowNotifier.toggleFollow does not expose client-synthesized counts before backend reconciliation', () async {
      final notifier = FollowNotifier(autoInitialize: false);
      addTearDown(notifier.dispose);

      expect(notifier.state.followersCountMap['target-1'], isNull);
      expect(notifier.state.followingCountMap['viewer-1'], isNull);

      // Fire toggleFollow against offline client -> failure rolls back button state cleanly
      // and never exposes synthetic +1 / -1 counts before backend reconciliation
      try {
        await notifier.toggleFollow('target-1', currentUserId: 'viewer-1');
      } catch (_) {}

      expect(notifier.state.followersCountMap.containsKey('target-1'), isFalse);
      expect(notifier.state.followingCountMap.containsKey('viewer-1'), isFalse);
      expect(notifier.state.getFollowersCount('target-1', 42), 42);
      expect(notifier.state.getFollowingCount('viewer-1', 12), 12);
    });

    testWidgets('10.6: ReportContentDialog preserves clientRequestId on identical retry and rotates on payload change', (tester) async {
      final service = _BlockingReportService();
      final container = ProviderContainer(
        overrides: [contentReportServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => ReportContentDialog.show(
                    context,
                    reportedUserId: 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa',
                    contentId: 'post-1',
                    contentType: ContentReportType.storyPost,
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1st attempt: Spam -> failure
      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pump();

      expect(service.requests, hasLength(1));
      final firstId = service.requests[0].clientRequestId;
      expect(firstId, isNotNull);

      // 2nd attempt: identical payload retry -> same clientRequestId
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pump();
      expect(service.requests, hasLength(2));
      expect(service.requests[1].clientRequestId, firstId);

      // 3rd attempt: reason changes -> fresh rotated clientRequestId
      service.shouldSucceed = true;
      await tester.ensureVisible(find.byKey(const Key('report_reason_harassment')));
      await tester.tap(find.byKey(const Key('report_reason_harassment')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pump();

      expect(service.requests, hasLength(3));
      expect(service.requests[2].reason, ContentReportReason.harassment);
      expect(service.requests[2].clientRequestId, isNot(equals(firstId)));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
