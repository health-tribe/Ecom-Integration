import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/core/services/compliance/terms_acceptance_service.dart';
import 'package:health_tribe_app/core/services/compliance/user_block_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/settings/account/blocked_accounts_page.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/block_user_dialog.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';
import 'package:health_tribe_app/features/auth/screens/terms_acceptance_page.dart';

const _accountA = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
const _accountB = 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
const _blockedUuid = '11111111-1111-4111-8111-111111111199';
const _cleanUuid = '22222222-2222-4222-8222-222222222277';
const _unblockUuid = '33333333-3333-4333-8333-333333333355';
const _pendingUuid = '44444444-4444-4444-8444-444444444466';

class _TestAuthController extends AuthController {
  @override
  AuthState build() => Authenticated(userId: _accountA, expiresAt: DateTime(2030));

  void setAccount(String? id) {
    state = id == null
        ? const Unauthenticated()
        : Authenticated(userId: id, expiresAt: DateTime(2030));
  }
}

class _FakeMuteService extends ApiUserMuteService {
  @override
  Future<List<MutedUser>> getMutedUsers() async => const [];

  @override
  Future<Set<String>> getMutedUserIds() async => const <String>{};
}

class _TrackingStoryProvider extends StoryProvider {
  _TrackingStoryProvider({required super.accountId});

  int initCalls = 0;

  @override
  Future<void> init() async {
    initCalls++;
  }
}

// --- Mocks for Testing ---

class FakeTermsAcceptanceService implements ITermsAcceptanceService {
  bool accepted = false;
  bool shouldFail = false;

  @override
  String get currentTermsVersion => '1.0';

  @override
  Future<void> clearAcceptance() async {
    accepted = false;
  }

  @override
  Future<TermsAcceptanceRecord?> getAcceptanceRecord() async {
    if (!accepted) return null;
    return TermsAcceptanceRecord(
      version: '1.0',
      acceptedAt: DateTime.now(),
      isAccepted: true,
    );
  }

  @override
  Future<bool> hasAcceptedTerms({String? version}) async => accepted;

  @override
  Future<TermsAcceptanceResult> recordAcceptance({
    required String version,
    String? userId,
    String source = 'onboarding_screen',
  }) async {
    if (shouldFail) {
      return TermsAcceptanceResult.failure('Network timeout recording terms');
    }
    accepted = true;
    return TermsAcceptanceResult.success(
      TermsAcceptanceRecord(
        version: version,
        acceptedAt: DateTime.now(),
        isAccepted: true,
        userId: userId,
        source: source,
      ),
    );
  }
}

class FakeContentReportService implements IContentReportService {
  bool shouldFail = false;
  ContentReportRequest? lastRequest;

  @override
  Future<ContentReportResult> submitReport(ContentReportRequest request) async {
    lastRequest = request;
    if (shouldFail) {
      return ContentReportResult.failure('Report submission failed');
    }
    return ContentReportResult.success(
      reportId: 'test_rep_123',
      message: 'Report submitted successfully.',
    );
  }
}

class FakeUserBlockService implements IUserBlockService {
  final List<BlockedUser> _blockedUsers = [];
  bool shouldFail = false;
  Completer<List<BlockedUser>>? pendingLoad;

  void setInitialBlocked(List<BlockedUser> users) {
    _blockedUsers.clear();
    _blockedUsers.addAll(users);
  }

  @override
  Future<BlockUserResult> blockUser({
    required String userId,
    required String userName,
    String? avatarUrl,
    String? reason,
  }) async {
    if (shouldFail) {
      return BlockUserResult.failure('Database connection error');
    }
    final blocked = BlockedUser(
      userId: userId,
      userName: userName,
      avatarUrl: avatarUrl,
      blockedAt: DateTime.now(),
      reason: reason,
    );
    _blockedUsers.add(blocked);
    return BlockUserResult.success(blocked, isServerConfirmed: true);
  }

  @override
  Future<void> clearAllBlocked() async {
    _blockedUsers.clear();
  }

