import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/core/services/compliance/user_block_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_block_service.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/report_content_dialog.dart';

const accountA = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
const accountB = 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
const blockedId = 'cccccccc-cccc-4ccc-cccc-cccccccccccc';
const allowedId = 'dddddddd-dddd-4ddd-dddd-dddddddddddd';

StoryPost post(String id, {String? author = allowedId, String? name}) => StoryPost(
  id: id, userId: author, authorName: name ?? 'Same display name',
  imageUrls: [], caption: id, audience: 'discover', createdAt: DateTime(2026),
  comments: [
    StoryComment(id: 'blocked-comment', userId: blockedId.toUpperCase(),
      authorName: 'Someone', text: 'blocked', createdAt: DateTime(2026)),
    StoryComment(id: 'name-is-uuid', userId: allowedId,
      authorName: blockedId, text: 'allowed', createdAt: DateTime(2026)),
    StoryComment(id: 'missing-uuid', authorName: blockedId,
      text: 'allowed', createdAt: DateTime(2026)),
  ],
);

class Feeds {
  List<StoryPost> first = [post('blocked', author: blockedId), post('allowed')];
  List<StoryPost> next = [post('blocked-next', author: blockedId), post('next')];
  bool fail = false;
  final pages = <int>[];
  Future<List<StoryPost>> load({int page = 1, int limit = 30}) async {
    pages.add(page);
    if (fail) throw StateError('offline');
    return page == 1 ? first : next;
  }
  StoryProvider provider({String? account = accountA,
    Future<Set<String>> Function()? blocks}) => StoryProvider(
    accountId: account, loadBlockedIds: blocks ?? () async => {blockedId},
    loadFriends: load, loadDiscover: load, loadChallenges: load,
  );
}

class Blocks extends MockUserBlockService {
  List<BlockedUser> users = [];
  int loads = 0;
  Completer<List<BlockedUser>>? pending;
  bool fail = false;
  @override
  Future<List<BlockedUser>> getBlockedUsers() async {
    loads++;
    if (fail) throw StateError('block backend unavailable');
    return pending == null ? users : pending!.future;
  }
  @override
  Future<UnblockUserResult> unblockUser(String userId) async {
    users = users.where((u) => u.userId != userId).toList();
    return UnblockUserResult.success(userId, isServerConfirmed: true);
  }
}
BlockedUser blocked() => BlockedUser(userId: blockedId,
  userName: 'Same display name', blockedAt: DateTime(2026));

class TestAuth extends AuthController {
  @override
  AuthState build() => Authenticated(userId: accountA, expiresAt: DateTime(2030));
  void setAccount(String? id) => state = id == null
    ? const Unauthenticated()
    : Authenticated(userId: id, expiresAt: DateTime(2030));
}

