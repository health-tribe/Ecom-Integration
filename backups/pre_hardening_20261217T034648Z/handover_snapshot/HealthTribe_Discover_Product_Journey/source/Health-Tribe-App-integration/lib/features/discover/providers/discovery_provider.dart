import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/account_deletion_signal.dart';
import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/auth/presentation/account_lifecycle_gate.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/discover/data/discovery_api_service.dart';
import 'package:health_tribe_app/features/discover/domain/models/discovery_models.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

/// In-memory paginated state for a single Dynamic Discovery tab.
class DiscoveryTabContentState {
  final DiscoveryContentType contentType;
  final List<DiscoveryProfileItem> profiles;
  final List<StoryPost> stories;
  final List<DiscoverChallenge> challenges;
  final int page;
  final bool hasMore;
  final bool isLoading;
  final bool isLoadingMore;
  final bool hasLoaded;
  final String? errorMessage;
  final String? paginationError;

  const DiscoveryTabContentState({
    required this.contentType,
    this.profiles = const [],
    this.stories = const [],
    this.challenges = const [],
    this.page = 0,
    this.hasMore = false,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.hasLoaded = false,
    this.errorMessage,
    this.paginationError,
  });

  bool get isEmpty {
    switch (contentType) {
      case DiscoveryContentType.profile:
        return profiles.isEmpty;
      case DiscoveryContentType.story:
        return stories.isEmpty;
      case DiscoveryContentType.challenge:
        return challenges.isEmpty;
      case DiscoveryContentType.product:
        return false;
      case DiscoveryContentType.unknown:
        return true;
    }
  }

  DiscoveryTabContentState copyWith({
    DiscoveryContentType? contentType,
    List<DiscoveryProfileItem>? profiles,
    List<StoryPost>? stories,
    List<DiscoverChallenge>? challenges,
    int? page,
    bool? hasMore,
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasLoaded,
    String? errorMessage,
    bool clearError = false,
    String? paginationError,
    bool clearPaginationError = false,
  }) {
    return DiscoveryTabContentState(
      contentType: contentType ?? this.contentType,
      profiles: profiles ?? this.profiles,
      stories: stories ?? this.stories,
      challenges: challenges ?? this.challenges,
      page: page ?? this.page,
      hasMore: hasMore ?? this.hasMore,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      paginationError: clearPaginationError
          ? null
          : paginationError ?? this.paginationError,
    );
  }
}

/// Top-level Dynamic Discovery state (strictly in-memory; never persisted to Hive).
class DiscoveryState {
  final List<DiscoveryFilter> filters;
  final String? selectedFilterId;
  final Map<String, DiscoveryTabContentState> tabContents;
  final bool isLoadingFilters;
  final bool hasLoadedFilters;
  final String? filtersError;
  final Set<String> viewedStoryIds;
  final String? openingProfileUserId;

  const DiscoveryState({
    this.filters = const [],
    this.selectedFilterId,
    this.tabContents = const {},
    this.isLoadingFilters = false,
    this.hasLoadedFilters = false,
    this.filtersError,
    this.viewedStoryIds = const {},
    this.openingProfileUserId,
  });

  DiscoveryFilter? get selectedFilter {
    if (filters.isEmpty) return null;
    if (selectedFilterId != null) {
      for (final f in filters) {
        if (f.id == selectedFilterId) return f;
      }
    }
    return filters.first;
  }

  DiscoveryTabContentState? get activeTabContent {
    final active = selectedFilter;
    if (active == null) return null;
    return tabContents[active.id];
  }

