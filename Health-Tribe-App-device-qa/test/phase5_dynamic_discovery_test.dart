import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/discover/data/discovery_api_service.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

class _FakeDiscoveryApi extends DiscoveryApiService {
  Future<List<DiscoveryFilter>> Function()? onFetchFilters;
  Future<DiscoveryContentPage> Function(String filterId, int page)? onFetchContent;
  Future<LatestAccessibleStoryResult> Function(String userId)? onFetchLatest;

  _FakeDiscoveryApi({
    this.onFetchFilters,
    this.onFetchContent,
    this.onFetchLatest,
  });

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
    );
  }

  @override
  Future<LatestAccessibleStoryResult> fetchLatestStory(String userId) async {
    if (onFetchLatest != null) return onFetchLatest!(userId);
    return LatestAccessibleStoryResult(profileId: userId, hasStory: false);
  }
}

class _FakeAdapter implements HttpClientAdapter {
  Future<ResponseBody> Function(RequestOptions) onFetch;
  _FakeAdapter(this.onFetch);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ht_phase5_discovery_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  const filterA = DiscoveryFilter(
    id: 'filter_a',
    name: 'People',
    contentType: DiscoveryContentType.profile,
    displayOrder: 1,
  );
  const filterB = DiscoveryFilter(
    id: 'filter_b',
    name: 'Stories',
    contentType: DiscoveryContentType.story,
    displayOrder: 2,
  );
  const filterC = DiscoveryFilter(
    id: 'filter_c',
    name: 'Challenges',
    contentType: DiscoveryContentType.challenge,
    displayOrder: 3,
  );

  test('1 & 12. Concurrent filter initialization produces one API request and preserves server ordering', () async {
    int filterCalls = 0;
    final gate = Completer<List<DiscoveryFilter>>();
    final api = _FakeDiscoveryApi(
      onFetchFilters: () {
        filterCalls++;
        return gate.future;
      },
    );
    final notifier = DiscoveryNotifier(api: api);

    final f1 = notifier.initIfNeeded();
    final f2 = notifier.initIfNeeded();
    final f3 = notifier.loadDiscovery();

    gate.complete(const [filterB, filterA, filterC]);
    await Future.wait([f1, f2, f3]);

    expect(filterCalls, 1);
    expect(notifier.state.filters.map((f) => f.id).toList(), [
      'filter_b',
      'filter_a',
      'filter_c',
    ]);
    notifier.dispose();
  });

  test('2. Concurrent requests for identical filter content are deduplicated', () async {
    int contentCalls = 0;
    final gate = Completer<DiscoveryContentPage>();
    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA, filterB],
      onFetchContent: (id, page) {
        if (id == 'filter_b') {
          contentCalls++;
          return gate.future;
        }
        return Future.value(
          DiscoveryContentPage(
            filterId: id,
            filterName: 'People',
            contentType: DiscoveryContentType.profile,
            page: 1,
            limit: 20,
            hasMore: false,
          ),
        );
      },
    );
    final notifier = DiscoveryNotifier(api: api);
    await notifier.initIfNeeded();

    final s1 = notifier.selectFilter('filter_b');
    final s2 = notifier.selectFilter('filter_b');
    gate.complete(
      DiscoveryContentPage(
        filterId: 'filter_b',
        filterName: 'Stories',
        contentType: DiscoveryContentType.story,
        page: 1,
        limit: 20,
        hasMore: false,
      ),
    );
    await Future.wait([s1, s2]);