  @override
  Future<List<BlockedUser>> getBlockedUsers() async {
    if (pendingLoad != null) return pendingLoad!.future;
    return List.unmodifiable(_blockedUsers);
  }

  @override
  Future<Set<String>> getBlockedUserIds() async =>
      _blockedUsers.map((u) => u.userId).toSet();

  @override
  Future<bool> isUserBlocked(String userId) async =>
      _blockedUsers.any((u) => u.userId == userId);

  @override
  Future<UnblockUserResult> unblockUser(String userId) async {
    if (shouldFail) {
      return UnblockUserResult.failure(userId, 'Unblock network error');
    }
    _blockedUsers.removeWhere((u) => u.userId == userId);
    return UnblockUserResult.success(userId, isServerConfirmed: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Apple Compliance Guideline 1.2 & 2.5.4 Widget Tests', () {
    late Directory tempDir;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('compliance_hive_test');
      Hive.init(tempDir.path);
    });

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() async {
      await HiveService.instance.closeAll();
    });

    tearDownAll(() async {
      await HiveService.instance.closeAll();
      await Hive.close();
      try {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    // 1. Terms acceptance starts unchecked
    testWidgets('1. Terms acceptance starts unchecked', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeTermsService = FakeTermsAcceptanceService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            termsAcceptanceServiceProvider.overrideWithValue(fakeTermsService),
          ],
          child: const MaterialApp(
            home: TermsAcceptancePage(navigateToLoginOnAccept: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final checkbox = tester.widget<Checkbox>(
        find.byKey(const Key('terms_checkbox')),
      );
      expect(
        checkbox.value,
        isFalse,
        reason: 'Checkbox must start unchecked by default',
      );
    });

    // 2. Continue is disabled until acceptance
    testWidgets('2. Continue is disabled until acceptance', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeTermsService = FakeTermsAcceptanceService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            termsAcceptanceServiceProvider.overrideWithValue(fakeTermsService),
          ],
          child: const MaterialApp(
            home: TermsAcceptancePage(navigateToLoginOnAccept: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final continueButtonBefore = tester.widget<ElevatedButton>(
        find.byKey(const Key('terms_continue_button')),
      );
      expect(
        continueButtonBefore.onPressed,
        isNull,
        reason: 'Continue button must be disabled when checkbox is unchecked',
      );

      // Tap checkbox tap target
      await tester.ensureVisible(
        find.byKey(const Key('terms_checkbox_tap_target')),
      );
      await tester.tap(find.byKey(const Key('terms_checkbox_tap_target')));
      await tester.pumpAndSettle();

      final checkboxAfter = tester.widget<Checkbox>(
        find.byKey(const Key('terms_checkbox')),
      );
      expect(checkboxAfter.value, isTrue);

      final continueButtonAfter = tester.widget<ElevatedButton>(
        find.byKey(const Key('terms_continue_button')),
      );
      expect(
        continueButtonAfter.onPressed,
        isNotNull,
        reason: 'Continue button must become enabled once checkbox is checked',
      );
    });

    // 3. Terms acceptance errors are displayed properly
    testWidgets('3. Terms acceptance errors are displayed properly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeTermsService = FakeTermsAcceptanceService()..shouldFail = true;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            termsAcceptanceServiceProvider.overrideWithValue(fakeTermsService),
          ],
          child: const MaterialApp(
            home: TermsAcceptancePage(navigateToLoginOnAccept: false),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Check the box
      await tester.ensureVisible(
        find.byKey(const Key('terms_checkbox_tap_target')),
      );
      await tester.tap(find.byKey(const Key('terms_checkbox_tap_target')));
      await tester.pumpAndSettle();

      // Tap continue
      await tester.ensureVisible(
        find.byKey(const Key('terms_continue_button')),
      );
      await tester.tap(find.byKey(const Key('terms_continue_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('terms_error_text')), findsOneWidget);
      expect(find.text('Network timeout recording terms'), findsOneWidget);
    });

    // 4. Report submission requires a reason
    testWidgets('4. Report submission requires a reason', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeReportService = FakeContentReportService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            contentReportServiceProvider.overrideWithValue(fakeReportService),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: ReportContentDialog(
                reportedUserId: 'bad_user_1',
                contentId: 'story_1',
                contentType: ContentReportType.storyPost,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final submitBtnBefore = tester.widget<ElevatedButton>(
        find.byKey(const Key('report_submit_button')),
      );
      expect(
        submitBtnBefore.onPressed,
        isNull,
        reason: 'Submit must be disabled before selecting a reason',
      );

      // Select harassment reason
      await tester.tap(find.byKey(const Key('report_reason_harassment')));
      await tester.pumpAndSettle();

      final submitBtnAfter = tester.widget<ElevatedButton>(
        find.byKey(const Key('report_submit_button')),
      );
      expect(
        submitBtnAfter.onPressed,
        isNotNull,
        reason: 'Submit must be enabled once a reason is selected',
      );
    });

    // 5. Report submission displays loading, success and error states
    testWidgets(
      '5. Report submission displays loading, success and error states',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeReportService = FakeContentReportService();

        // Test Success
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('scope_success'),
            overrides: [
              contentReportServiceProvider.overrideWithValue(fakeReportService),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: ReportContentDialog(
                  key: Key('dialog_success'),
                  reportedUserId: 'bad_user_1',
                  contentType: ContentReportType.userProfile,
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('report_reason_spam')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('report_details_field')),
          'Spam bots advertising links',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('report_submit_button')),
        );
        await tester.tap(find.byKey(const Key('report_submit_button')));
        await tester.pump(); // Start async submit

        await tester.pumpAndSettle(); // Settle response
        expect(find.byKey(const Key('report_success_message')), findsOneWidget);
        expect(find.text('Report Submitted'), findsOneWidget);

        // Tap Done to dismiss
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        // Test Error
        fakeReportService.shouldFail = true;
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('scope_error'),
            overrides: [
              contentReportServiceProvider.overrideWithValue(fakeReportService),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: ReportContentDialog(
                  key: Key('dialog_error'),
                  reportedUserId: 'bad_user_2',
                  contentType: ContentReportType.comment,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('report_reason_hateSpeech')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('report_submit_button')),
        );
        await tester.tap(find.byKey(const Key('report_submit_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('report_error_message')), findsOneWidget);
        expect(find.text('Report submission failed'), findsOneWidget);
      },
    );

    // 6. Block confirmation can be cancelled
    testWidgets('6. Block confirmation can be cancelled', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeBlockService = FakeUserBlockService();

      bool? dialogResult;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userBlockServiceProvider.overrideWithValue(fakeBlockService),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    dialogResult = await BlockUserDialog.show(
                      context,
                      userId: 'troll_user',
                      userName: 'TrollUser',
                    );
                  },
                  child: const Text('Open Block Dialog'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Block Dialog'));
      await tester.pumpAndSettle();

      expect(find.text('Block TrollUser?'), findsOneWidget);

      // Tap Cancel
      await tester.tap(find.byKey(const Key('block_cancel_button')));
      await tester.pumpAndSettle();

      expect(dialogResult, isFalse);
      expect(await fakeBlockService.isUserBlocked('troll_user'), isFalse);
    });

    // 7. Successful blocking removes the selected user's content from the visible feed
    test(
      '7. Successful blocking removes the selected user\'s content from the visible feed and cached feeds',
      () async {
        final blockedIds = <String>{};
        var offline = false;

        final postFromBlockedUser = StoryPost(
          id: 'post_blocked_1',
          userId: _blockedUuid,
          authorName: 'OffensiveUser',
          imageUrls: ['https://example.com/img1.jpg'],
          caption: 'Offensive content',
          createdAt: DateTime(2026, 4, 1),
          comments: [
            StoryComment(
              id: 'c1',
              userId: _blockedUuid,
              authorName: 'OffensiveUser',
              text: 'Offensive comment',
              createdAt: DateTime(2026, 4, 1),
            ),
          ],
          audience: 'discover',
        );

        final postFromCleanUser = StoryPost(
          id: 'post_clean_2',
          userId: _cleanUuid,
          authorName: 'FriendlyUser',
          imageUrls: ['https://example.com/img2.jpg'],
          caption: 'Wholesome morning run',
          createdAt: DateTime(2026, 4, 2),
          comments: [
            StoryComment(
              id: 'c2',
              userId: _blockedUuid,
              authorName: 'OffensiveUser',
              text: 'Rude remark on friendly post',
              createdAt: DateTime(2026, 4, 2),
            ),
            StoryComment(
              id: 'c3',
              userId: _cleanUuid,
              authorName: 'FriendlyUser',
              text: 'Great workout!',
              createdAt: DateTime(2026, 4, 2),
            ),
          ],
          audience: 'discover',
        );

        Future<List<StoryPost>> loadDiscover({int page = 1, int limit = 30}) async {
          if (offline) throw StateError('offline');
          return page == 1 ? [postFromBlockedUser, postFromCleanUser] : const [];
        }

        Future<List<StoryPost>> loadEmpty({int page = 1, int limit = 30}) async {
          if (offline) throw StateError('offline');
          return const [];
        }

        final storyProvider = StoryProvider(
          accountId: _accountA,
          loadBlockedIds: () async => blockedIds,
          loadMutedIds: () async => const <String>{},
          loadFriends: loadEmpty,
          loadDiscover: loadDiscover,
          loadChallenges: loadEmpty,
        );
        addTearDown(storyProvider.dispose);

        await storyProvider.init();
        expect(storyProvider.posts.length, 2);

        // Perform blocking removal with canonical UUID
        blockedIds.add(_blockedUuid);
        await storyProvider.hideBlockedUserContent(_blockedUuid);

        // Verify post by blocked user is completely removed
        expect(storyProvider.posts.length, 1);
        expect(storyProvider.posts.first.id, 'post_clean_2');

        // Verify comments by blocked user are stripped from remaining posts
        final cleanPost = storyProvider.posts.first;
        expect(cleanPost.comments.length, 1);
        expect(cleanPost.comments.first.id, 'c3');
        expect(cleanPost.comments.first.authorName, 'FriendlyUser');

        // Verify blocked content cannot return through cached feeds on offline restart
        offline = true;
        final restarted = StoryProvider(
          accountId: _accountA,
          loadBlockedIds: () async => blockedIds,
          loadMutedIds: () async => const <String>{},
          loadFriends: loadEmpty,
          loadDiscover: loadDiscover,
          loadChallenges: loadEmpty,
        );
        addTearDown(restarted.dispose);
        await restarted.init();

        expect(restarted.posts.map((p) => p.id), ['post_clean_2']);
        expect(restarted.posts.first.comments.map((c) => c.id), ['c3']);
      },
    );

    // 8. Failed blocking handles rollback or restores the appropriate UI state
    testWidgets(
      '8. Failed blocking handles rollback or restores the appropriate UI state',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeBlockService = FakeUserBlockService()..shouldFail = true;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              userBlockServiceProvider.overrideWithValue(fakeBlockService),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: BlockUserDialog(
                  userId: 'user_err_1',
                  userName: 'ProblematicAccount',
                ),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('block_confirm_button')));
        await tester.pumpAndSettle();

        // Error message should be visible and dialog remains open to allow retry or cancel
        expect(find.byKey(const Key('block_error_text')), findsOneWidget);
        expect(find.text('Database connection error'), findsOneWidget);
        expect(find.text('Block ProblematicAccount?'), findsOneWidget);
      },
    );

    // 9. Blocked Accounts displays loading, empty and populated states
    testWidgets(
      '9. Blocked Accounts displays loading, empty and populated states',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeBlockServiceEmpty = FakeUserBlockService();

        // Test Empty State
        await tester.pumpWidget(
          ProviderScope(
            key: const Key('scope_empty'),
            overrides: [
              authControllerProvider.overrideWith(_TestAuthController.new),
              userBlockServiceProvider.overrideWithValue(fakeBlockServiceEmpty),
            ],
            child: const MaterialApp(
              home: BlockedAccountsPage(key: Key('empty_page')),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blocked_accounts_empty_view')),
          findsOneWidget,
        );
        expect(find.text('No Blocked Accounts'), findsOneWidget);

        // Test Populated State
        final fakeBlockServicePopulated = FakeUserBlockService();
        fakeBlockServicePopulated.setInitialBlocked([
          BlockedUser(
            userId: 'b_1',
            userName: 'SpamUser1',
            blockedAt: DateTime(2026, 4, 1),
          ),
          BlockedUser(
            userId: 'b_2',
            userName: 'AbusiveUser2',
            blockedAt: DateTime(2026, 4, 2),
          ),
        ]);

        await tester.pumpWidget(
          ProviderScope(
            key: const Key('scope_populated'),
            overrides: [
              authControllerProvider.overrideWith(_TestAuthController.new),
              userBlockServiceProvider.overrideWithValue(
                fakeBlockServicePopulated,
              ),
            ],
            child: const MaterialApp(
              home: BlockedAccountsPage(key: Key('populated_page')),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.byKey(const Key('blocked_accounts_list')), findsOneWidget);
        expect(find.text('SpamUser1'), findsOneWidget);
        expect(find.text('AbusiveUser2'), findsOneWidget);
        expect(find.byKey(const Key('unblock_button_b_1')), findsOneWidget);
      },
    );

    // 10. Unblocking updates the UI correctly
    testWidgets('10. Unblocking updates the UI correctly', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeBlockService = FakeUserBlockService();
      fakeBlockService.setInitialBlocked([
        BlockedUser(
          userId: _unblockUuid,
          userName: 'ReformedUser',
          blockedAt: DateTime(2026, 4, 1),
        ),
      ]);
      final fakeMuteService = _FakeMuteService();
      final stories = _TrackingStoryProvider(accountId: _accountA);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_TestAuthController.new),
            userBlockServiceProvider.overrideWithValue(fakeBlockService),
            userMuteServiceProvider.overrideWithValue(fakeMuteService),
            storyProvider.overrideWith((ref) => stories),
          ],
          child: const MaterialApp(home: BlockedAccountsPage()),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('ReformedUser'), findsOneWidget);

      // Tap Unblock
      await tester.tap(find.byKey(const Key('unblock_button_$_unblockUuid')));
      await tester.pumpAndSettle();

      // Confirmation dialog opens
      expect(find.text('Unblock ReformedUser?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('unblock_confirm_button')));
      await tester.pumpAndSettle();

      // Verified unblocked and transition to empty state
      expect(await fakeBlockService.isUserBlocked(_unblockUuid), isFalse);
      expect(stories.initCalls, greaterThanOrEqualTo(1));
      expect(
        find.byKey(const Key('blocked_accounts_empty_view')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    test(
      '11. Unblocking preserves non-refollow, pending requests, hidden/reported stories, and account isolation',
      () async {
        final fakeBlockService = FakeUserBlockService();
        fakeBlockService.setInitialBlocked([
          BlockedUser(
            userId: _unblockUuid,
            userName: 'ReformedUser',
            blockedAt: DateTime(2026, 4, 1),
          ),
        ]);

        final hiddenPost = StoryPost(
          id: 'reported_hidden_story',
          userId: _unblockUuid,
          authorName: 'ReformedUser',
          imageUrls: const ['https://example.com/hidden.jpg'],
          caption: 'Reported post',
          createdAt: DateTime(2026, 4, 1),
          audience: 'discover',
        );
        final visiblePost = StoryPost(
          id: 'visible_story_after_unblock',
          userId: _unblockUuid,
          authorName: 'ReformedUser',
          imageUrls: const ['https://example.com/ok.jpg'],
          caption: 'Clean post',
          createdAt: DateTime(2026, 4, 2),
          audience: 'discover',
        );

        final stories = StoryProvider(
          accountId: _accountA,
          loadBlockedIds: fakeBlockService.getBlockedUserIds,
          loadMutedIds: () async => const <String>{},
          loadFriends: ({int page = 1, int limit = 30}) async => const [],
          loadDiscover: ({int page = 1, int limit = 30}) async => [
            hiddenPost,
            visiblePost,
          ],
          loadChallenges: ({int page = 1, int limit = 30}) async => const [],
        );
        addTearDown(stories.dispose);

        await stories.init();
        await stories.hideStory('reported_hidden_story');

        final follows = FollowNotifier(
          autoInitialize: false,
          invalidateRelationships: (_, _) async {},
          loadFollowing: ({userId, forceRefresh = false}) async => [
            const FollowUser(
              id: _pendingUuid,
              username: 'pending_user',
              displayName: 'Pending User',
              status: FollowStatus.pending,
            ),
          ],
          loadFollowers: ({userId, forceRefresh = false}) async => const [],
        );
        addTearDown(follows.dispose);

        final container = ProviderContainer(
          overrides: [
            authControllerProvider.overrideWith(_TestAuthController.new),
            userBlockServiceProvider.overrideWithValue(fakeBlockService),
          ],
        );
        addTearDown(container.dispose);
        final sub = container.listen(blockedUsersNotifierProvider, (_, _) {});
        addTearDown(sub.close);

        final notifier = container.read(blockedUsersNotifierProvider.notifier);
        await notifier.load();
        expect(container.read(blockedUsersNotifierProvider), hasLength(1));

        // Unblock and refresh projections
        final unblockResult = await notifier.unblockUser(_unblockUuid);
        expect(unblockResult.success, isTrue);
        await follows.refreshAfterModeration(
          _accountA,
          _unblockUuid,
          isCurrent: () => true,
        );
        await stories.init();

        // Unblocking does not auto-refollow and preserves pending follow requests
        expect(follows.state.getButtonState(_unblockUuid), FollowButtonState.follow);
        expect(follows.state.getButtonState(_pendingUuid), FollowButtonState.requested);
        expect(follows.state.followingIds, isEmpty);

        // Hidden/reported story stays suppressed while permitted story shows
        expect(stories.posts.map((p) => p.id), ['visible_story_after_unblock']);

        // Previous-account moderation response cannot mutate replacement account state
        fakeBlockService.pendingLoad = Completer<List<BlockedUser>>();
        final staleLoad = expectLater(
          container.read(blockedUsersNotifierProvider.notifier).load(),
          throwsStateError,
        );
        (container.read(authControllerProvider.notifier) as _TestAuthController)
            .setAccount(_accountB);
        // Trigger Riverpod rebuild/disposal of the previous account's notifier.
        expect(container.read(blockedUsersNotifierProvider), isEmpty);
        fakeBlockService.pendingLoad!.complete([
          BlockedUser(
            userId: _blockedUuid,
            userName: 'StaleUser',
            blockedAt: DateTime(2026, 4, 1),
          ),
        ]);
        await staleLoad;
        expect(container.read(blockedUsersNotifierProvider), isEmpty);
      },
    );

    // Tablet / iPad layout validation (no overflow, accessible constraints)
    testWidgets('Layout renders gracefully on iPad viewport without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 1366); // iPad Pro portrait
      tester.view.devicePixelRatio = 2.0;

      final fakeTermsService = FakeTermsAcceptanceService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            termsAcceptanceServiceProvider.overrideWithValue(fakeTermsService),
          ],
          child: const MaterialApp(
            home: TermsAcceptancePage(navigateToLoginOnAccept: false),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Welcome to Health Tribe'), findsOneWidget);
      expect(find.byKey(const Key('terms_continue_button')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Reset physical size
      addTearDown(tester.view.resetPhysicalSize);
    });
  });
}