  DiscoveryState copyWith({
    List<DiscoveryFilter>? filters,
    String? selectedFilterId,
    bool clearSelectedFilter = false,
    Map<String, DiscoveryTabContentState>? tabContents,
    bool? isLoadingFilters,
    bool? hasLoadedFilters,
    String? filtersError,
    bool clearFiltersError = false,
    Set<String>? viewedStoryIds,
    String? openingProfileUserId,
    bool clearOpeningProfile = false,
  }) {
    return DiscoveryState(
      filters: filters ?? this.filters,
      selectedFilterId: clearSelectedFilter
          ? null
          : (selectedFilterId ?? this.selectedFilterId),
      tabContents: tabContents ?? this.tabContents,
      isLoadingFilters: isLoadingFilters ?? this.isLoadingFilters,
      hasLoadedFilters: hasLoadedFilters ?? this.hasLoadedFilters,
      filtersError: clearFiltersError ? null : (filtersError ?? this.filtersError),
      viewedStoryIds: viewedStoryIds ?? this.viewedStoryIds,
      openingProfileUserId: clearOpeningProfile
          ? null
          : (openingProfileUserId ?? this.openingProfileUserId),
    );
  }
}

class DiscoveryNotifier extends StateNotifier<DiscoveryState> {
  final DiscoveryApiService _api;
  final Ref? _ref;
  Future<void>? _activeFilterLoad;
  bool _activeFilterLoadIsForceRefresh = false;
  int? _activeFilterLoadEpoch;
  int _sessionEpoch = 0;
  final Map<String, Future<void>> _inFlightTabRequests = {};
  final Map<String, int> _tabGeneration = {};

  DiscoveryNotifier({
    DiscoveryApiService? api,
    Ref? ref,
  })  : _api = api ?? DiscoveryApiService(),
        _ref = ref,
        super(const DiscoveryState()) {
    _listenToOfficialChallenges();
  }

  void _listenToOfficialChallenges() {
    if (_ref == null) return;
    try {
      _ref.listen<OfficialChallengesState>(officialChallengesProvider, (_, next) {
        _syncFromOfficialState(next);
      });
    } catch (_) {}
  }

  void _syncFromOfficialState(OfficialChallengesState officialState) {
    if (!mounted || state.tabContents.isEmpty) return;
    var changed = false;
    final nextMap = <String, DiscoveryTabContentState>{};
    for (final entry in state.tabContents.entries) {
      final challenges = entry.value.challenges;
      if (challenges.isEmpty) {
        nextMap[entry.key] = entry.value;
        continue;
      }
      var tabChanged = false;
      final nextChallenges = challenges.map((c) {
        final overview = officialState.overviews[c.id];
        final progress = officialState.progresses[c.id];
        if (overview == null && progress == null) return c;
        var next = c;
        if (overview != null) {
          next = next.applyOverview(overview);
          if (overview.isJoined == false) {
            next = next.copyWith(progress: 0.0);
          }
        }
        if (progress != null && next.isJoined) {
          final ratio = (progress.progressPercentage / 100.0).clamp(0.0, 1.0);
          next = next.copyWith(progress: ratio);
        }
        if (next.isJoined != c.isJoined ||
            next.progress != c.progress ||
            next.overview != c.overview ||
            next.participantCount != c.participantCount) {
          tabChanged = true;
        }
        return next;
      }).toList(growable: false);
      if (tabChanged) changed = true;
      nextMap[entry.key] = tabChanged
          ? entry.value.copyWith(challenges: nextChallenges)
          : entry.value;
    }
    if (changed) {
      state = state.copyWith(tabContents: nextMap);
    }
  }

  Future<void> initIfNeeded() async {
    if (state.hasLoadedFilters || state.isLoadingFilters) return;
    await loadDiscovery();
  }

  /// Refreshes active Discovery tabs and the active tab's page 1 content.
  Future<void> refresh() => loadDiscovery(forceRefresh: true);