    expect(contentCalls, 1);
    notifier.dispose();
  });

  test('3 & 4. Rapid filter switching and out-of-order responses do not overwrite active filter', () async {
    final gateB = Completer<DiscoveryContentPage>();
    final gateC = Completer<DiscoveryContentPage>();
    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA, filterB, filterC],
      onFetchContent: (id, page) {
        if (id == 'filter_b') return gateB.future;
        if (id == 'filter_c') return gateC.future;
        return Future.value(
          const DiscoveryContentPage(
            filterId: 'filter_a',
            filterName: 'People',
            contentType: DiscoveryContentType.profile,
            page: 1,
            limit: 20,
            hasMore: false,
          ),
        );
      },
    );
    final notifier = DiscoveryNotifier(api: api);
    await notifier.initIfNeeded();

    // User taps B, then immediately taps C before B resolves
    final futB = notifier.selectFilter('filter_b');
    final futC = notifier.selectFilter('filter_c');

    gateC.complete(
      const DiscoveryContentPage(
        filterId: 'filter_c',
        filterName: 'Challenges',
        contentType: DiscoveryContentType.challenge,
        page: 1,
        limit: 20,
        hasMore: false,
        challenges: [
          DiscoverChallenge(
            id: 'ch_1',
            title: '10k Steps',
            description: 'Walk daily',
            category: 'Wellness',
          ),
        ],
      ),
    );
    await futC;
    expect(notifier.state.selectedFilterId, 'filter_c');

    // Now B resolves late (or errors with 404) -> must NOT change selectedFilterId away from C
    gateB.complete(
      DiscoveryContentPage(
        filterId: 'filter_b',
        filterName: 'Stories',
        contentType: DiscoveryContentType.story,
        page: 1,
        limit: 20,
        hasMore: false,
        stories: [
          StoryPost(
            id: 'st_1',
            userId: 'u_1',
            authorName: 'Sam',
            caption: 'Run',
            audience: 'Discover',
            imageUrls: const [],
            createdAt: DateTime(2026, 1, 1),
          ),
        ],
      ),
    );
    await futB;

    expect(notifier.state.selectedFilterId, 'filter_c');
    expect(notifier.state.activeTabContent?.challenges.single.title, '10k Steps');
    notifier.dispose();
  });

  test('5 & 6 & 7. Pagination deduplicates concurrent calls, dedupes items, and isolates per-filter pages', () async {
    int page2Calls = 0;
    final page2Gate = Completer<DiscoveryContentPage>();
    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA, filterB],
      onFetchContent: (id, page) {
        if (id == 'filter_a' && page == 1) {
          return Future.value(
            const DiscoveryContentPage(
              filterId: 'filter_a',
              filterName: 'People',
              contentType: DiscoveryContentType.profile,
              page: 1,
              limit: 20,
              hasMore: true,
              profiles: [
                DiscoveryProfileItem(id: 'u1', fullName: 'A', hasActiveStory: false),
              ],
            ),
          );
        }
        if (id == 'filter_a' && page == 2) {
          page2Calls++;
          return page2Gate.future;
        }
        return Future.value(
          const DiscoveryContentPage(
            filterId: 'filter_b',
            filterName: 'Stories',
            contentType: DiscoveryContentType.story,
            page: 1,
            limit: 20,
            hasMore: false,
          ),
        );
      },
    );
    final notifier = DiscoveryNotifier(api: api);
    await notifier.initIfNeeded();

    final p1 = notifier.loadNextPage();
    final p2 = notifier.loadNextPage();
    page2Gate.complete(
      const DiscoveryContentPage(
        filterId: 'filter_a',
        filterName: 'People',
        contentType: DiscoveryContentType.profile,
        page: 2,
        limit: 20,
        hasMore: false,
        profiles: [
          DiscoveryProfileItem(id: 'u1', fullName: 'A', hasActiveStory: false), // duplicate
          DiscoveryProfileItem(id: 'u2', fullName: 'B', hasActiveStory: false),
        ],
      ),
    );
    await Future.wait([p1, p2]);

    expect(page2Calls, 1);
    expect(notifier.state.tabContents['filter_a']?.profiles.map((p) => p.id).toList(), ['u1', 'u2']);

    // Switch to filter_b -> starts fresh at page 1
    await notifier.selectFilter('filter_b');
    expect(notifier.state.tabContents['filter_b']?.page, 1);
    notifier.dispose();
  });

  test('8 & 19. Failed content request can be retried and keeps other tabs independent', () async {
    int calls = 0;
    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA, filterB],
      onFetchContent: (id, page) async {
        if (id == 'filter_b') {
          calls++;
          if (calls == 1) {
            throw const DiscoveryException(
              statusCode: 500,
              code: 'ERR',
              message: 'Temporary error',
            );
          }
          return const DiscoveryContentPage(
            filterId: 'filter_b',
            filterName: 'Stories',
            contentType: DiscoveryContentType.story,
            page: 1,
            limit: 20,
            hasMore: false,
          );
        }
        return const DiscoveryContentPage(
          filterId: 'filter_a',
          filterName: 'People',
          contentType: DiscoveryContentType.profile,
          page: 1,
          limit: 20,
          hasMore: false,
          profiles: [DiscoveryProfileItem(id: 'u1', fullName: 'Alex', hasActiveStory: false)],
        );
      },
    );
    final notifier = DiscoveryNotifier(api: api);
    await notifier.initIfNeeded();

    await notifier.selectFilter('filter_b');
    expect(notifier.state.tabContents['filter_b']?.errorMessage, 'Temporary error');
    // no-store compliance: inactive filter_a payload is not retained after switching away
    expect(notifier.state.tabContents.containsKey('filter_a'), isFalse);

    await notifier.selectFilter('filter_b');
    expect(calls, 2);
    expect(notifier.state.tabContents['filter_b']?.errorMessage, isNull);
    expect(notifier.state.tabContents['filter_b']?.hasLoaded, isTrue);
    notifier.dispose();
  });

  test('9 & 10. Logout / reset invalidates in-flight responses and prevents cross-account state leakage', () async {
    final gate = Completer<List<DiscoveryFilter>>();
    int attempt = 0;
    final api = _FakeDiscoveryApi(
      onFetchFilters: () {
        attempt++;
        if (attempt == 1) return gate.future;
        return Future.value(const [filterB]);
      },
    );
    final notifier = DiscoveryNotifier(api: api);

    final userAInit = notifier.initIfNeeded();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // User A logs out -> reset() increments _sessionEpoch
    notifier.reset();
    await notifier.initIfNeeded();
    expect(notifier.state.filters.single.id, 'filter_b');

    // User A's slow filter list resolves -> must be discarded
    gate.complete(const [filterA]);
    await userAInit;
    expect(notifier.state.filters.single.id, 'filter_b');
    notifier.dispose();
  });

  test('11 & 18. Deactivated filters are pruned on refresh while preserving active content during refresh', () async {
    bool secondRefresh = false;
    final api = _FakeDiscoveryApi(
      onFetchFilters: () async =>
          secondRefresh ? const [filterB] : const [filterA, filterB],
      onFetchContent: (id, page) async => DiscoveryContentPage(
        filterId: id,
        filterName: id == 'filter_a' ? 'People' : 'Stories',
        contentType: id == 'filter_a'
            ? DiscoveryContentType.profile
            : DiscoveryContentType.story,
        page: 1,
        limit: 20,
        hasMore: false,
        profiles: id == 'filter_a'
            ? const [DiscoveryProfileItem(id: 'u1', fullName: 'A', hasActiveStory: false)]
            : const [],
      ),
    );
    final notifier = DiscoveryNotifier(api: api);
    await notifier.initIfNeeded();
    expect(notifier.state.tabContents['filter_a']?.profiles, hasLength(1));

    secondRefresh = true;
    await notifier.refresh();
    expect(notifier.state.filters.map((f) => f.id).toList(), ['filter_b']);
    expect(notifier.state.tabContents.containsKey('filter_a'), isFalse);
    expect(notifier.state.selectedFilterId, 'filter_b');
    notifier.dispose();
  });

  test('13 & 14 & 15 & 17. PROFILE, STORY, CHALLENGE filters and privacy invalidation work', () async {
    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA, filterB, filterC],
      onFetchContent: (id, page) async {
        if (id == 'filter_a') {
          return const DiscoveryContentPage(
            filterId: 'filter_a',
            filterName: 'People',
            contentType: DiscoveryContentType.profile,
            page: 1,
            limit: 20,
            hasMore: false,
            profiles: [DiscoveryProfileItem(id: 'u1', fullName: 'Maya', hasActiveStory: true)],
          );
        }
        if (id == 'filter_b') {
          return DiscoveryContentPage(
            filterId: 'filter_b',
            filterName: 'Stories',
            contentType: DiscoveryContentType.story,
            page: 1,
            limit: 20,
            hasMore: false,
            stories: [
              StoryPost(
                id: 's1',
                userId: 'u1',
                authorName: 'Maya',
                caption: 'Yoga',
                audience: 'Discover',
                imageUrls: const [],
                createdAt: DateTime(2026, 1, 1),
              ),
            ],
          );
        }
        return const DiscoveryContentPage(
          filterId: 'filter_c',
          filterName: 'Challenges',
          contentType: DiscoveryContentType.challenge,
          page: 1,
          limit: 20,
          hasMore: false,
          challenges: [
            DiscoverChallenge(
              id: 'c1',
              title: 'Hydrate',
              description: 'Drink 2L',
              category: 'Wellness',
            ),
          ],
        );
      },
      onFetchLatest: (userId) async => throw const DiscoveryException(
        statusCode: 403,
        code: 'DISCOVERY_PROFILE_FORBIDDEN',
        message: 'Private',
      ),
    );
    final notifier = DiscoveryNotifier(api: api);
    await notifier.initIfNeeded();

    expect(notifier.state.activeTabContent?.profiles.single.hasActiveStory, isTrue);
    await expectLater(
      notifier.fetchLatestProfileStory('u1'),
      throwsA(isA<DiscoveryException>()),
    );
    // Privacy 403 clears active story ring
    expect(notifier.state.activeTabContent?.profiles.single.hasActiveStory, isFalse);

    await notifier.selectFilter('filter_b');
    expect(notifier.state.activeTabContent?.stories.single.caption, 'Yoga');

    await notifier.selectFilter('filter_c');
    expect(notifier.state.activeTabContent?.challenges.single.title, 'Hydrate');
    notifier.dispose();
  });

  test('16. Cache-Control: private, no-store is respected by DiscoveryApiService via DioClient', () async {
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8000'));
    dio.httpClientAdapter = _FakeAdapter((opts) async {
      return ResponseBody.fromString(
        jsonEncode({'filters': []}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
          'cache-control': ['private, no-store'],
        },
      );
    });
    final api = DiscoveryApiService(dio: dio);
    await api.fetchActiveFilters();
    expect(Hive.isBoxOpen('api_http_cache') ? Hive.box('api_http_cache').isEmpty : true, isTrue);
  });

  test('17. Inactive filter content is not retained as reusable cache and deactivated filters are removed on refresh', () async {
    int fetchCountFilterB = 0;
    const fA = DiscoveryFilter(
      id: 'f-a',
      name: 'Filter A',
      contentType: DiscoveryContentType.story,
      displayOrder: 1,
    );
    const fB = DiscoveryFilter(
      id: 'f-b',
      name: 'Filter B',
      contentType: DiscoveryContentType.story,
      displayOrder: 2,
    );
    List<DiscoveryFilter> activeFilters = [fA, fB];

    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => activeFilters,
      onFetchContent: (filterId, page) async {
        if (filterId == 'f-b') {
          fetchCountFilterB++;
          return DiscoveryContentPage(
            filterId: filterId,
            filterName: 'Filter B',
            contentType: DiscoveryContentType.story,
            page: page,
            limit: 20,
            hasMore: false,
            stories: [
              StoryPost(
                id: 'story-b-$fetchCountFilterB',
                userId: 'u-1',
                authorName: 'User',
                imageUrls: const [],
                caption: 'Story B $fetchCountFilterB',
                audience: 'discover',
                createdAt: DateTime(2026),
              ),
            ],
          );
        }
        return DiscoveryContentPage(
          filterId: filterId,
          filterName: 'Filter A',
          contentType: DiscoveryContentType.story,
          page: page,
          limit: 20,
          hasMore: false,
        );
      },
    );

    final notifier = DiscoveryNotifier(api: api);
    await notifier.loadDiscovery();
    await notifier.selectFilter('f-b');
    expect(fetchCountFilterB, 1);

    // Deactivate Filter B on server and refresh -> Filter B and its tabContents are pruned
    activeFilters = [fA];
    await notifier.loadDiscovery(forceRefresh: true);
    expect(notifier.state.filters.any((f) => f.id == 'f-b'), isFalse);
    expect(notifier.state.tabContents.containsKey('f-b'), isFalse);

    // Re-enabling Filter B after reset() requires fresh authorized fetch (no persistent cache)
    activeFilters = [fA, fB];
    notifier.reset();
    await notifier.loadDiscovery();
    await notifier.selectFilter('f-b');
    expect(fetchCountFilterB, 2);
  });

  test('re-entering a filter starts a fresh request while its old request is pending', () async {
    final oldPage = Completer<DiscoveryContentPage>();
    final oldRequestStarted = Completer<void>();
    var callsA = 0;

    DiscoveryContentPage profilePage(String name) => DiscoveryContentPage(
      filterId: filterA.id,
      filterName: filterA.name,
      contentType: filterA.contentType,
      page: 1,
      limit: 20,
      hasMore: false,
      profiles: [DiscoveryProfileItem(id: 'u1', fullName: name, hasActiveStory: false)],
    );

    final notifier = DiscoveryNotifier(api: _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA, filterB],
      onFetchContent: (id, page) async {
        if (id == filterB.id) {
          return DiscoveryContentPage(
            filterId: id,
            filterName: filterB.name,
            contentType: filterB.contentType,
            page: page,
            limit: 20,
            hasMore: false,
          );
        }
        if (++callsA == 1) {
          oldRequestStarted.complete();
          return oldPage.future;
        }
        return profilePage('Fresh user');
      },
    ));
    addTearDown(notifier.dispose);

    final initialLoad = notifier.loadDiscovery();
    await oldRequestStarted.future;
    try {
      await notifier.selectFilter(filterB.id);
      final revisit = notifier.selectFilter(filterA.id);
      expect(callsA, 2);
      await revisit;
      expect(notifier.state.activeTabContent?.profiles.single.fullName, 'Fresh user');
    } finally {
      oldPage.complete(profilePage('Stale user'));
      await initialLoad;
    }

    expect(notifier.state.activeTabContent?.profiles.single.fullName, 'Fresh user');
    expect(notifier.state.activeTabContent?.isLoading, isFalse);
  });

  test('pagination errors preserve items and retry the same page explicitly', () async {
    final requestedPages = <int>[];
    final notifier = DiscoveryNotifier(api: _FakeDiscoveryApi(
      onFetchFilters: () async => const [filterA],
      onFetchContent: (id, page) async {
        requestedPages.add(page);
        if (requestedPages.length == 2) {
          throw const DiscoveryException(statusCode: 500, code: 'ERR', message: 'Try again');
        }
        return DiscoveryContentPage(
          filterId: id,
          filterName: filterA.name,
          contentType: filterA.contentType,
          page: page,
          limit: 20,
          hasMore: page == 1,
          profiles: [DiscoveryProfileItem(id: 'u$page', fullName: 'User $page', hasActiveStory: false)],
        );
      },
    ));
    addTearDown(notifier.dispose);

    await notifier.loadDiscovery();
    await notifier.loadNextPage();
    expect(notifier.state.activeTabContent?.paginationError, 'Try again');
    expect(notifier.state.activeTabContent?.errorMessage, isNull);
    expect(notifier.state.activeTabContent?.profiles.map((p) => p.id), ['u1']);

    await notifier.loadNextPage();
    expect(requestedPages, [1, 2]);

    await notifier.loadNextPage(retry: true);
    expect(requestedPages, [1, 2, 2]);
    expect(notifier.state.activeTabContent?.paginationError, isNull);
    expect(notifier.state.activeTabContent?.profiles.map((p) => p.id), ['u1', 'u2']);
  });

  test('18 (Task 10.4). Inactive-filter no-store compliance: A->B->A refetches fresh authorized data, discards delayed A response, and isolates account switch', () async {
    int callsA = 0;
    bool aAuthorized = true;
    final delayedA = Completer<DiscoveryContentPage>();
    const fA = DiscoveryFilter(
      id: 'f-a',
      name: 'Filter A',
      contentType: DiscoveryContentType.profile,
      displayOrder: 1,
    );
    const fB = DiscoveryFilter(
      id: 'f-b',
      name: 'Filter B',
      contentType: DiscoveryContentType.story,
      displayOrder: 2,
    );

    final api = _FakeDiscoveryApi(
      onFetchFilters: () async => const [fA, fB],
      onFetchContent: (filterId, page) async {
        if (filterId == 'f-a') {
          callsA++;
          if (callsA == 2) return delayedA.future;
          return DiscoveryContentPage(
            filterId: 'f-a',
            filterName: 'Filter A',
            contentType: DiscoveryContentType.profile,
            page: page,
            limit: 20,
            hasMore: false,
            profiles: aAuthorized
                ? const [DiscoveryProfileItem(id: 'u1', fullName: 'Authorized User', hasActiveStory: false)]
                : const [],
          );
        }
        return const DiscoveryContentPage(
          filterId: 'f-b',
          filterName: 'Filter B',
          contentType: DiscoveryContentType.story,
          page: 1,
          limit: 20,
          hasMore: false,
        );
      },
    );

    final notifier = DiscoveryNotifier(api: api);
    await notifier.loadDiscovery();
    expect(callsA, 1);
    expect(notifier.state.activeTabContent?.profiles.single.id, 'u1');

    // Switch to B: A's no-store content must be cleared immediately
    await notifier.selectFilter('f-b');
    expect(notifier.state.tabContents.containsKey('f-a'), isFalse);

    // Trigger delayed A fetch then switch back to B before A resolves
    final pendingA = notifier.selectFilter('f-a');
    await notifier.selectFilter('f-b');

    // Privacy/eligibility changes while A is inactive; delayed A resolves AFTER switch to B
    aAuthorized = false;
    delayedA.complete(
      const DiscoveryContentPage(
        filterId: 'f-a',
        filterName: 'Filter A',
        contentType: DiscoveryContentType.profile,
        page: 1,
        limit: 20,
        hasMore: false,
        profiles: [DiscoveryProfileItem(id: 'u1', fullName: 'Stale Unauthorized', hasActiveStory: false)],
      ),
    );
    await pendingA;
    expect(notifier.state.tabContents.containsKey('f-a'), isFalse);

    // Revisiting A must fetch fresh authorized content (empty now that aAuthorized == false)
    await notifier.selectFilter('f-a');
    expect(callsA, 3);
    expect(notifier.state.activeTabContent?.profiles, isEmpty);

    // Account switch resets all state cleanly
    notifier.reset();
    expect(notifier.state.filters, isEmpty);
    expect(notifier.state.tabContents, isEmpty);
    notifier.dispose();
  });
}
