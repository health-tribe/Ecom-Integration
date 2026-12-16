import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/features/community/presentation/screens/followers_following_page.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/models/follow_model.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/providers/moderation_refresh_provider.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/muted_users_provider.dart';
import 'package:health_tribe_app/core/services/compliance/user_block_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_block_service.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'package:health_tribe_app/features/settings/account/account_management_page.dart';
import 'package:health_tribe_app/features/settings/account/blocked_accounts_page.dart';
import 'package:health_tribe_app/features/settings/account/muted_accounts_page.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/profile_mute_action.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/block_user_dialog.dart';
import 'stage3b_moderation_visibility_test.dart' as b;
import 'account_lifecycle_gate_test.dart' as lifecycle;

const target = b.blockedId;
const actor = b.accountA;
const other = b.accountB;
const mutedUser = MutedUser(userId: target, displayName: 'Muted Person');

class Mutes extends ApiUserMuteService {
  List<MutedUser> users = [];
  bool failLoad = false, failWrite = false;
  int loads = 0, writes = 0;
  Completer<List<MutedUser>>? pendingLoad;
  Completer<void>? pendingWrite;
  @override
  Future<List<MutedUser>> getMutedUsers() async {
    loads++;
    if (failLoad) throw StateError('offline');
    return pendingLoad == null ? users : pendingLoad!.future;
  }

  @override
  Future<void> setMuted(String userId, bool muted) async {
    writes++;
    if (pendingWrite != null) await pendingWrite!.future;
    if (failWrite) throw StateError('rejected');
    users = muted ? [mutedUser] : [];
  }
}

class Blocks extends b.Blocks {
  int unblocks = 0, blocks = 0;
  bool failWrite = false;
  Completer<void>? pendingWrite;
  @override
  Future<UnblockUserResult> unblockUser(String userId) async {
    unblocks++;
    if (pendingWrite != null) await pendingWrite!.future;
    if (failWrite) return UnblockUserResult.failure(userId, 'Rejected');
    return super.unblockUser(userId);
  }

  @override
  Future<BlockUserResult> blockUser({
    required String userId,
    required String userName,
    String? avatarUrl,
    String? reason,
  }) async {
    blocks++;
    if (pendingWrite != null) await pendingWrite!.future;
    if (failWrite) return BlockUserResult.failure('Rejected');
    final user = BlockedUser(
      userId: userId,
      userName: userName,
      blockedAt: DateTime(2026),
    );
    users = [user];
    return BlockUserResult.success(user, isServerConfirmed: true);
  }
}