  Future<void> loadDiscovery({
    bool forceRefresh = false,
    bool retryOnFilterNotFound = true,
  }) {
    final existing = _activeFilterLoad;
    if (existing != null &&
        (!forceRefresh || _activeFilterLoadIsForceRefresh)) {
      return existing;
    }

    final int epoch = _sessionEpoch;
    if (existing != null && forceRefresh && !_activeFilterLoadIsForceRefresh) {
      return existing.then((_) {
        if (!mounted || epoch != _sessionEpoch) return Future<void>.value();
        return loadDiscovery(
          forceRefresh: true,
          retryOnFilterNotFound: retryOnFilterNotFound,
        );
      });
    }

    _activeFilterLoadIsForceRefresh = forceRefresh;
    _activeFilterLoadEpoch = epoch;
    final future = _performLoadDiscovery(
      sessionEpoch: epoch,
      forceRefresh: forceRefresh,
      retryOnFilterNotFound: retryOnFilterNotFound,
    ).whenComplete(() {
      if (_activeFilterLoadEpoch == epoch) {
        _activeFilterLoad = null;
        _activeFilterLoadIsForceRefresh = false;
        _activeFilterLoadEpoch = null;
      }
    });
    _activeFilterLoad = future;
    return future;
  }

  Future<void> _performLoadDiscovery({
    required int sessionEpoch,
    required bool forceRefresh,
    required bool retryOnFilterNotFound,
  }) async {
    state = state.copyWith(
      isLoadingFilters: true,
      clearFiltersError: true,
    );

    try {
      final filters = await _api.fetchActiveFilters();
      if (!mounted || sessionEpoch != _sessionEpoch) return;

      if (filters.isEmpty) {
        state = state.copyWith(
          filters: const [],
          clearSelectedFilter: true,
          tabContents: const {},
          isLoadingFilters: false,
          hasLoadedFilters: true,
        );
        return;
      }

      final activeIds = filters.map((f) => f.id).toSet();
      final prunedContents = <String, DiscoveryTabContentState>{
        for (final entry in state.tabContents.entries)
          if (activeIds.contains(entry.key)) entry.key: entry.value,
      };

      final previousId = state.selectedFilterId;
      final selectedId = filters.any((f) => f.id == previousId)
          ? previousId!
          : filters.first.id;

      state = state.copyWith(
        filters: filters,
        selectedFilterId: selectedId,
        tabContents: prunedContents,
        isLoadingFilters: false,
        hasLoadedFilters: true,
      );

      final selected = state.selectedFilter!;
      await _loadTabPage(
        selected,
        page: 1,
        reset: true,
        retryOnFilterNotFound: retryOnFilterNotFound,
      );
    } on DiscoveryException catch (e) {
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      _handleAccountRestriction(e);
      state = state.copyWith(
        isLoadingFilters: false,
        hasLoadedFilters: true,
        filtersError: e.message,
      );
    } catch (e) {
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      state = state.copyWith(
        isLoadingFilters: false,
        hasLoadedFilters: true,
        filtersError: 'Unable to load discovery tabs',
      );
    }
  }

  Future<void> selectFilter(String filterId) async {
    DiscoveryFilter? target;
    for (final f in state.filters) {
      if (f.id == filterId) {
        target = f;
        break;
      }
    }
    if (target == null) return;

    final previousId = state.selectedFilterId;
    final switchingFilters = previousId != null && previousId != filterId;
    if (switchingFilters) {
      // Clear previous inactive filter's no-store content and invalidate any
      // delayed in-flight response belonging to the deactivated tab.
      _tabGeneration[previousId] = (_tabGeneration[previousId] ?? 0) + 1;
      final remainingContents =
          Map<String, DiscoveryTabContentState>.from(state.tabContents)
            ..removeWhere((key, _) => key != filterId);
      remainingContents.remove(filterId);
      state = state.copyWith(
        selectedFilterId: filterId,
        tabContents: remainingContents,
      );
    } else {
      state = state.copyWith(selectedFilterId: filterId);
    }

    final existing = state.tabContents[filterId];
    if (existing == null || (!existing.hasLoaded && !existing.isLoading)) {
      await _loadTabPage(target, page: 1, reset: true);
    }
  }

  Future<void> loadNextPage({bool retry = false}) async {
    final active = state.selectedFilter;
    if (active == null) return;
    final tabState = state.tabContents[active.id];
    if (tabState == null ||
        tabState.isLoading ||
        tabState.isLoadingMore ||
        !tabState.hasMore ||
        (!retry && tabState.paginationError != null)) {
      return;
    }

    await _loadTabPage(active, page: tabState.page + 1, reset: false);
  }

