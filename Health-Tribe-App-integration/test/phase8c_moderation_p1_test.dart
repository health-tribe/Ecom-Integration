import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/providers/follow_provider.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';

class _RecordingReportService implements IContentReportService {
  final requests = <ContentReportRequest>[];
  Future<ContentReportResult> Function(ContentReportRequest)? onSubmit;

  @override
  Future<ContentReportResult> submitReport(ContentReportRequest request) async {
    requests.add(request);
    if (onSubmit != null) return onSubmit!(request);
    return ContentReportResult.success(
      reportId: '11111111-1111-4111-8111-111111111111',
      isServerConfirmed: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 8C P1.1 — FollowNotifier.refreshAfterModeration (RC-02)', () {
    test('updates follower & following counts on success and preserves counts on partial failure', () async {
      bool failFollowers = false;
      final notifier = FollowNotifier(
        autoInitialize: false,
        loadFollowing: ({userId, forceRefresh = false}) async => const [
          FollowUser(
            id: 'u-accepted',
            username: 'accepted',
            displayName: 'Accepted',
            status: FollowStatus.accepted,
          ),
          FollowUser(
            id: 'u-pending',
            username: 'pending',
            displayName: 'Pending',
            status: FollowStatus.pending,
          ),
        ],
        loadFollowers: ({userId, forceRefresh = false}) async {
          if (failFollowers) throw StateError('transient followers error');
          return const [
            FollowUser(
              id: 'f-1',
              username: 'f1',
              displayName: 'F1',
              status: FollowStatus.accepted,
            ),
            FollowUser(
              id: 'f-2',
              username: 'f2',
              displayName: 'F2',
              status: FollowStatus.accepted,
            ),
          ];
        },
      );

      await notifier.refreshAfterModeration('viewer-1', 'target-1');
      expect(notifier.state.getFollowersCount('viewer-1', 99), 2);
      expect(notifier.state.getFollowingCount('viewer-1', 99), 1);

      // Partial failure: followers throws -> previous followers count (2) must NOT be overwritten with 0
      failFollowers = true;
      await notifier.refreshAfterModeration('viewer-1', 'target-1');
      expect(notifier.state.getFollowersCount('viewer-1', 99), 2);
      expect(notifier.state.getFollowingCount('viewer-1', 99), 1);
      notifier.dispose();
    });

    test('discards stale concurrent refresh and account-switched refresh', () async {
      final slowCompleter = Completer<List<FollowUser>>();
      int call = 0;
      String activeAccount = 'acct-a';

      final notifier = FollowNotifier(
        autoInitialize: false,
        loadFollowing: ({userId, forceRefresh = false}) {
          call++;
          if (call == 1) return slowCompleter.future;
          return Future.value(const [
            FollowUser(
              id: 'fresh-u',
              username: 'fresh',
              displayName: 'Fresh',
              status: FollowStatus.accepted,
            ),
          ]);
        },
        loadFollowers: ({userId, forceRefresh = false}) async => const [],
      );

      final f1 = notifier.refreshAfterModeration(
        'acct-a',
        't-1',
        isCurrent: () => activeAccount == 'acct-a',
      );
      final f2 = notifier.refreshAfterModeration(
        'acct-a',
        't-1',
        isCurrent: () => activeAccount == 'acct-a',
      );
      await f2;
      expect(notifier.state.followingIds, {'fresh-u'});

      // Complete older f1 after f2 -> must be ignored
      slowCompleter.complete(const [
        FollowUser(
          id: 'stale-u',
          username: 'stale',
          displayName: 'Stale',
          status: FollowStatus.accepted,
        ),
      ]);
      await f1;
      expect(notifier.state.followingIds, {'fresh-u'});

      // Account switch during refresh
      activeAccount = 'acct-b';
      await notifier.refreshAfterModeration(
        'acct-a',
        't-1',
        isCurrent: () => activeAccount == 'acct-a',
      );
      expect(notifier.state.followingIds, {'fresh-u'});
      notifier.dispose();
    });
  });

  group('Phase 8C P1.2 — ReportContentDialog clientRequestId (RC-03)', () {
    testWidgets('preserves clientRequestId across retries, blocks duplicate taps, and generates new ID for new report', (tester) async {
      final service = _RecordingReportService();
      int attempt = 0;
      final pendingFirst = Completer<ContentReportResult>();
      service.onSubmit = (req) {
        attempt++;
        if (attempt == 1) return pendingFirst.future;
        return Future.value(
          ContentReportResult.success(
            reportId: '22222222-2222-4222-8222-222222222222',
            isServerConfirmed: true,
          ),
        );
      };

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentReportServiceProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => Scaffold(
                body: TextButton(
                  onPressed: () => ReportContentDialog.show(
                    ctx,
                    reportedUserId: 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa',
                    contentId: 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb',
                    contentType: ContentReportType.storyPost,
                  ),
                  child: const Text('OpenReport'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1. Open dialog and submit -> duplicate tap while in-flight is ignored
      await tester.tap(find.text('OpenReport'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('report_submit_button')), warnIfMissed: false);
      await tester.pump();
      expect(service.requests, hasLength(1));

      // First attempt fails -> retry preserves the exact same clientRequestId
      pendingFirst.complete(ContentReportResult.failure('Network timeout'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(service.requests, hasLength(2));
      expect(service.requests[0].clientRequestId, isNotNull);
      expect(service.requests[0].clientRequestId, isNotEmpty);
      expect(service.requests[1].clientRequestId, service.requests[0].clientRequestId);

      // Advance past 3.5s auto-dismiss timer so dialog closes cleanly
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // 2. Open a genuinely new report -> must generate a different clientRequestId
      await tester.tap(find.text('OpenReport'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
      await tester.tap(find.byKey(const Key('report_submit_button')));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(service.requests, hasLength(3));
      expect(service.requests[2].clientRequestId, isNot(service.requests[0].clientRequestId));
    });
  });
}
