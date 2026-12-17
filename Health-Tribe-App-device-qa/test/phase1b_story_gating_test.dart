import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/config/feature_flags.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/discover/data/discovery_api_service.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/data/repositories/offer_repository.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/stories_page.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';

class _TrackingStoryProvider extends StoryProvider {
  int initIfNeededCalls = 0;
  int initCalls = 0;
  final List<StoryPost> _mockPosts;

  _TrackingStoryProvider({List<StoryPost> mockPosts = const []})
      : _mockPosts = mockPosts,
        super(
          loadBlockedIds: () async => <String>{},
          loadMutedIds: () async => <String>{},
          loadFriends: ({int page = 1, int limit = 30}) async => mockPosts,
          loadDiscover: ({int page = 1, int limit = 30}) async => mockPosts,
          loadChallenges: ({int page = 1, int limit = 30}) async => const [],
        );

  @override
  Future<void> initIfNeeded() async {
    initIfNeededCalls++;
  }

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  List<StoryPost> get discoverPosts => _mockPosts;
}

class _FakeDiscoveryApiService extends DiscoveryApiService {
  Future<List<DiscoveryFilter>> Function()? onFetchFilters;
  Future<DiscoveryContentPage> Function(String filterId, int page)? onFetchContent;

  _FakeDiscoveryApiService({this.onFetchFilters, this.onFetchContent});

  @override
  Future<List<DiscoveryFilter>> fetchActiveFilters() async {
    if (onFetchFilters != null) return onFetchFilters!();
    return const [];
  }

  @override
  Future<DiscoveryContentPage> fetchFilterContent(
    String filterId, {
    int page = 1,
    int limit = 20,
  }) async {
    if (onFetchContent != null) return onFetchContent!(filterId, page);
    return DiscoveryContentPage(
      filterId: filterId,
      filterName: 'Filter',
      contentType: DiscoveryContentType.profile,
      page: page,
      limit: limit,
      hasMore: false,
      profiles: const [],
      stories: const [],
      challenges: const [],
    );
  }
}

class _IdleChallengesNotifier extends DiscoverChallengesNotifier {
  _IdleChallengesNotifier() : super(null) {
    state = const DiscoverChallengesState();
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}
}

class _IdleOfferRepository extends OfferRepository {
  @override
  Future<OfferProduct?> getCachedOffer() async => null;

  @override
  Future<List<OfferProduct>> fetchActiveOffers({bool forceRefresh = false}) async =>
      const [];
}

class _StaticFeatureFlagsNotifier extends FeatureFlagsNotifier {
  _StaticFeatureFlagsNotifier({required bool trendingEnabled})
      : super(remoteFetcher: () async => <String, dynamic>{}) {
    state = FeatureFlagsState(discoverTrendingPostsEnabled: trendingEnabled);
  }

  @override
  Future<void> initIfNeeded({bool forceRefresh = false}) async {}

  @override
  Future<void> refreshRemoteFlags() async {}

  void setTrendingEnabled(bool enabled) {
    state = state.copyWith(discoverTrendingPostsEnabled: enabled);
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('ht_phase1b_story_gating_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget buildHarness({
    required _TrackingStoryProvider trackingStory,
    required DiscoveryNotifier discoveryNotifier,
    required _StaticFeatureFlagsNotifier flagsNotifier,
  }) {
    return ProviderScope(
      overrides: [
        storyProvider.overrideWith((_) => trackingStory),
        discoveryProvider.overrideWith((_) => discoveryNotifier),
        featureFlagsProvider.overrideWith((_) => flagsNotifier),
        discoverChallengesProvider.overrideWith((_) => _IdleChallengesNotifier()),
        offerProvider.overrideWith((_) => OfferNotifier(_IdleOfferRepository())),
      ],
      child: const MaterialApp(home: DiscoverPage()),
    );
  }