  Future<void> _loadTabPage(
    DiscoveryFilter filter, {
    required int page,
    required bool reset,
    bool retryOnFilterNotFound = true,
  }) {
    final int sessionEpoch = _sessionEpoch;
    final generation = _tabGeneration[filter.id] ?? 0;
    final requestPrefix = '${filter.id}:$page:${reset ? 'r' : 'm'}:$sessionEpoch';
    final existing = _inFlightTabRequests['$requestPrefix:$generation'];
    if (existing != null) {
      return existing;
    }

    final tabGen = reset ? generation + 1 : generation;
    if (reset) _tabGeneration[filter.id] = tabGen;
    final requestKey = '$requestPrefix:$tabGen';

    final future = _performLoadTabPage(
      filter,
      page: page,
      reset: reset,
      sessionEpoch: sessionEpoch,
      tabGen: tabGen,
      retryOnFilterNotFound: retryOnFilterNotFound,
    ).whenComplete(() {
      _inFlightTabRequests.remove(requestKey);
    });
    _inFlightTabRequests[requestKey] = future;
    return future;
  }

  Future<void> _performLoadTabPage(
    DiscoveryFilter filter, {
    required int page,
    required bool reset,
    required int sessionEpoch,
    required int tabGen,
    required bool retryOnFilterNotFound,
  }) async {
    final current = state.tabContents[filter.id] ??
        DiscoveryTabContentState(contentType: filter.contentType);

    final nextMap = Map<String, DiscoveryTabContentState>.from(state.tabContents);
    nextMap[filter.id] = current.copyWith(
      isLoading: reset,
      isLoadingMore: !reset,
      clearError: true,
      clearPaginationError: true,
    );
    state = state.copyWith(tabContents: nextMap);

    try {
      final result = await _api.fetchFilterContent(filter.id, page: page);
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      if (_tabGeneration[filter.id] != tabGen) return;
      if (state.selectedFilterId != filter.id) return;
      if (!state.filters.any((f) => f.id == filter.id)) return;

      final updatedMap =
          Map<String, DiscoveryTabContentState>.from(state.tabContents);
      final base = updatedMap[filter.id] ??
          DiscoveryTabContentState(contentType: result.contentType);

      if (!reset && base.page != page - 1) {
        return;
      }

      updatedMap[filter.id] = base.copyWith(
        contentType: result.contentType,
        profiles: reset
            ? result.profiles
            : _dedupeProfiles([...base.profiles, ...result.profiles]),
        stories: reset
            ? result.stories
            : _dedupeStories([...base.stories, ...result.stories]),
        challenges: reset
            ? result.challenges
            : _dedupeChallenges([...base.challenges, ...result.challenges]),
        page: result.page,
        hasMore: result.hasMore,
        isLoading: false,
        isLoadingMore: false,
        hasLoaded: true,
        clearError: true,
      );
      state = state.copyWith(tabContents: updatedMap);
    } on DiscoveryException catch (e) {
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      if (_tabGeneration[filter.id] != tabGen) return;
      if (state.selectedFilterId != filter.id) return;
      _handleAccountRestriction(e);

      // Filter was deactivated or deleted since /filters loaded -> refresh tab bar.
      if (e.isFilterNotFound && retryOnFilterNotFound) {
        final wasSelected = state.selectedFilterId == filter.id;
        final remainingContents =
            Map<String, DiscoveryTabContentState>.from(state.tabContents)
              ..remove(filter.id);
        state = state.copyWith(
          filters: state.filters
              .where((f) => f.id != filter.id)
              .toList(growable: false),
          tabContents: remainingContents,
          clearSelectedFilter: wasSelected,
        );
        if (wasSelected || state.filters.isEmpty) {
          _activeFilterLoad = null;
          _activeFilterLoadIsForceRefresh = false;
          _activeFilterLoadEpoch = null;
          await loadDiscovery(
            forceRefresh: true,
            retryOnFilterNotFound: false,
          );
        }
        return;
      }

      final updatedMap =
          Map<String, DiscoveryTabContentState>.from(state.tabContents);
      final base = updatedMap[filter.id] ??
          DiscoveryTabContentState(contentType: filter.contentType);
      updatedMap[filter.id] = base.copyWith(
        isLoading: false,
        isLoadingMore: false,
        errorMessage: reset ? e.message : null,
        paginationError: reset ? null : e.message,
      );
      state = state.copyWith(tabContents: updatedMap);
    } catch (_) {
      if (!mounted || sessionEpoch != _sessionEpoch) return;
      if (_tabGeneration[filter.id] != tabGen) return;
      if (state.selectedFilterId != filter.id) return;
      final updatedMap =
          Map<String, DiscoveryTabContentState>.from(state.tabContents);
      final base = updatedMap[filter.id] ??
          DiscoveryTabContentState(contentType: filter.contentType);
      updatedMap[filter.id] = base.copyWith(
        isLoading: false,
        isLoadingMore: false,
        errorMessage: reset ? 'Unable to load content' : null,
        paginationError: reset ? null : 'Unable to load more content',
      );
      state = state.copyWith(tabContents: updatedMap);
    }
  }

