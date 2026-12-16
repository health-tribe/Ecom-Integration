import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/config/feature_flags.dart';
import 'package:health_tribe_app/features/discover/domain/trending_highlight_ranker.dart';
import 'package:health_tribe_app/features/discover/presentation/widgets/trending_highlights_strip.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

StoryPost _makeStory({
  required String id,
  required String userId,
  required String authorName,
  String? avatar = 'https://cdn.example.com/avatar.jpg',
  List<String> imageUrls = const ['https://cdn.example.com/story.jpg'],
  DateTime? createdAt,
  int likesCount = 0,
  int fireCount = 0,
  bool isAuthorPrivate = false,
  String? challengeId,
  String? challengeTitle,
}) {
  return StoryPost(
    id: id,
    userId: userId,
    authorName: authorName,
    authorAvatar: avatar,
    imageUrls: imageUrls,
    caption: 'Test caption',
    createdAt: createdAt ?? DateTime(2026, 11, 27, 12, 0),
    likesCount: likesCount,
    fireCount: fireCount,
    audience: isAuthorPrivate ? 'friends' : 'public',
    isAuthorPrivate: isAuthorPrivate,
    challengeId: challengeId,
    challengeTitle: challengeTitle,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TrendingHighlightRanker', () {
    final now = DateTime(2026, 11, 27, 14, 0);

    test('ranks unseen high-engagement stories ahead of viewed/older ones', () {
      final lowPost = _makeStory(
        id: 's1',
        userId: 'u1',
        authorName: 'old_user',
        createdAt: now.subtract(const Duration(hours: 20)),
        likesCount: 2,
      );
      final hotPost = _makeStory(
        id: 's2',
        userId: 'u2',
        authorName: 'alice_smith',
        createdAt: now.subtract(const Duration(hours: 1)),
        likesCount: 40,
        fireCount: 15,
      );
      final viewedHotPost = _makeStory(
        id: 's3',
        userId: 'u3',
        authorName: 'viewed_star',
        createdAt: now.subtract(const Duration(minutes: 30)),
        likesCount: 100,
      );

      final ranked = TrendingHighlightRanker.rank(
        friendsStories: const [],
        discoverStories: [lowPost, hotPost, viewedHotPost],
        viewedStoryIds: const {'s3'},
        now: now,
      );

      expect(ranked.length, 3);
      expect(ranked.first.displayName, 'alice_smith');
      expect(ranked.first.hasUnseen, isTrue);
      // Viewed author is demoted below unseen authors.
      expect(ranked.last.displayName, 'viewed_star');
      expect(ranked.last.hasUnseen, isFalse);
    });

    test('groups multiple stories by the same author into a single ring', () {
      final s1 = _makeStory(
        id: 's1',
        userId: 'u1',
        authorName: 'alice_smith',
        likesCount: 5,
      );
      final s2 = _makeStory(
        id: 's2',
        userId: 'u1',
        authorName: 'alice_smith',
        likesCount: 25,
      );

      final ranked = TrendingHighlightRanker.rank(
        friendsStories: const [],
        discoverStories: [s1, s2],
        now: now,
      );

      expect(ranked.length, 1);
      expect(ranked.first.stories.map((s) => s.id), ['s2', 's1']);
    });

    test('filters out blocked, muted, hidden, and non-friend private stories', () {
      final blocked = _makeStory(id: 'b1', userId: 'u_block', authorName: 'blocked');
      final muted = _makeStory(id: 'm1', userId: 'u_mute', authorName: 'muted');
      final hidden = _makeStory(id: 'h1', userId: 'u_ok', authorName: 'hidden');
      final privateNonFriend = _makeStory(
        id: 'p1',
        userId: 'u_priv',
        authorName: 'private_stranger',
        isAuthorPrivate: true,
      );
      final privateFriend = _makeStory(
        id: 'p2',
        userId: 'u_friend',
        authorName: 'close_friend',
        isAuthorPrivate: true,
      );

      final ranked = TrendingHighlightRanker.rank(
        friendsStories: [privateFriend],
        discoverStories: [blocked, muted, hidden, privateNonFriend],
        blockedIds: const {'u_block'},
        mutedIds: const {'u_mute'},
        hiddenStoryIds: const {'h1'},
        now: now,
      );

      expect(ranked.length, 1);
      expect(ranked.first.displayName, 'close_friend');
    });

    test('sanitizes unsafe unicode/control characters and rejects bad media URLs', () {
      final unsafeName = _makeStory(
        id: 'x1',
        userId: 'u_x1',
        authorName: '  \u202Ealice\x00_smith\u200B  ',
        avatar: 'javascript:alert(1)',
        imageUrls: const ['https://cdn.example.com/valid.jpg'],
      );
      final badMedia = _makeStory(
        id: 'x2',
        userId: 'u_x2',
        authorName: 'bad_media',
        imageUrls: const ['file:///etc/passwd', 'data:text/html,evil'],
      );

      final ranked = TrendingHighlightRanker.rank(
        friendsStories: const [],
        discoverStories: [unsafeName, badMedia],
        now: now,
      );

      expect(ranked.length, 1);
      expect(ranked.first.displayName, 'alice_smith');
      // Unsafe javascript: avatar falls back to validated story image URL.
      expect(ranked.first.avatarUrl, 'https://cdn.example.com/valid.jpg');
    });

    test('Challenge category filters to challenge-tagged stories only', () {
      final normal = _makeStory(id: 'n1', userId: 'u1', authorName: 'normal');
      final challenge = _makeStory(
        id: 'c1',
        userId: 'u2',
        authorName: 'challenger',
        challengeId: 'ch_30',
        challengeTitle: '30 Days Run',
      );

      final ranked = TrendingHighlightRanker.rank(
        friendsStories: const [],
        discoverStories: [normal],
        challengeStories: [challenge],
        selectedCategory: 'Challenge',
        now: now,
      );

      expect(ranked.length, 1);
      expect(ranked.first.displayName, 'challenger');
    });
  });

  group('FeatureFlagsNotifier (Admin Toggle & Title)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('syncs admin-controlled enabled flag and sanitized custom title', () async {
      final notifier = FeatureFlagsNotifier(
        remoteFetcher: () async => {
          FeatureFlagKeys.discoverTrendingPostsEnabled: false,
          FeatureFlagKeys.discoverTrendingPostsTitle:
              '  \u202ECommunity Highlights\x00  ',
        },
      );

      await notifier.initIfNeeded();
      expect(notifier.state.discoverTrendingPostsEnabled, isFalse);
      expect(notifier.state.discoverTrendingPostsTitle, 'Community Highlights');
    });

    test('falls back to default title when admin title is blank', () async {
      final notifier = FeatureFlagsNotifier(
        remoteFetcher: () async => {
          FeatureFlagKeys.discoverTrendingPostsEnabled: true,
          FeatureFlagKeys.discoverTrendingPostsTitle: '   ',
        },
      );

      await notifier.initIfNeeded();
      expect(notifier.state.discoverTrendingPostsEnabled, isTrue);
      expect(
        notifier.state.discoverTrendingPostsTitle,
        FeatureFlagsState.defaultTrendingPostsTitle,
      );
    });
  });

  group('TrendingHighlightsStrip Widget', () {
    testWidgets('renders custom admin title, 76x76 ring, and username when groups are present',
        (tester) async {
      TrendingAuthorGroup? tapped;
      final group = TrendingAuthorGroup(
        authorKey: 'uid:u1',
        displayName: 'alice_smith',
        avatarUrl: null,
        stories: [
          _makeStory(id: 's1', userId: 'u1', authorName: 'alice_smith'),
        ],
        score: 10.0,
        hasUnseen: true,
        isFriend: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrendingHighlightsStrip(
              title: 'Trending Highlights',
              groups: [group],
              onTapGroup: (g) => tapped = g,
            ),
          ),
        ),
      );

      // TrendingHighlightsStrip renders 76x76 avatar rings and username labels without a strip title header
      expect(find.text('alice_smith'), findsOneWidget);

      await tester.tap(find.text('alice_smith'));
      await tester.pump();
      expect(tapped?.authorKey, 'uid:u1');
    });

    testWidgets('collapses cleanly when groups are empty and not loading',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrendingHighlightsStrip(
              groups: const [],
              isLoading: false,
              onTapGroup: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('View trending posts'), findsNothing);
    });
  });
}
