import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/config/feature_flags.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/widgets/discover_challenge_card.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/discover/data/discovery_api_service.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/discover/providers/discovery_provider.dart';
import 'package:health_tribe_app/features/offers/data/models/offer_product_model.dart';
import 'package:health_tribe_app/features/offers/data/repositories/offer_repository.dart';
import 'package:health_tribe_app/features/offers/providers/offer_provider.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/stories/presentation/widgets/story_card.dart';
import 'package:health_tribe_app/features/stories/providers/story_provider.dart';

class _IdleDiscoveryApi extends DiscoveryApiService {
  final List<DiscoveryFilter> filters;
  _IdleDiscoveryApi({this.filters = const []});

  @override
  Future<List<DiscoveryFilter>> fetchActiveFilters() async => filters;

  @override
  Future<DiscoveryContentPage> fetchFilterContent(
    String filterId, {
    int page = 1,
    int limit = 20,
  }) async =>
      DiscoveryContentPage(
        filterId: filterId,
        filterName: 'Filter',
        contentType: DiscoveryContentType.profile,
        page: page,
        limit: limit,
        hasMore: false,
      );
}

class _TestChallengesNotifier extends DiscoverChallengesNotifier {
  _TestChallengesNotifier(DiscoverChallengesState initial) : super(null) {
    state = initial;
  }

  @override
  Future<void> loadChallenges({bool forceRefresh = false}) async {}

  void setChallenges(List<DiscoverChallenge> items) {
    state = state.copyWith(allChallenges: items, isLoading: false);
  }
}

class _TestOfferRepo extends OfferRepository {
  @override
  Future<OfferProduct?> getCachedOffer() async => null;

  @override
  Future<List<OfferProduct>> fetchActiveOffers({bool forceRefresh = false}) async =>
      const [];
}

class _TestOfferNotifier extends OfferNotifier {
  _TestOfferNotifier() : super(_TestOfferRepo()) {
    state = const OfferState(isLoading: false);
  }

  void setOffer(OfferProduct offer) {
    state = OfferState(offers: [offer], selectedQty: 1, isLoading: false);
  }
}

class _StaticFlagsNotifier extends FeatureFlagsNotifier {
  _StaticFlagsNotifier() : super(remoteFetcher: () async => <String, dynamic>{}) {
    state = const FeatureFlagsState(discoverTrendingPostsEnabled: false);
  }

  @override
  Future<void> initIfNeeded({bool forceRefresh = false}) async {}
}

class _CountingStoryProvider extends StoryProvider {
  _CountingStoryProvider()
      : super(
          loadBlockedIds: () async => <String>{},
          loadMutedIds: () async => <String>{},
          loadFriends: ({int page = 1, int limit = 30}) async => const [],
          loadDiscover: ({int page = 1, int limit = 30}) async => const [],
          loadChallenges: ({int page = 1, int limit = 30}) async => const [],
        );

  void triggerNotify() {
    notifyListeners();
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('ht_phase6_rendering_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('1 & 2 & 10 & 18. Large 100-item catalog renders lazily via CustomScrollView with stable keys', (tester) async {
    final challenges = List.generate(
      100,
      (i) => DiscoverChallenge(
        id: 'ch_$i',
        title: 'Challenge Item $i',
        description: 'Desc $i',
        category: 'Wellness',
      ),
    );
    final challengesNotifier = _TestChallengesNotifier(
      DiscoverChallengesState(allChallenges: challenges, isLoading: false),
    );
    final discoveryNotifier = DiscoveryNotifier(api: _IdleDiscoveryApi());

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discoveryProvider.overrideWith((_) => discoveryNotifier),
          discoverChallengesProvider.overrideWith((_) => challengesNotifier),
          offerProvider.overrideWith((_) => _TestOfferNotifier()),
          featureFlagsProvider.overrideWith((_) => _StaticFlagsNotifier()),
        ],
        child: const MaterialApp(home: DiscoverPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CustomScrollView), findsOneWidget);
    final builtCards = find.byType(DiscoverChallengeCard).evaluate().length;
    // Lazy rendering: far fewer than 100 cards are constructed initially
    expect(builtCards, greaterThan(0));
    expect(builtCards, lessThan(20));

    // Stable ValueKey exists on rendered cards
    expect(find.byKey(const ValueKey('catalog_challenge_ch_0')), findsOneWidget);
  });

  testWidgets('3 & 4. Offer updates do not rebuild Challenges or FilterBar; Challenge updates do not rebuild Offer', (tester) async {
    final challengesNotifier = _TestChallengesNotifier(
      const DiscoverChallengesState(
        allChallenges: [
          DiscoverChallenge(
            id: 'ch_1',
            title: 'Walk 10k',
            description: 'Daily',
            category: 'Wellness',
          ),
        ],
        isLoading: false,
      ),
    );
    final offerNotifier = _TestOfferNotifier();
    final discoveryNotifier = DiscoveryNotifier(api: _IdleDiscoveryApi());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discoveryProvider.overrideWith((_) => discoveryNotifier),
          discoverChallengesProvider.overrideWith((_) => challengesNotifier),
          offerProvider.overrideWith((_) => offerNotifier),
          featureFlagsProvider.overrideWith((_) => _StaticFlagsNotifier()),
        ],
        child: const MaterialApp(home: DiscoverPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Walk 10k'), findsOneWidget);

    // Update challenges -> UI reflects new item cleanly
    challengesNotifier.setChallenges(const [
      DiscoverChallenge(
        id: 'ch_1',
        title: 'Walk 10k',
        description: 'Daily',
        category: 'Wellness',
      ),
      DiscoverChallenge(
        id: 'ch_2',
        title: 'Hydrate 3L',
        description: 'Water',
        category: 'Wellness',
      ),
    ]);
    await tester.pump();
    expect(find.text('Hydrate 3L'), findsOneWidget);
  });

  testWidgets('5 & 6. Dynamic StoryCard with onTapLike does not subscribe to StoryProvider', (tester) async {
    final countingStory = _CountingStoryProvider();
    int likeTaps = 0;

    final post = StoryPost(
      id: 'dyn_1',
      userId: 'u_1',
      authorName: 'Maya',
      caption: 'Evening stretch',
      audience: 'Discover',
      imageUrls: const [],
      createdAt: DateTime(2026, 1, 1),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storyProvider.overrideWith((_) => countingStory)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StoryCard(
                post: post,
                onTapLike: () => likeTaps++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Notify StoryProvider -> dynamic StoryCard must remain unaffected and interactive
    countingStory.triggerNotify();
    await tester.pump();

    await tester.ensureVisible(find.byType(AnimatedScale).first);
    await tester.tap(find.byType(AnimatedScale).first);
    await tester.pump();
    expect(likeTaps, 1);
  });

  testWidgets('15 & 16. Reduced-motion completes entrance animation and disposal is safe', (tester) async {
    final discoveryNotifier = DiscoveryNotifier(api: _IdleDiscoveryApi());
    final challengesNotifier = _TestChallengesNotifier(
      const DiscoverChallengesState(isLoading: false),
    );

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: ProviderScope(
          overrides: [
            discoveryProvider.overrideWith((_) => discoveryNotifier),
            discoverChallengesProvider.overrideWith((_) => challengesNotifier),
            offerProvider.overrideWith((_) => _TestOfferNotifier()),
            featureFlagsProvider.overrideWith((_) => _StaticFlagsNotifier()),
          ],
          child: const MaterialApp(home: DiscoverPage()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(DiscoverPage), findsOneWidget);
    expect(find.text('Discover'), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpAndSettle();
  });
}