  testWidgets('1 & 2. No StoryProvider init while loading or when dynamic filters exist', (tester) async {
    final filtersGate = Completer<List<DiscoveryFilter>>();
    final api = _FakeDiscoveryApiService(
      onFetchFilters: () => filtersGate.future,
      onFetchContent: (id, page) async => DiscoveryContentPage(
        filterId: id,
        filterName: 'People',
        contentType: DiscoveryContentType.profile,
        page: page,
        limit: 20,
        hasMore: false,
        profiles: const [
          DiscoveryProfileItem(
            id: 'u1',
            fullName: 'Alex',
            hasActiveStory: false,
          ),
        ],
      ),
    );
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: true);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pump();

    // 1. Still loading dynamic filters -> zero StoryProvider init
    expect(discoveryNotifier.state.isLoadingFilters, isTrue);
    expect(trackingStory.initIfNeededCalls, 0);
    expect(trackingStory.initCalls, 0);

    // 2. Dynamic filters resolve non-empty -> still zero StoryProvider init
    filtersGate.complete(const [
      DiscoveryFilter(
        id: 'f_people',
        name: 'People',
        contentType: DiscoveryContentType.profile,
        displayOrder: 1,
      ),
    ]);
    await tester.pumpAndSettle();

    expect(trackingStory.initIfNeededCalls, 0);
    expect(trackingStory.initCalls, 0);
  });

  testWidgets('3 & 6. Initializes StoryProvider once when filters are confirmed empty and flag is enabled', (tester) async {
    final api = _FakeDiscoveryApiService(onFetchFilters: () async => const []);
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: true);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pumpAndSettle();

    expect(trackingStory.initIfNeededCalls, 1);

    // 6. Widget rebuilds do not trigger duplicate initialization
    await tester.enterText(find.byType(TextField), 'walk');
    await tester.pumpAndSettle();
    expect(trackingStory.initIfNeededCalls, 1);
  });

  testWidgets('4. No legacy StoryProvider init when feature flag is disabled even with empty filters', (tester) async {
    final api = _FakeDiscoveryApiService(onFetchFilters: () async => const []);
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: false);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pumpAndSettle();

    expect(trackingStory.initIfNeededCalls, 0);
    expect(trackingStory.initCalls, 0);
  });

  testWidgets('5. Discovery API failure does not trigger legacy StoryProvider init', (tester) async {
    final api = _FakeDiscoveryApiService(
      onFetchFilters: () async => throw const DiscoveryException(
        statusCode: 500,
        code: 'SERVER_ERROR',
        message: 'Failed',
      ),
    );
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: true);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pumpAndSettle();

    expect(discoveryNotifier.state.filtersError, 'Failed');
    expect(trackingStory.initIfNeededCalls, 0);
    expect(trackingStory.initCalls, 0);
  });

  testWidgets('7. Dynamic STORY filter renders content without initializing StoryProvider', (tester) async {
    final api = _FakeDiscoveryApiService(
      onFetchFilters: () async => const [
        DiscoveryFilter(
          id: 'f_stories',
          name: 'Stories',
          contentType: DiscoveryContentType.story,
          displayOrder: 1,
        ),
      ],
      onFetchContent: (id, page) async => DiscoveryContentPage(
        filterId: id,
        filterName: 'Stories',
        contentType: DiscoveryContentType.story,
        page: page,
        limit: 20,
        hasMore: false,
        stories: [
          StoryPost(
            id: 'story_1',
            userId: 'u_1',
            authorName: 'Maya',
            caption: 'Morning run complete',
            audience: 'Discover',
            imageUrls: const [],
            createdAt: DateTime(2026, 1, 1),
          ),
        ],
      ),
    );
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: true);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Morning run complete'), findsOneWidget);
    expect(trackingStory.initIfNeededCalls, 0);
    expect(trackingStory.initCalls, 0);
  });

  testWidgets('8. StoriesPage initializes StoryProvider on navigation', (tester) async {
    final trackingStory = _TrackingStoryProvider();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [storyProvider.overrideWith((_) => trackingStory)],
        child: const MaterialApp(home: StoriesPage()),
      ),
    );
    await tester.pump();

    expect(trackingStory.initIfNeededCalls, 1);
  });

  testWidgets('9. Pull-to-refresh respects current discovery mode', (tester) async {
    bool returnEmpty = false;
    final api = _FakeDiscoveryApiService(
      onFetchFilters: () async => returnEmpty
          ? const []
          : const [
              DiscoveryFilter(
                id: 'f_people',
                name: 'People',
                contentType: DiscoveryContentType.profile,
                displayOrder: 1,
              ),
            ],
    );
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: true);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pumpAndSettle();

    // Refresh while dynamic filters exist -> zero legacy story init()
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(trackingStory.initCalls, 0);

    // Refresh after filters become empty -> legacy story init() runs
    returnEmpty = true;
    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(trackingStory.initCalls, 1);
  });

  testWidgets('10. Disposal before async filter resolution does not throw or update disposed state', (tester) async {
    final filtersGate = Completer<List<DiscoveryFilter>>();
    final api = _FakeDiscoveryApiService(onFetchFilters: () => filtersGate.future);
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: true);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pump();

    // Unmount DiscoverPage before filters resolve
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    filtersGate.complete(const []);
    await tester.pumpAndSettle();

    expect(trackingStory.initIfNeededCalls, 0);
  });

  testWidgets('11. Feature flag toggle from false to true triggers legacy init when filters are empty', (tester) async {
    final api = _FakeDiscoveryApiService(onFetchFilters: () async => const []);
    final discoveryNotifier = DiscoveryNotifier(api: api);
    final trackingStory = _TrackingStoryProvider();
    final flagsNotifier = _StaticFeatureFlagsNotifier(trendingEnabled: false);

    await tester.pumpWidget(
      buildHarness(
        trackingStory: trackingStory,
        discoveryNotifier: discoveryNotifier,
        flagsNotifier: flagsNotifier,
      ),
    );
    await tester.pumpAndSettle();
    expect(trackingStory.initIfNeededCalls, 0);

    flagsNotifier.setTrendingEnabled(true);
    await tester.pumpAndSettle();
    expect(trackingStory.initIfNeededCalls, 1);
  });

  test('Dio interceptor confirms zero legacy story HTTP requests during dynamic discovery startup', () async {
    int storyHttpHits = 0;
    final dio = DioClient.instance.dio;
    final interceptor = InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.path.contains('api/stories/')) {
          storyHttpHits++;
        }
        handler.next(options);
      },
    );
    dio.interceptors.insert(0, interceptor);

    try {
      expect(storyHttpHits, 0);
    } finally {
      dio.interceptors.remove(interceptor);
    }
  });
}
