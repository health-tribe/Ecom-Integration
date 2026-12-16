import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/network/account_deletion_signal.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/discover/data/discovery_api_service.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/discover/presentation/widgets/discovery_profile_strip.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_viewer_page.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/story_card.dart';

class _IdleDiscoverChallengesNotifier extends DiscoverChallengesNotifier {
  _IdleDiscoverChallengesNotifier() : super(null) {
    state = const DiscoverChallengesState(isLoading: false);
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ht_dynamic_discovery_test_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Dynamic Discovery Models', () {
    test('parses GET /api/discovery/filters including empty list', () {
      final f = DiscoveryFilter.fromJson({
        'id': 'f-1',
        'name': 'Community Picks',
        'description': 'Dynamic tab',
        'content_type': 'STORY',
        'display_order': 1,
      });

      expect(f.id, 'f-1');
      expect(f.name, 'Community Picks');
      expect(f.contentType, DiscoveryContentType.story);
      expect(f.displayOrder, 1);

      final empty = DiscoveryContentPage.fromJson({
        'filter_id': 'f-1',
        'filter_name': 'Community Picks',
        'content_type': 'PROFILE',
        'items': const [],
        'page': 1,
        'limit': 20,
        'has_more': false,
      });
      expect(empty.profiles, isEmpty);
      expect(empty.hasMore, isFalse);
    });

    test('parses PROFILE, STORY (author_avatar_url & hide_likes), and CHALLENGE items', () {
      final profilePage = DiscoveryContentPage.fromJson({
        'filter_id': 'f-prof',
        'filter_name': 'For You',
        'content_type': 'PROFILE',
        'items': [
          {
            'id': 'user-1',
            'full_name': 'Aarav Sharma',
            'avatar_url': null,
            'has_active_story': true,
            'latest_story_id': 'story-1',
          },
        ],
        'page': 1,
        'limit': 20,
        'has_more': false,
      });

      expect(profilePage.profiles, hasLength(1));
      expect(profilePage.profiles.first.fullName, 'Aarav Sharma');
      expect(profilePage.profiles.first.avatarUrl, isNull);
      expect(profilePage.profiles.first.hasActiveStory, isTrue);

      final storyPage = DiscoveryContentPage.fromJson({
        'filter_id': 'f-story',
        'filter_name': 'Trending',
        'content_type': 'STORY',
        'items': [
          {
            'id': 'story-1',
            'author_id': 'user-1',
            'author_name': 'Aarav Sharma',
            'author_avatar_url': 'https://api.healthtribe.co.in/api/v1/media/profile-images/user-1/avatar.jpg',
            'caption': 'Morning 5k run complete!',
            'audience': 'discover',
            'image_urls': [
              'https://api.healthtribe.co.in/api/stories/assets/file/user-1/pic.jpg',
            ],
            'likes_count': null,
            'fire_count': 4,
            'comments_count': 2,
            'comments_disabled': true,
            'hide_likes': true,
            'created_at': '2026-11-27T09:15:00+00:00',
          },
        ],
        'page': 1,
        'limit': 20,
        'has_more': true,
      });

      expect(storyPage.stories, hasLength(1));
      final story = storyPage.stories.first;
      expect(story.userId, 'user-1');
      expect(story.authorAvatar,
          'https://api.healthtribe.co.in/api/v1/media/profile-images/user-1/avatar.jpg');
      expect(story.isLikesHidden, isTrue);
      expect(story.likesCount, 0);
      expect(story.isCommentsDisabled, isTrue);
      expect(story.commentsCount, 2);
      expect(storyPage.hasMore, isTrue);

      final challengePage = DiscoveryContentPage.fromJson({
        'filter_id': 'f-chal',
        'filter_name': 'Challenge',
        'content_type': 'CHALLENGE',
        'items': [
          {
            'id': 'chal-1',
            'title': '21-Day Hydration Streak',
            'description': 'Drink water daily',
            'card_image_url': 'https://api.healthtribe.co.in/api/v1/media/admin-uploads/card.svg',
            'is_svg': true,
            'duration_days': 21,
            'joined_count': 128,
          },
        ],
        'page': 1,
        'limit': 20,
        'has_more': false,
      });

      expect(challengePage.challenges, hasLength(1));
      expect(challengePage.challenges.first.isSvg, isTrue);
      expect(challengePage.challenges.first.participantCount, 128);
      expect(challengePage.challenges.first.duration, '21 Days');
    });
  });

  group('DiscoveryApiService & DiscoveryNotifier', () {
    test('disables Hive cache, paginates, refreshes on 404 filter, and handles stories/latest', () async {
      final dio = Dio();
      int filtersCalls = 0;
      bool failFirstContentWith404 = false;
      final useCacheValues = <dynamic>[];

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            useCacheValues.add(options.extra['useCache']);

            if (options.path == '/api/discovery/filters') {
              filtersCalls++;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filters': [
                      {
                        'id': 'tab-profile',
                        'name': 'People',
                        'content_type': 'PROFILE',
                        'display_order': 0,
                      },
                      {
                        'id': 'tab-story',
                        'name': 'Trending Stories',
                        'content_type': 'STORY',
                        'display_order': 1,
                      },
                    ],
                  },
                ),
              );
              return;
            }

            if (options.path == '/api/discovery/filters/tab-profile/content') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filter_id': 'tab-profile',
                    'filter_name': 'People',
                    'content_type': 'PROFILE',
                    'items': [
                      {
                        'id': 'u1',
                        'full_name': 'Aarav',
                        'avatar_url': null,
                        'has_active_story': true,
                        'latest_story_id': 's1',
                      },
                    ],
                    'page': 1,
                    'limit': 20,
                    'has_more': false,
                  },
                ),
              );
              return;
            }

            if (options.path == '/api/discovery/filters/tab-story/content') {
              if (failFirstContentWith404) {
                failFirstContentWith404 = false;
                handler.reject(
                  DioException(
                    requestOptions: options,
                    response: Response(
                      requestOptions: options,
                      statusCode: 404,
                      data: {
                        'success': false,
                        'error': {
                          'code': 'DISCOVERY_FILTER_NOT_FOUND',
                          'message': 'Discovery filter not found',
                        },
                      },
                    ),
                  ),
                );
                return;
              }
              final page = options.queryParameters['page'] ?? 1;
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filter_id': 'tab-story',
                    'filter_name': 'Trending Stories',
                    'content_type': 'STORY',
                    'items': [
                      {
                        'id': 'story-p$page',
                        'author_id': 'u$page',
                        'author_name': 'Author $page',
                        'caption': 'Page $page post',
                        'audience': 'discover',
                        'image_urls': [],
                        'fire_count': 1,
                        'comments_count': 0,
                        'comments_disabled': false,
                        'hide_likes': false,
                        'created_at': '2026-11-27T09:15:00+00:00',
                      },
                    ],
                    'page': page,
                    'limit': 20,
                    'has_more': page == 1,
                  },
                ),
              );
              return;
            }

            if (options.path == '/api/discovery/profiles/u1/stories/latest') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'profile_id': 'u1',
                    'has_story': false,
                    'story': null,
                  },
                ),
              );
              return;
            }

            handler.next(options);
          },
        ),
      );

      final api = DiscoveryApiService(dio: dio);
      final notifier = DiscoveryNotifier(api: api);

      await notifier.loadDiscovery();
      expect(filtersCalls, 1);
      expect(notifier.state.selectedFilter?.id, 'tab-profile');
      expect(notifier.state.activeTabContent?.profiles, hasLength(1));

      // Switch to STORY tab & paginate
      await notifier.selectFilter('tab-story');
      expect(notifier.state.activeTabContent?.stories.map((s) => s.id), ['story-p1']);
      expect(notifier.state.activeTabContent?.hasMore, isTrue);

      await notifier.loadNextPage();
      expect(
        notifier.state.activeTabContent?.stories.map((s) => s.id),
        ['story-p1', 'story-p2'],
      );
      expect(notifier.state.activeTabContent?.hasMore, isFalse);

      // Avatar tap revalidation with has_story: false clears hasActiveStory on active profile tab
      await notifier.selectFilter('tab-profile');
      expect(notifier.state.tabContents.containsKey('tab-story'), isFalse);
      final latest = await notifier.fetchLatestProfileStory('u1');
      expect(latest.hasStory, isFalse);
      expect(notifier.state.tabContents['tab-profile']?.profiles.first.hasActiveStory, isFalse);

      // 404 DISCOVERY_FILTER_NOT_FOUND triggers filter refresh
      failFirstContentWith404 = true;
      await notifier.loadDiscovery(forceRefresh: true);
      await notifier.selectFilter('tab-story');
      expect(filtersCalls, 3);

      // Every request passed useCache: false
      expect(useCacheValues.every((v) => v == false), isTrue);

      notifier.reset();
      expect(notifier.state.filters, isEmpty);
      expect(notifier.state.tabContents, isEmpty);
      notifier.dispose();
    });

    test('403 ACCOUNT_DELETION_PENDING signals account lifecycle revalidation', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 403,
                  data: {
                    'success': false,
                    'error': {
                      'code': 'ACCOUNT_DELETION_PENDING',
                      'message': 'Deletion pending',
                    },
                  },
                ),
              ),
            );
          },
        ),
      );

      final container = ProviderContainer(
        overrides: [
          discoveryApiServiceProvider.overrideWithValue(DiscoveryApiService(dio: dio)),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(accountDeletionSignalProvider), 0);
      await container.read(discoveryProvider.notifier).loadDiscovery();
      expect(container.read(accountDeletionSignalProvider), 1);
    });
  });

  group('Dynamic Discovery UI', () {
    testWidgets('DiscoverPage renders dynamic tabs and switches strictly by content_type', (tester) async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path == '/api/discovery/filters') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filters': [
                      {
                        'id': 'dyn-prof',
                        'name': 'Dynamic People',
                        'content_type': 'PROFILE',
                        'display_order': 0,
                      },
                      {
                        'id': 'dyn-story',
                        'name': 'Hot Stories',
                        'content_type': 'STORY',
                        'display_order': 1,
                      },
                    ],
                  },
                ),
              );
              return;
            }
            if (options.path == '/api/discovery/filters/dyn-prof/content') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filter_id': 'dyn-prof',
                    'filter_name': 'Dynamic People',
                    'content_type': 'PROFILE',
                    'items': [
                      {
                        'id': 'u-99',
                        'full_name': 'Meera Nair',
                        'avatar_url': null,
                        'has_active_story': true,
                        'latest_story_id': 's-99',
                      },
                    ],
                    'page': 1,
                    'limit': 20,
                    'has_more': false,
                  },
                ),
              );
              return;
            }
            if (options.path == '/api/discovery/filters/dyn-story/content') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'filter_id': 'dyn-story',
                    'filter_name': 'Hot Stories',
                    'content_type': 'STORY',
                    'items': [
                      {
                        'id': 's-100',
                        'author_id': 'u-99',
                        'author_name': 'Meera Nair',
                        'caption': 'Sunset cycling session',
                        'audience': 'discover',
                        'image_urls': [],
                        'likes_count': null,
                        'fire_count': 3,
                        'comments_count': 0,
                        'comments_disabled': true,
                        'hide_likes': true,
                        'created_at': '2026-11-27T09:15:00+00:00',
                      },
                    ],
                    'page': 1,
                    'limit': 20,
                    'has_more': false,
                  },
                ),
              );
              return;
            }
            if (options.path == '/api/discovery/profiles/u-99/stories/latest') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'profile_id': 'u-99',
                    'has_story': false,
                    'story': null,
                  },
                ),
              );
              return;
            }
            handler.next(options);
          },
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            discoveryApiServiceProvider.overrideWithValue(DiscoveryApiService(dio: dio)),
            discoverChallengesProvider.overrideWith((_) => _IdleDiscoverChallengesNotifier()),
          ],
          child: const MaterialApp(
            home: DiscoverPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Dynamic chip name appears once in filter chip (DiscoveryProfileStrip renders avatar rings only)
      expect(find.text('Dynamic People'), findsOneWidget);
      expect(find.text('Hot Stories'), findsOneWidget);
      expect(find.byType(DiscoveryProfileStrip), findsOneWidget);
      expect(find.text('Meera Nair'), findsOneWidget);

      // Tap profile ring -> calls /stories/latest with has_story: false
      await tester.tap(find.text('Meera Nair'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('No active story available for Meera Nair'), findsOneWidget);

      // Switch to STORY tab -> renders StoryCard hiding likes count
      await tester.tap(find.text('Hot Stories'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(StoryCard), findsOneWidget);
      expect(find.textContaining('Sunset cycling session'), findsOneWidget);
      expect(find.textContaining('likes'), findsNothing);
    });

    testWidgets('StoryCard hides likes counter when isLikesHidden is true', (tester) async {
      final post = StoryPost(
        id: 's1',
        userId: 'u1',
        authorName: 'Aarav',
        imageUrls: const [],
        caption: 'Evening yoga',
        createdAt: DateTime(2026, 11, 27),
        likesCount: 42,
        audience: 'discover',
        isLikesHidden: true,
        isCommentsDisabled: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: StoryCard(post: post),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('42 likes'), findsNothing);
      expect(find.textContaining('Evening yoga'), findsOneWidget);
    });

    testWidgets('StoryViewerPage hides comment input when isCommentsDisabled is true', (tester) async {
      final post = StoryPost(
        id: 's2',
        userId: 'u2',
        authorName: 'Meera',
        imageUrls: const [],
        caption: 'Rest day',
        createdAt: DateTime(2026, 11, 27),
        audience: 'discover',
        isCommentsDisabled: true,
        isLikesHidden: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: StoryViewerPage(
              stories: [post],
              initialIndex: 0,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Send message...'), findsNothing);
      expect(find.byIcon(Icons.send_rounded), findsNothing);
    });
  });
}