  /// Revalidates live story access when a profile avatar/story ring is tapped.
  Future<LatestAccessibleStoryResult> fetchLatestProfileStory(String userId) async {
    final sessionEpoch = _sessionEpoch;
    state = state.copyWith(openingProfileUserId: userId);
    try {
      final result = await _api.fetchLatestStory(userId);
      if (!mounted || sessionEpoch != _sessionEpoch) return result;

      if (!result.hasStory || result.story == null) {
        _setProfileHasActiveStory(userId, false);
      }
      return result;
    } on DiscoveryException catch (e) {
      if (mounted && sessionEpoch == _sessionEpoch) {
        _handleAccountRestriction(e);
        if (e.isNotFound) {
          _removeProfileFromTabs(userId);
        } else if (e.isProfileForbidden) {
          _setProfileHasActiveStory(userId, false);
        }
      }
      rethrow;
    } finally {
      if (mounted) {
        state = state.copyWith(clearOpeningProfile: true);
      }
    }
  }

  void markStoriesViewed(Iterable<String> storyIds) {
    final next = {...state.viewedStoryIds, ...storyIds};
    state = state.copyWith(viewedStoryIds: next);
  }

  /// Toggles like on an in-memory Discovery story without touching Hive caches.
  Future<void> toggleStoryLike(String storyId) async {
    StoryPost? current;
    for (final tab in state.tabContents.values) {
      if (tab.contentType != DiscoveryContentType.story) continue;
      for (final s in tab.stories) {
        if (s.id == storyId) {
          current = s;
          break;
        }
      }
      if (current != null) break;
    }
    if (current == null) return;

    final prevLiked = current.isLiked;
    final prevCount = current.likesCount;
    final optimisticLiked = !prevLiked;
    final optimisticCount = (prevCount + (optimisticLiked ? 1 : -1)).clamp(0, 1 << 30);

    _updateStoryInTabs(
      storyId,
      (s) => s.copyWith(
        isLiked: optimisticLiked,
        likesCount: s.isLikesHidden ? s.likesCount : optimisticCount,
      ),
    );

    try {
      final remote = await StoryService.toggleLike(storyId);
      if (!mounted) return;
      _updateStoryInTabs(
        storyId,
        (s) => s.copyWith(
          isLiked: remote.isActive,
          likesCount: s.isLikesHidden ? s.likesCount : remote.count,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      _updateStoryInTabs(
        storyId,
        (s) => s.copyWith(isLiked: prevLiked, likesCount: prevCount),
      );
    }
  }

  void _updateStoryInTabs(
    String storyId,
    StoryPost Function(StoryPost) transform,
  ) {
    final nextMap = <String, DiscoveryTabContentState>{};
    for (final entry in state.tabContents.entries) {
      if (entry.value.contentType == DiscoveryContentType.story) {
        nextMap[entry.key] = entry.value.copyWith(
          stories: entry.value.stories
              .map((s) => s.id == storyId ? transform(s) : s)
              .toList(growable: false),
        );
      } else {
        nextMap[entry.key] = entry.value;
      }
    }
    state = state.copyWith(tabContents: nextMap);
  }

  /// Clears all personalized Discovery state on logout/account switch.
  void reset() {
    _sessionEpoch++;
    _activeFilterLoad = null;
    _activeFilterLoadIsForceRefresh = false;
    _activeFilterLoadEpoch = null;
    _inFlightTabRequests.clear();
    _tabGeneration.clear();
    state = const DiscoveryState();
  }

  @override
  void dispose() {
    _sessionEpoch++;
    _activeFilterLoad = null;
    _inFlightTabRequests.clear();
    _tabGeneration.clear();
    super.dispose();
  }

  void _setProfileHasActiveStory(String userId, bool hasActiveStory) {
    final nextMap = <String, DiscoveryTabContentState>{};
    for (final entry in state.tabContents.entries) {
      if (entry.value.contentType == DiscoveryContentType.profile) {
        nextMap[entry.key] = entry.value.copyWith(
          profiles: entry.value.profiles
              .map((p) => p.id == userId
                  ? p.copyWith(hasActiveStory: hasActiveStory)
                  : p)
              .toList(growable: false),
        );
      } else {
        nextMap[entry.key] = entry.value;
      }
    }
    state = state.copyWith(tabContents: nextMap);
  }

  void _removeProfileFromTabs(String userId) {
    final nextMap = <String, DiscoveryTabContentState>{};
    for (final entry in state.tabContents.entries) {
      if (entry.value.contentType == DiscoveryContentType.profile) {
        nextMap[entry.key] = entry.value.copyWith(
          profiles: entry.value.profiles
              .where((p) => p.id != userId)
              .toList(growable: false),
        );
      } else {
        nextMap[entry.key] = entry.value;
      }
    }
    state = state.copyWith(tabContents: nextMap);
  }

  void updateChallengeOverview(
    String challengeId,
    OfficialChallengeOverview overview,
  ) {
    if (!mounted || state.tabContents.isEmpty) return;
    var changed = false;
    final nextMap = <String, DiscoveryTabContentState>{};
    for (final entry in state.tabContents.entries) {
      final challenges = entry.value.challenges;
      if (challenges.any((c) => c.id == challengeId)) {
        changed = true;
        nextMap[entry.key] = entry.value.copyWith(
          challenges: challenges
              .map((c) => c.id == challengeId ? c.applyOverview(overview) : c)
              .toList(growable: false),
        );
      } else {
        nextMap[entry.key] = entry.value;
      }
    }
    if (changed) {
      state = state.copyWith(tabContents: nextMap);
    }
  }

  void _handleAccountRestriction(DiscoveryException error) {
    if (_ref == null || !error.isAccountRestricted) return;
    try {
      _ref.read(accountDeletionSignalProvider.notifier).state++;
      _ref.read(accountLifecycleRefreshProvider.notifier).state++;
    } catch (_) {}
  }

  List<DiscoveryProfileItem> _dedupeProfiles(List<DiscoveryProfileItem> list) {
    final seen = <String>{};
    return list.where((p) => seen.add(p.id)).toList(growable: false);
  }

  List<StoryPost> _dedupeStories(List<StoryPost> list) {
    final seen = <String>{};
    return list.where((s) => seen.add(s.id)).toList(growable: false);
  }

  List<DiscoverChallenge> _dedupeChallenges(List<DiscoverChallenge> list) {
    final seen = <String>{};
    return list.where((c) => seen.add(c.id)).toList(growable: false);
  }
}

final discoveryApiServiceProvider = Provider<DiscoveryApiService>(
  (ref) => DiscoveryApiService(),
);

final discoveryProvider =
    StateNotifierProvider<DiscoveryNotifier, DiscoveryState>(
  (ref) => DiscoveryNotifier(
    api: ref.read(discoveryApiServiceProvider),
    ref: ref,
  ),
);