class Harness {
  final mutes = Mutes();
  final blocks = Blocks();
  int feedRefreshes = 0, relationshipRefreshes = 0;
  late final ProviderContainer container = ProviderContainer(
    overrides: [
      authControllerProvider.overrideWith(b.TestAuth.new),
      userMuteServiceProvider.overrideWithValue(mutes),
      userBlockServiceProvider.overrideWithValue(blocks),
      moderationFeedRefreshProvider.overrideWithValue(() async {
        feedRefreshes++;
      }),
      moderationRelationshipRefreshProvider.overrideWithValue((id) async {
        relationshipRefreshes++;
      }),
    ],
  );
  Future<void> mount(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: child),
      ),
    );
    await tester.pump();
  }

  void account(String? id) =>
      (container.read(authControllerProvider.notifier) as b.TestAuth)
          .setAccount(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('stage3c-');
    Hive.init(temp.path);
  });
  tearDown(() async {
    await HiveService.instance.closeAll();
    await Hive.close();
    if (temp.existsSync()) {
      await temp.delete(recursive: true);
    }
  });

  test(
    'mute HTTP contract uses GET pagination and PUT/DELETE exact canonical UUID',
    () async {
      final calls = <String>[];
      final service = ApiUserMuteService(
        request: (method, path, params) async {
          calls.add('$method $path ${params?["offset"] ?? ""}');
          if (method == 'GET')
            return ApiResponse(
              success: true,
              data: {
                'items': List.generate(
                  params!['offset'] == '0' ? 100 : 1,
                  (i) => {'muted_user_id': i == 0 ? target : other},
                ),
              },
            );
          return ApiResponse(
            success: true,
            data: {'user_id': target, 'active': method == 'PUT'},
          );
        },
      );
      expect(await service.getMutedUserIds(), {target, other});
      await service.setMuted(target.toUpperCase(), true);
      await service.setMuted(target, false);
      expect(calls, [
        'GET api/moderation/mutes 0',
        'GET api/moderation/mutes 100',
        'PUT api/moderation/mutes/$target ',
        'DELETE api/moderation/mutes/$target ',
      ]);
      await expectLater(
        service.setMuted('Muted Person', true),
        throwsArgumentError,
      );
    },
  );

  test(
    'mute rejects transport failures, wrong active flag and wrong confirmation identity',
    () async {
      for (final response in [
        ApiResponse(success: false),
        ApiResponse(success: true, data: {'user_id': target, 'active': false}),
        ApiResponse(success: true, data: {'user_id': other, 'active': true}),
      ]) {
        final service = ApiUserMuteService(
          request: (_, _, _) async => response,
        );
        await expectLater(service.setMuted(target, true), throwsStateError);
      }
    },
  );

  test(
    'mute service rejects a late response and stops pagination after account change',
    () async {
      var active = true;
      var calls = 0;
      final service = ApiUserMuteService(
        isSessionCurrent: () => active,
        request: (_, _, _) async {
          calls++;
          active = false;
          return ApiResponse(
            success: true,
            data: {
              'items': List.generate(100, (_) => {'muted_user_id': target}),
            },
          );
        },
      );
      await expectLater(service.getMutedUsers(), throwsStateError);
      expect(calls, 1);
    },
  );

  test('blocked retrieval preserves all backend pages and metadata', () async {
    final offsets = <int>[];
    final service = ApiUserBlockService(
      fetchPage: (offset) async {
        offsets.add(offset);
        return ApiResponse(
          success: true,
          data: {
            'items': List.generate(
              offset == 0 ? 100 : 1,
              (_) => {
                'blocked_user_id': target,
                'full_name': 'Blocked Person',
                'avatar_url': 'https://example.com/avatar',
              },
            ),
          },
        );
      },
    );
    final users = await service.getBlockedUsers();
    expect(users, hasLength(101));
    expect(offsets, [0, 100]);
    expect(users.first.userName, 'Blocked Person');
    expect(users.first.avatarUrl, isNotNull);
  });

  test(
    'mute notifier confirms writes, prevents duplicates and preserves state on failure',
    () async {
      final service = Mutes();
      final notifier = MutedUsersNotifier(service);
      await notifier.load();
      service.pendingWrite = Completer<void>();
      final write = notifier.setMuted(target, true);
      expect(notifier.state.contains(target), isFalse);
      await expectLater(notifier.setMuted(target, true), throwsStateError);
      expect(service.writes, 1);
      service.pendingWrite!.complete();
      await write;
      expect(notifier.state.contains(target), isTrue);
      service.pendingWrite = null;
      service.failWrite = true;
      await expectLater(notifier.setMuted(target, false), throwsStateError);
      expect(notifier.state.contains(target), isTrue);
      expect(notifier.state.busy, isEmpty);
      service.failWrite = false;
      await notifier.setMuted(target, false);
      expect(notifier.state.users, isEmpty);
      notifier.dispose();
    },
  );

  for (final initiallyMuted in [true, false]) {
    testWidgets(
      'profile action loads initial mute=$initiallyMuted and changes only on success',
      (tester) async {
        final h = Harness();
        if (initiallyMuted) h.mutes.users = [mutedUser];
        addTearDown(h.container.dispose);
        await h.mount(
          tester,
          const Scaffold(
            body: ProfileMuteAction(userId: target, userName: 'Person'),
          ),
        );
        await tester.pumpAndSettle();
        final initialLabel = initiallyMuted ? 'Unmute User' : 'Mute User';
        expect(find.text(initialLabel), findsOneWidget);
        h.mutes.failWrite = true;
        await tester.tap(find.text(initialLabel));
        await tester.pumpAndSettle();
        expect(find.text(initialLabel), findsOneWidget);
        expect(h.feedRefreshes, 0);
        expect(find.textContaining('Unable to change mute'), findsOneWidget);
        h.mutes.failWrite = false;
        h.mutes.pendingWrite = Completer<void>();
        await tester.tap(find.text(initialLabel));
        await tester.pump();
        expect(
          tester
              .widget<ListTile>(find.byKey(const Key('profile_mute_action')))
              .enabled,
          isFalse,
        );
        expect(h.mutes.writes, 2);
        h.mutes.pendingWrite!.complete();
        await tester.pumpAndSettle();
        expect(
          find.text(initiallyMuted ? 'Mute User' : 'Unmute User'),
          findsOneWidget,
        );
        expect(h.feedRefreshes, 1);
        expect(h.blocks.blocks, 0);
        expect(h.relationshipRefreshes, 0);
      },
    );
  }

  testWidgets(
    'profile mute status failure offers retry instead of assuming unmuted',
    (tester) async {
      final h = Harness();
      h.mutes.failLoad = true;
      addTearDown(h.container.dispose);
      await h.mount(
        tester,
        const Scaffold(
          body: ProfileMuteAction(userId: target, userName: 'Person'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry mute status'), findsOneWidget);
      expect(find.text('Mute User'), findsNothing);
      expect(h.mutes.writes, 0);
      h.mutes.failLoad = false;
      h.mutes.users = [mutedUser];
      await tester.tap(find.text('Retry mute status'));
      await tester.pumpAndSettle();
      expect(find.text('Unmute User'), findsOneWidget);
    },
  );

  testWidgets(
    'muted page loading, error, retry, confirmation and duplicate protection',
    (tester) async {
      final h = Harness();
      h.mutes.pendingLoad = Completer<List<MutedUser>>();
      addTearDown(h.container.dispose);
      await h.mount(tester, const MutedAccountsPage());
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      h.mutes.pendingLoad!.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      h.mutes.pendingLoad = null;
      h.mutes.users = [mutedUser];
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Muted Person'), findsOneWidget);
      h.mutes.pendingWrite = Completer<void>();
      await tester.tap(find.byKey(const Key('unmute_button_$target')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Unmute'));
      await tester.pump();
      expect(h.mutes.writes, 1);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const Key('unmute_button_$target')),
            )
            .onPressed,
        isNull,
      );
      h.mutes.pendingWrite!.complete();
      await tester.pumpAndSettle();
      expect(find.text('No muted accounts'), findsOneWidget);
      expect(h.feedRefreshes, 1);
    },
  );

  testWidgets('muted page failed unmute retains row and shows error', (
    tester,
  ) async {
    final h = Harness();
    h.mutes.users = [mutedUser];
    h.mutes.failWrite = true;
    addTearDown(h.container.dispose);
    await h.mount(tester, const MutedAccountsPage());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('unmute_button_$target')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Unmute'));
    await tester.pumpAndSettle();
    expect(find.text('Muted Person'), findsOneWidget);
    expect(find.text('Unable to unmute. Try again.'), findsOneWidget);
    expect(h.feedRefreshes, 0);
  });

  testWidgets(
    'blocked page loading/error/retry and confirmed unblock refreshes both projections',
    (tester) async {
      final h = Harness();
      h.blocks.pending = Completer<List<BlockedUser>>();
      addTearDown(h.container.dispose);
      await h.mount(tester, const BlockedAccountsPage());
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      h.blocks.pending!.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      h.blocks.pending = null;
      h.blocks.users = [b.blocked()];
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      h.blocks.pendingWrite = Completer<void>();
      await tester.tap(find.byKey(const Key('unblock_button_$target')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unblock_confirm_button')));
      await tester.pump();
      expect(h.blocks.unblocks, 1);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const Key('unblock_button_$target')),
            )
            .onPressed,
        isNull,
      );
      h.blocks.pendingWrite!.complete();
      await tester.pumpAndSettle();
      expect(find.text('No Blocked Accounts'), findsOneWidget);
      expect(h.feedRefreshes, 1);
      expect(h.relationshipRefreshes, 1);
      expect(h.container.read(blockedUsersNotifierProvider), isEmpty);
    },
  );

  testWidgets(
    'failed unblock preserves canonical state and performs no projection refresh',
    (tester) async {
      final h = Harness();
      h.blocks.users = [b.blocked()];
      h.blocks.failWrite = true;
      addTearDown(h.container.dispose);
      await h.mount(tester, const BlockedAccountsPage());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unblock_button_$target')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unblock_confirm_button')));
      await tester.pumpAndSettle();
      expect(h.container.read(blockedUsersNotifierProvider), hasLength(1));
      expect(find.text('Rejected'), findsOneWidget);
      expect(h.feedRefreshes, 0);
      expect(h.relationshipRefreshes, 0);
    },
  );

  for (final muted in [true, false]) {
    testWidgets(
      '${muted ? "Muted" : "Blocked"} page discards delayed previous-account lists',
      (tester) async {
        final h = Harness();
        addTearDown(h.container.dispose);
        final oldMutes = Completer<List<MutedUser>>();
        final oldBlocks = Completer<List<BlockedUser>>();
        if (muted) {
          h.mutes.pendingLoad = oldMutes;
        } else {
          h.blocks.pending = oldBlocks;
        }
        await h.mount(
          tester,
          muted ? const MutedAccountsPage() : const BlockedAccountsPage(),
        );
        h.mutes.pendingLoad = null;
        h.blocks.pending = null;
        h.account(other);
        await tester.pumpAndSettle();
        if (muted) {
          oldMutes.complete([mutedUser]);
        } else {
          oldBlocks.complete([b.blocked()]);
        }
        await tester.pumpAndSettle();
        expect(
          find.text(muted ? 'Muted Person' : 'Same display name'),
          findsNothing,
        );
        expect(
          find.text(muted ? 'No muted accounts' : 'No Blocked Accounts'),
          findsOneWidget,
        );
        h.account(null);
        await tester.pumpAndSettle();
        expect(find.text('Sign in to manage accounts.'), findsOneWidget);
      },
    );
  }

  test(
    'unblock does not refollow and preserves pending requests and hidden/reported stories',
    () async {
      final blocks = Blocks()..users = [b.blocked()];
      final notifier = BlockedUsersNotifier(blocks);
      final feeds = b.Feeds()
        ..first = [
          b.post('hidden', author: target),
          b.post('eligible', author: target),
        ];
      final stories = feeds.provider(
        blocks: () async {
          await notifier.load();
          return notifier.state.map((u) => u.userId).toSet();
        },
      );
      final stop = notifier.addListener(
        (users) => stories.updateBlockedIds(users.map((u) => u.userId).toSet()),
      );
      await stories.init();
      await stories.hideStory('hidden');
      final events = <String>[];
      final follows = FollowNotifier(
        autoInitialize: false,
        invalidateRelationships: (a, t) async {
          events.add('invalidate:$a:$t');
        },
        loadFollowing: ({userId, forceRefresh = false}) async {
          events.add('following:$forceRefresh');
          return [
            const FollowUser(
              id: other,
              username: 'pending',
              displayName: 'Pending',
              status: FollowStatus.pending,
            ),
          ];
        },
        loadFollowers: ({userId, forceRefresh = false}) async {
          events.add('followers:$forceRefresh');
          return [];
        },
      );
      await notifier.unblockUser(target);
      await follows.refreshAfterModeration(
        actor,
        target,
        isCurrent: () => true,
      );
      await stories.init();
      expect(stories.posts.map((p) => p.id), ['eligible']);
      expect(follows.state.getButtonState(target), FollowButtonState.follow);
      expect(follows.state.getButtonState(other), FollowButtonState.requested);
      expect(follows.state.followingIds, isEmpty);
      expect(follows.state.getFollowersCount(actor, 42), 0);
      expect(events, [
        'invalidate:$actor:$target',
        'following:true',
        'followers:true',
      ]);
      stop();
      stories.dispose();
      notifier.dispose();
      follows.dispose();
    },
  );

  test(
    'mute filters all cached feeds, preserves comments and leaves personal hides after unmute',
    () async {
      final feeds = b.Feeds()
        ..first = [
          b.post('muted', author: target),
          b.post('hidden'),
          b.post('visible'),
        ];
      var muted = <String>{target};
      StoryProvider build() => StoryProvider(
        accountId: actor,
        loadBlockedIds: () async => {},
        loadMutedIds: () async => muted,
        loadFriends: feeds.load,
        loadDiscover: feeds.load,
        loadChallenges: feeds.load,
      );
      final stories = build();
      await stories.init();
      await stories.hideStory('hidden');
      for (final posts in [
        stories.friendsPosts,
        stories.discoverPosts,
        stories.challengesPosts,
      ]) {
        expect(posts.map((p) => p.id), ['visible']);
        expect(
          posts.single.comments.any((c) => c.userId == target.toUpperCase()),
          isTrue,
        );
      }
      stories.dispose();
      feeds.fail = true;
      final restarted = build();
      await restarted.init();
      expect(restarted.posts.map((p) => p.id), ['visible']);
      muted = {};
      restarted.updateMutedIds({});
      feeds.fail = false;
      await restarted.init();
      expect(
        restarted.posts.map((p) => p.id),
        containsAll(['muted', 'visible']),
      );
      expect(restarted.posts.any((p) => p.id == 'hidden'), isFalse);
      restarted.dispose();
    },
  );

  test(
    'follow projection refresh ignores an expired account response',
    () async {
      var active = true;
      final pending = Completer<List<FollowUser>>();
      final follows = FollowNotifier(
        autoInitialize: false,
        invalidateRelationships: (_, _) async {},
        loadFollowing: ({userId, forceRefresh = false}) => pending.future,
        loadFollowers: ({userId, forceRefresh = false}) async => [],
      );
      final refresh = follows.refreshAfterModeration(
        actor,
        target,
        isCurrent: () => active,
      );
      await Future<void>.delayed(Duration.zero);
      active = false;
      pending.complete([
        const FollowUser(id: target, username: 'Old', displayName: 'Old'),
      ]);
      await refresh;
      expect(follows.state.followingIds, isEmpty);
      follows.dispose();
    },
  );

  for (final failure in [false, true]) {
    testWidgets(
      'existing block dialog success/failure=$failure synchronizes only confirmed blocks',
      (tester) async {
        final h = Harness();
        addTearDown(h.container.dispose);
        h.blocks.failWrite = failure;
        final stories = h.container.read(storyProvider);
        await h.mount(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => BlockUserDialog.show(
                  context,
                  userId: target,
                  userName: 'Person',
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        try {
          await tester.tap(find.text('Open'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.byKey(const Key('block_confirm_button')));
          for (var i = 0; i < 60; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
            if (stories.hasPendingCacheWrites) continue;
            if (failure) {
              if (find.byKey(const Key('block_error_text')).evaluate().isNotEmpty) {
                break;
              }
            } else if (find.byType(BlockUserDialog).evaluate().isEmpty) {
              break;
            }
          }
          await tester.pump(const Duration(milliseconds: 300));
          expect(h.blocks.blocks, 1);
          expect(h.relationshipRefreshes, failure ? 0 : 1);
          expect(
            h.container.read(blockedUsersNotifierProvider).length,
            failure ? 0 : 1,
          );
          expect(
            find.byKey(const Key('block_error_text')),
            failure ? findsOneWidget : findsNothing,
          );
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.runAsync(() async {
            while (stories.hasPendingCacheWrites) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
            }
          });
          var closeDone = false;
          final closeFuture = HiveService.instance.closeAll().whenComplete(
            () => closeDone = true,
          );
          for (var i = 0; i < 60 && !closeDone; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
          }
          await tester.runAsync(() => closeFuture);
        }
      },
    );
  }

  testWidgets(
    'account controls navigate to both pages and preserve deletion navigation',
    (tester) async {
      final h = Harness();
      final api = lifecycle.FakeApiClient();
      final container = ProviderContainer(
        parent: h.container,
        overrides: [
          apiClientProvider.overrideWithValue(api),
          authProvider.overrideWith((ref) => AuthProvider()),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(h.container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: AccountManagementPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Profile Privacy'), findsOneWidget);
      expect(find.text('Delete Account'), findsOneWidget);
      await tester.tap(find.byKey(const Key('account_blocked_accounts')));
      await tester.pumpAndSettle();
      expect(find.text('No Blocked Accounts'), findsOneWidget);
      Navigator.of(tester.element(find.byType(BlockedAccountsPage))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account_muted_accounts')));
      await tester.pumpAndSettle();
      expect(find.text('No muted accounts'), findsOneWidget);
    },
  );
  test('relationship refresh publishes invalidation and stale callbacks cannot refresh another account', () async {
    var loads = 0;
    final follows = FollowNotifier(autoInitialize: false,
      invalidateRelationships: (_, _) async {},
      loadFollowing: ({userId, forceRefresh = false}) async { loads++; return []; },
      loadFollowers: ({userId, forceRefresh = false}) async { loads++; return []; });
    final container = ProviderContainer(overrides: [
      authControllerProvider.overrideWith(b.TestAuth.new),
      followProvider.overrideWith((ref) => follows),
    ]);
    final refresh = container.read(moderationRelationshipRefreshProvider);
    expect(container.read(moderationRelationshipRevisionProvider), 0);
    await refresh(target);
    expect(loads, 2);
    expect(container.read(moderationRelationshipRevisionProvider), 1);
    (container.read(authControllerProvider.notifier) as b.TestAuth).setAccount(other);
    await refresh(target);
    expect(loads, 2);
    expect(container.read(moderationRelationshipRevisionProvider), 0);
    container.dispose();
  });

  test('in-flight mute mutation cannot change replacement account state', () async {
    final h = Harness();
    final notifier = h.container.read(mutedUsersNotifierProvider.notifier);
    await notifier.load(); h.mutes.pendingWrite = Completer<void>();
    final write = expectLater(notifier.setMuted(target, true), throwsStateError);
    h.account(other);
    expect(h.container.read(mutedUsersNotifierProvider).users, isEmpty);
    h.mutes.pendingWrite!.complete(); await write;
    expect(h.container.read(mutedUsersNotifierProvider).users, isEmpty);
    h.container.dispose();
  });

  test('unblock coalesces duplicate requests and retains confirmed removal if reload fails', () async {
    final blocks = Blocks()..users = [b.blocked()];
    final notifier = BlockedUsersNotifier(blocks); await notifier.load();
    blocks.pendingWrite = Completer<void>();
    final first = notifier.unblockUser(target);
    final duplicate = notifier.unblockUser(target);
    expect(blocks.unblocks, 1);
    blocks.fail = true; blocks.pendingWrite!.complete();
    expect((await first).isServerConfirmed, isTrue);
    expect((await duplicate).success, isTrue);
    expect(notifier.state, isEmpty); notifier.dispose();
  });

  testWidgets('pending deletion does not expose new moderation navigation', (tester) async {
    final api = lifecycle.FakeApiClient()..status = 'deletion_pending';
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(api), authProvider.overrideWith((ref) => AuthProvider()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
      child: const MaterialApp(home: AccountManagementPage())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_blocked_accounts')), findsNothing);
    expect(find.byKey(const Key('account_muted_accounts')), findsNothing);
    expect(find.text('Keep My Account'), findsOneWidget);
  });

  testWidgets('followers and suggestion lists reload after moderation invalidation', (tester) async {
    // Supply test font assets so this behavioral test never downloads fonts.
    const codec = StandardMessageCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (message) async {
      final path = utf8.decode(message!.buffer.asUint8List());
      if (path == 'AssetManifest.bin') {
        return codec.encodeMessage({for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold'])
          'fonts/Inter-$weight.ttf': [{'asset': 'fonts/Inter-$weight.ttf'}]});
      }
      if (path.endsWith('.ttf')) return ByteData(0);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', null));
    const person = FollowUser(id: target, username: 'person', displayName: 'Person');
    var freshReads = 0, suggestionReads = 0;
    Future<List<FollowUser>> load({String? userId, bool forceRefresh = false}) async {
      if (forceRefresh) freshReads++;
      return [person];
    }
    final h = Harness(); addTearDown(h.container.dispose);
    await h.mount(tester, FollowersFollowingPage(initialTab: FollowersFollowingTab.followers,
      userName: 'Viewer', loadFollowers: load, loadFollowing: load,
      loadSuggestions: () async { suggestionReads++; return [person]; }));
    await tester.pumpAndSettle();
    expect(find.text('Person'), findsOneWidget);
    final readsBefore = freshReads;
    h.blocks.users = [b.blocked()];
    await h.container.read(blockedUsersNotifierProvider.notifier).load();
    h.container.read(moderationRelationshipRevisionProvider.notifier).state++;
    await tester.pumpAndSettle();
    expect(freshReads, readsBefore + 2); expect(suggestionReads, 2);
    expect(find.text('Person'), findsNothing);
    expect(find.text('No followers yet'), findsOneWidget);
  });

  test('older following request cannot undo the moderation refresh', () async {
    final old = Completer<List<FollowUser>>();
    var calls = 0;
    final follows = FollowNotifier(autoInitialize: false,
      invalidateRelationships: (_, _) async {},
      loadFollowing: ({userId, forceRefresh = false}) async {
        calls++;
        return calls == 1 ? old.future : [];
      },
      loadFollowers: ({userId, forceRefresh = false}) async => []);
    final first = follows.init(actor);
    await follows.refreshAfterModeration(actor, target, isCurrent: () => true);
    old.complete([const FollowUser(id: target, username: 'Old', displayName: 'Old')]);
    await first;
    expect(follows.state.followingIds, isEmpty);
    follows.dispose();
  });

}
