import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_challenge_ui.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_post_flow.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_r01_widgets.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/run_route_preview.dart';
import 'package:health_tribe_app/features/challenges/services/run_challenge_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('ht_3b3_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Posting Reliability & Timeouts (StoryService)', () {
    test('uploadMediaWithProgress times out when send hangs', () async {
      final file = File('${tempDir.path}/route.png')
        ..writeAsBytesSync(const [1, 2, 3, 4]);
      final client = _StalledSendClient();

      await expectLater(
        () => StoryService.uploadMediaWithProgress(
          file,
          client: client,
          headers: const {'Authorization': 'Bearer test-token'},
          sendTimeout: const Duration(milliseconds: 50),
          responseTimeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test(
      'uploadMediaWithProgress times out when response body stalls',
      () async {
        final file = File('${tempDir.path}/route.png')
          ..writeAsBytesSync(const [1, 2, 3, 4]);
        final client = _StalledBodyClient();

        await expectLater(
          () => StoryService.uploadMediaWithProgress(
            file,
            client: client,
            headers: const {'Authorization': 'Bearer test-token'},
            sendTimeout: const Duration(seconds: 2),
            responseTimeout: const Duration(milliseconds: 50),
          ),
          throwsA(isA<TimeoutException>()),
        );
      },
    );

    test('uploadMediaWithProgress respects cancellation', () async {
      final file = File('${tempDir.path}/route.png')
        ..writeAsBytesSync(const [1, 2, 3, 4]);

      await expectLater(
        () =>
            StoryService.uploadMediaWithProgress(file, isCancelled: () => true),
        throwsA(isA<UploadCancelledException>()),
      );
    });
  });

  group('Selfie Prompt, Independent Privacy & Post Progress', () {
    testWidgets('RunSelfiePromptSheet triggers Take Selfie and Skip', (
      tester,
    ) async {
      var took = 0;
      var skipped = 0;
      final run = RecordedRun(
        id: 'run-1',
        started: DateTime(2026, 12, 15, 7, 0),
        elapsed: const Duration(minutes: 9),
        meters: 1500,
        route: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RunSelfiePromptSheet(
              run: run,
              onTakeSelfie: () => took++,
              onSkip: () => skipped++,
            ),
          ),
        ),
      );

      expect(find.text('Add a post-run selfie?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('run_selfie_prompt_take')));
      await tester.tap(find.byKey(const ValueKey('run_selfie_prompt_skip')));
      expect(took, 1);
      expect(skipped, 1);
    });

    test('RunShareOption separates route visibility from selfie inclusion', () {
      expect(RunShareOption.statsOnly.visibility, RunVisibility.statsOnly);
      expect(RunShareOption.statsOnly.includePhoto, isFalse);
      expect(RunShareOption.statsOnly.includeRoute, isFalse);

      expect(RunShareOption.statsAndSelfie.visibility, RunVisibility.statsOnly);
      expect(RunShareOption.statsAndSelfie.includePhoto, isTrue);
      expect(RunShareOption.statsAndSelfie.includeRoute, isFalse);

      expect(RunShareOption.statsAndRoute.visibility, RunVisibility.standard);
      expect(RunShareOption.statsAndRoute.includePhoto, isFalse);
      expect(RunShareOption.statsAndRoute.includeRoute, isTrue);

      expect(
        RunShareOption.statsSelfieAndRoute.visibility,
        RunVisibility.standard,
      );
      expect(RunShareOption.statsSelfieAndRoute.includePhoto, isTrue);
      expect(RunShareOption.statsSelfieAndRoute.includeRoute, isTrue);

      expect(RunShareOption.privateOnly.visibility, RunVisibility.privateOnly);
      expect(RunShareOption.privateOnly.includePhoto, isFalse);
    });

    testWidgets(
      'RunPostPreviewCard handles missing photo file safely and RunPostProgressCard supports cancel/retry/save-exit',
      (tester) async {
        var cancelled = 0;
        var retried = 0;
        var savedExit = 0;
        final run = RecordedRun(
          id: 'run-missing-photo',
          started: DateTime(2026, 12, 15, 7, 0),
          elapsed: const Duration(minutes: 9),
          meters: 1500,
          route: const [
            [RunCoordinate(19.01, 72.81), RunCoordinate(19.02, 72.82)],
          ],
          photoPath: '${tempDir.path}/missing_selfie.jpg',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    RunPostPreviewCard(
                      run: run,
                      trimmedRoute: run.route,
                      option: RunShareOption.statsAndSelfie,
                      dateLabel: '15 Dec 2026 · 07:00',
                      audienceLabel: 'Discover',
                    ),
                    RunPostProgressCard(
                      stage: RunPostStage.uploadingSelfie,
                      uploadProgress: 0.5,
                      onCancel: () => cancelled++,
                    ),
                    RunPostProgressCard(
                      stage: RunPostStage.failed,
                      errorMessage: 'Server response timed out.',
                      onRetry: () => retried++,
                      onSaveAndExit: () => savedExit++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(
          find.text('Selected selfie file is missing on this device'),
          findsOneWidget,
        );
        expect(
          find.text('Statistics & selfie · Route hidden for privacy'),
          findsOneWidget,
        );
        expect(find.text('Uploading selfie…'), findsOneWidget);
        expect(
          find.text('Your run remains saved on this device.'),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('run_post_cancel')));
        await tester.tap(find.byKey(const ValueKey('run_post_retry')));
        await tester.tap(find.byKey(const ValueKey('run_post_save_exit')));
        expect(cancelled, 1);
        expect(retried, 1);
        expect(savedExit, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('R01 Figma Widgets, Offer Gate & Responsive Layout', () {
    testWidgets(
      'RunProductOfferCard expands/collapses preview fixture and gates disabled rewards; null offer hides prices',
      (tester) async {
        tester.view.physicalSize = const Size(720, 1640);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(360, 820),
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(20),
                  child: Column(
                    children: [
                      RunProductOfferCard(
                        fallbackTitle: 'Run 1 m daily for 10 days',
                        fallbackSubtitle: 'No active brand offer.',
                        offer: RunProductOfferData.figmaPreview,
                      ),
                      SizedBox(height: 16),
                      RunProductOfferCard(
                        fallbackTitle: 'Run 1 m daily for 10 days',
                        fallbackSubtitle: 'No active brand offer.',
                        offer: null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.text('SupeWhey Protein · 1 kg'), findsOneWidget);
        expect(find.text('View Offer'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('run_offer_expanded_panel')),
          findsNothing,
        );

        await tester.tap(find.byKey(const ValueKey('run_offer_toggle_button')));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('run_offer_expanded_panel')),
          findsOneWidget,
        );
        expect(find.text('Hide Offer'), findsOneWidget);
        expect(find.text('₹4,990'), findsOneWidget);
        expect(find.text('₹5,900'), findsOneWidget);
        expect(
          find.text('Rewards unavailable in current build'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('RunChallengeStatusCard renders dynamic segments and labels', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(20),
              child: RunChallengeStatusCard(
                completedDistanceLabel: '3.00 km',
                targetDistanceLabel: '15.00 km',
                currentDay: 3,
                totalDays: 10,
                completedSegments: 2,
                remainingLabel: '12.00 km to go',
              ),
            ),
          ),
        ),
      );

      expect(find.text('CHALLENGE STATUS'), findsOneWidget);
      expect(find.text('3.00 km / 15.00 km'), findsOneWidget);
      expect(find.text('Day 3 of 10 · 12.00 km to go'), findsOneWidget);
      expect(find.text('Local progress'), findsOneWidget);
    });

    testWidgets('generate Step 3B.3/3B.5 privacy-safe golden previews', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(720, 1640);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      Future<void> capture(String name, Widget child) async {
        await tester.pumpWidget(MaterialApp(home: child));
        await tester.pump();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/step3b3/$name.png'),
        );
      }

      await capture(
        '01_r01_overview_collapsed',
        const Scaffold(
          backgroundColor: runSurface,
          body: SafeArea(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  RunOverviewHero(
                    title: 'Run your way',
                    description: 'Complete 15 km running in 10 days',
                    durationLabel: '10 days',
                    goalLabel: '15 km',
                    joinedCount: 20,
                  ),
                  Padding(
                    padding: EdgeInsets.all(20),
                    child: Column(
                      children: [
                        RunProductOfferCard(
                          fallbackTitle: 'Run 15 km in 10 days',
                          fallbackSubtitle: '',
                          offer: RunProductOfferData.figmaPreview,
                        ),
                        SizedBox(height: 16),
                        RunChallengeStatusCard(
                          completedDistanceLabel: '3.00 km',
                          targetDistanceLabel: '15.00 km',
                          currentDay: 3,
                          totalDays: 10,
                          completedSegments: 2,
                          remainingLabel: '12.00 km to go',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await capture(
        '02_r01_expanded_offer',
        const Scaffold(
          backgroundColor: runSurface,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: RunProductOfferCard(
                fallbackTitle: 'Run 15 km in 10 days',
                fallbackSubtitle: '',
                offer: RunProductOfferData.figmaPreview,
                initiallyExpanded: true,
              ),
            ),
          ),
        ),
      );

      await capture(
        '03_selfie_prompt',
        Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(
            child: RunSelfiePromptSheet(
              run: RecordedRun(
                id: 'g-1',
                started: DateTime(2026, 12, 15, 7, 0),
                elapsed: const Duration(minutes: 9),
                meters: 1500,
                route: const [],
              ),
              onTakeSelfie: () {},
              onSkip: () {},
            ),
          ),
        ),
      );

      await capture(
        '05_upload_and_failure_states',
        Scaffold(
          backgroundColor: runSurface,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  RunPostProgressCard(
                    stage: RunPostStage.uploadingSelfie,
                    uploadProgress: 0.65,
                    onCancel: () {},
                  ),
                  const SizedBox(height: 12),
                  RunPostProgressCard(
                    stage: RunPostStage.failed,
                    errorMessage: 'Media upload timed out after 45s.',
                    onRetry: () {},
                    onSaveAndExit: () {},
                  ),
                  const SizedBox(height: 12),
                  const RunPostProgressCard(stage: RunPostStage.succeeded),
                ],
              ),
            ),
          ),
        ),
      );
    });
  });
}

class _StalledSendClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    return Completer<http.StreamedResponse>().future;
  }
}

class _StalledBodyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final controller = StreamController<List<int>>();
    return http.StreamedResponse(controller.stream, 201);
  }
}