class Reports implements IContentReportService {
  ContentReportResult result = ContentReportResult.failure('Rejected');
  Completer<ContentReportResult>? pending;
  final requests = <ContentReportRequest>[];
  @override
  Future<ContentReportResult> submitReport(ContentReportRequest request) async {
    requests.add(request);
    return pending == null ? result : pending!.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    directory = await Directory.systemTemp.createTemp('stage3b-test-');
    Hive.init(directory.path);
  });
  tearDown(() async {
    await HiveService.instance.closeAll();
    await Hive.close();
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
    }
  });

  test('canonical UUID filtering covers all feeds and preserves matching names', () async {
    final feeds = Feeds();
    feeds.first.add(post('name-only', author: null, name: blockedId));
    final stories = feeds.provider();
    await stories.init();
    for (final items in [stories.friendsPosts, stories.discoverPosts, stories.challengesPosts]) {
      expect(items.map((p) => p.id), containsAll(['allowed', 'name-only']));
      expect(items.map((p) => p.id), isNot(contains('blocked')));
      expect(items.first.comments.map((c) => c.id), ['name-is-uuid', 'missing-uuid']);
    }
    await stories.hideBlockedUserContent('Same display name');
    expect(stories.posts, hasLength(2));
    await stories.hideBlockedUserContent(allowedId.toUpperCase());
    expect(stories.posts.map((p) => p.id), ['name-only']);
    stories.dispose();
  });

  test('backend block loader reads every page and rejects errors and stale sessions', () async {
    final offsets = <int>[];
    var active = true;
    final service = ApiUserBlockService(isSessionCurrent: () => active,
      fetchPage: (offset) async {
        offsets.add(offset);
        return ApiResponse(success: true, data: {'items': List.generate(
          offset == 0 ? 100 : 1, (_) => {'blocked_user_id': blockedId})});
      });
    expect(await service.getBlockedUsers(), hasLength(101));
    expect(offsets, [0, 100]);
    active = false;
    await expectLater(service.getBlockedUsers(), throwsStateError);
    final failed = ApiUserBlockService(fetchPage: (_) async => ApiResponse(success: false));
    await expectLater(failed.getBlockedUsers(), throwsStateError);
    expect(() => ApiUserBlockService.parseBlockedUsers({'items': [{'blocked_user_id': 'display name'}]}), throwsArgumentError);
  });

  test('cache restoration and restart never expose blocked or hidden stories', () async {
    final feeds = Feeds();
    final first = feeds.provider();
    await first.init();
    await first.hideStory('allowed');
    expect(first.posts, isEmpty);
    first.dispose();
    feeds.fail = true;
    final restarted = feeds.provider();
    final seen = <String>[];
    restarted.addListener(() => seen.addAll(restarted.posts.map((p) => p.id)));
    await restarted.init();
    expect(seen, isEmpty);
    expect(restarted.posts, isEmpty);
    final other = feeds.provider(account: accountB, blocks: () async => {});
    await other.init();
    expect(other.posts, isEmpty, reason: 'Other account cannot restore A cache');
    feeds.fail = false;
    await other.init();
    expect(other.posts.map((p) => p.id), containsAll(['allowed', 'blocked']));
    restarted.dispose(); other.dispose();
  });

  test('Friends and Discover pagination and refresh suppress blocked and hidden IDs', () async {
    final feeds = Feeds();
    feeds.first = List.generate(30, (i) => post('first-$i'));
    final stories = feeds.provider();
    await stories.init();
    await stories.hideStory('next');
    await stories.loadMoreFriendsPosts();
    await stories.loadMoreDiscoverPosts();
    expect(feeds.pages.where((p) => p == 2), hasLength(2));
    for (final items in [stories.friendsPosts, stories.discoverPosts]) {
      expect(items, hasLength(30));
      expect(items.any((p) => p.id == 'next' || p.id == 'blocked-next'), isFalse);
    }
    feeds.first = feeds.next;
    await stories.init();
    expect(stories.posts, isEmpty);
    stories.dispose();
  });

  test('failed block retrieval withholds cached content and retry recovers', () async {
    final feeds = Feeds();
    final first = feeds.provider();
    await first.init(); first.dispose();
    var failing = true;
    final stories = feeds.provider(blocks: () async {
      if (failing) throw StateError('backend unavailable');
      return {blockedId};
    });
    await stories.init();
    expect(stories.visibilityError, isNotNull);
    expect(stories.posts, isEmpty);
    failing = false;
    await stories.init();
    expect(stories.visibilityError, isNull);
    expect(stories.posts.map((p) => p.id), ['allowed']);
    stories.dispose();
  });

  test('account switch discards pending blocks and replaces feed state', () async {
    final blocks = Blocks()..pending = Completer<List<BlockedUser>>();
    final container = ProviderContainer(overrides: [
      authControllerProvider.overrideWith(TestAuth.new),
      userBlockServiceProvider.overrideWithValue(blocks),
    ]);
    final oldStories = container.read(storyProvider);
    final oldBlocks = container.read(blockedUsersNotifierProvider.notifier);
    final loading = expectLater(oldBlocks.load(), throwsStateError);
    (container.read(authControllerProvider.notifier) as TestAuth).setAccount(accountB);
    final newStories = container.read(storyProvider);
    expect(identical(oldStories, newStories), isFalse);
    expect(newStories.accountId, accountB);
    blocks.pending!.complete([blocked()]);
    await loading;
    expect(container.read(blockedUsersNotifierProvider), isEmpty);
    expect(newStories.posts, isEmpty);
    (container.read(authControllerProvider.notifier) as TestAuth).setAccount(null);
    expect(container.read(storyProvider).accountId, isNull);
    await expectLater(container.read(storyProvider).hideStory('allowed'), throwsStateError);
    container.dispose();
  });

  test('local insertions cannot reintroduce hidden or blocked posts', () async {
    final feeds = Feeds();
    var inserted = post('local-blocked', author: blockedId);
    final stories = StoryProvider(accountId: accountA,
      loadBlockedIds: () async => {blockedId},
      loadFriends: feeds.load, loadDiscover: feeds.load, loadChallenges: feeds.load,
      createStory: ({required caption, required imageUrls, required audience, location}) async => inserted);
    await stories.init();
    await stories.addPost('caption', [], 'friends');
    expect(stories.friendsPosts.any((p) => p.id == 'local-blocked'), isFalse);
    await stories.hideStory('local-hidden');
    inserted = post('local-hidden');
    await stories.addPost('caption', [], 'discover');
    expect(stories.discoverPosts.any((p) => p.id == 'local-hidden'), isFalse);
    stories.dispose();
  });

  test('superseded block loads fail closed instead of publishing an empty list', () async {
    final service = Blocks()..pending = Completer<List<BlockedUser>>();
    final notifier = BlockedUsersNotifier(service);
    final first = expectLater(notifier.load(), throwsStateError);
    final second = notifier.load();
    service.pending!.complete([blocked()]);
    await first; await second;
    expect(notifier.state.single.userId, blockedId);
    notifier.dispose();
  });

  test('late feed responses cannot populate a replacement account or its cache', () async {
    final pending = Completer<List<StoryPost>>();
    final started = Completer<void>();
    Future<List<StoryPost>> delayed({int page = 1, int limit = 30}) {
      if (!started.isCompleted) started.complete();
      return pending.future;
    }
    final old = StoryProvider(accountId: accountA, loadBlockedIds: () async => {},
      loadFriends: delayed, loadDiscover: delayed, loadChallenges: delayed);
    final oldInit = old.init();
    await started.future;
    old.dispose();
    final replacement = Feeds().provider(account: accountB);
    await replacement.init();
    pending.complete([post('old-account-only')]);
    await oldInit;
    expect(replacement.posts.map((p) => p.id), ['allowed']);
    replacement.dispose();
    final offline = Feeds()..fail = true;
    final restored = offline.provider(account: accountB);
    await restored.init();
    expect(restored.posts.map((p) => p.id), ['allowed']);
    restored.dispose();
  });

  test('backend discards an in-flight response after session change', () async {
    var active = true;
    final pending = Completer<ApiResponse>();
    final service = ApiUserBlockService(isSessionCurrent: () => active,
      fetchPage: (_) => pending.future);
    final loading = expectLater(service.getBlockedUsers(), throwsStateError);
    active = false;
    pending.complete(ApiResponse(success: true, data: {'items': []}));
    await loading;
  });

  test('successful unblock reloads authoritative list and notifies feeds', () async {
    final blocks = Blocks()..users = [blocked()];
    final notifier = BlockedUsersNotifier(blocks);
    final feeds = Feeds();
    final stories = feeds.provider(blocks: () async {
      await notifier.load(); return notifier.state.map((u) => u.userId).toSet();
    });
    final stop = notifier.addListener((users) => stories.updateBlockedIds(users.map((u) => u.userId).toSet()));
    await stories.init();
    expect(stories.posts.map((p) => p.id), ['allowed']);
    final result = await notifier.unblockUser(blockedId);
    expect(result.success, isTrue); expect(blocks.loads, 2);
    expect(stories.posts.map((p) => p.id), contains('blocked'));
    while (stories.hasPendingCacheWrites) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    stop(); notifier.dispose(); stories.dispose();
  });

  for (final outcome in ['success', 'failure', 'unconfirmed', 'cancel', 'cancel-pending', 'user']) {
    testWidgets('report dialog $outcome suppresses only confirmed story reports', (tester) async {
      final feeds = Feeds()..first.add(post('unreported-same-author'));
      final stories = feeds.provider();
      await tester.runAsync(stories.init);
      final reports = Reports();
      if (outcome == 'cancel-pending') reports.pending = Completer<ContentReportResult>();
      if (outcome == 'success' || outcome == 'user') {
        reports.result = ContentReportResult.success(reportId: 'report', isServerConfirmed: true);
      } else if (outcome == 'unconfirmed') {
        reports.result = ContentReportResult.success(reportId: 'report');
      }
      final container = ProviderContainer(overrides: [
        storyProvider.overrideWith((ref) => stories),
        contentReportServiceProvider.overrideWithValue(reports),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(container: container,
        child: MaterialApp(home: Builder(builder: (context) => Scaffold(
          body: TextButton(onPressed: () => ReportContentDialog.show(context,
            reportedUserId: allowedId, contentId: 'allowed',
            contentType: outcome == 'user' ? ContentReportType.userProfile : ContentReportType.storyPost),
            child: const Text('Report')))))));
      try {
        await tester.tap(find.text('Report'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        if (outcome == 'cancel') {
          await tester.tap(find.byIcon(Icons.close_rounded));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(reports.requests, isEmpty);
        } else {
          await tester.tap(find.byKey(const Key('report_reason_spam')));
          await tester.pump();
          await tester.ensureVisible(find.byKey(const Key('report_submit_button')));
          await tester.tap(find.byKey(const Key('report_submit_button')));
          if (outcome == 'cancel-pending') {
            await tester.pump();
            await tester.ensureVisible(find.byIcon(Icons.close_rounded));
            await tester.tap(find.byIcon(Icons.close_rounded));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            reports.pending!.complete(ContentReportResult.success(reportId: 'report', isServerConfirmed: true));
          }
          for (var i = 0; i < 60; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
            await tester.pump();
            if (stories.hasPendingCacheWrites) continue;
            if (outcome == 'success') {
              if (find.byKey(const Key('report_success_message')).evaluate().isNotEmpty) {
                break;
              }
            } else if (reports.requests.isNotEmpty) {
              break;
            }
          }
          if (outcome == 'success') {
            expect(find.byKey(const Key('report_success_message')), findsOneWidget);
          }
          expect(reports.requests, hasLength(1));
          expect(reports.requests.single.reason, ContentReportReason.spam);
          expect(reports.requests.single.clientRequestId, isNotEmpty);
        }
        expect(stories.posts.map((p) => p.id).contains('allowed'), outcome != 'success');
        expect(stories.posts.map((p) => p.id), contains('unreported-same-author'));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getStringList('hidden_story_ids_v1_$accountA') ?? [],
          outcome == 'success' ? ['allowed'] : isEmpty);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() async {
          while (stories.hasPendingCacheWrites) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        });
        var closeDone = false;
        final closeFuture = HiveService.instance.closeAll().whenComplete(() => closeDone = true);
        for (var i = 0; i < 60 && !closeDone; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        await tester.runAsync(() => closeFuture);
      }
    });
  }

  test('Task 7 regression: offline restart preserves valid cache, never injects mock stories, and isolates null/other accounts', () async {
    final feeds = Feeds();
    final accountAStories = feeds.provider(account: accountA);
    addTearDown(accountAStories.dispose);
    await accountAStories.init();
    expect(accountAStories.posts.map((p) => p.id), ['allowed']);
    expect(accountAStories.posts.any((p) => p.id.startsWith('mock_')), isFalse);

    // Offline restart for accountA preserves permitted cached content without mock fallback
    feeds.fail = true;
    final offlineA = feeds.provider(account: accountA);
    addTearDown(offlineA.dispose);
    await offlineA.init();
    expect(offlineA.posts.map((p) => p.id), ['allowed']);
    expect(offlineA.posts.any((p) => p.id.startsWith('mock_')), isFalse);

    // Unauthenticated (null accountId) never restores accountA cache or injects mock stories
    final unauth = feeds.provider(account: null);
    addTearDown(unauth.dispose);
    await unauth.init();
    expect(unauth.posts, isEmpty);
  });

  test('Task 7 regression: StoryPost permanent expiration rule and StoryProvider expired filtering', () async {
    final pastExpiryPost = StoryPost(
      id: 'permanent_with_past_timestamp',
      userId: allowedId,
      authorName: 'Member',
      imageUrls: const [],
      caption: 'Permanent story',
      audience: 'discover',
      createdAt: DateTime(2026, 1, 1),
      expiresAt: DateTime(2026, 1, 2),
    );
    expect(pastExpiryPost.isExpired, isFalse);

    final expiredPost = _ExpiredStoryPost(
      id: 'explicitly_expired',
      userId: allowedId,
      authorName: 'Member',
      imageUrls: const [],
      caption: 'Expired story',
      audience: 'discover',
      createdAt: DateTime(2026, 1, 1),
    );
    expect(expiredPost.isExpired, isTrue);

    final feeds = Feeds()..first = [pastExpiryPost, expiredPost];
    final stories = feeds.provider(account: accountA);
    addTearDown(stories.dispose);
    await stories.init();
    expect(stories.posts.map((p) => p.id), ['permanent_with_past_timestamp']);
  });
}

class _ExpiredStoryPost extends StoryPost {
  _ExpiredStoryPost({
    required super.id,
    super.userId,
    required super.authorName,
    required super.imageUrls,
    required super.caption,
    required super.audience,
    required super.createdAt,
  });

  @override
  bool get isExpired => true;
}
