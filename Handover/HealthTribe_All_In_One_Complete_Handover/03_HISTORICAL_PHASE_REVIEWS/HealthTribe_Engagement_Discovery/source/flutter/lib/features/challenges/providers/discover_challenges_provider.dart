import 'package:health_tribe_app/core/services/challenge_widget_service.dart';
import 'package:health_tribe_app/features/challenges/services/run_your_way_widget.dart';
import 'package:health_tribe_app/features/challenges/services/klik_meal_widget.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/challenge_task_config.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_overview.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
export 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart'
    show officialChallengeOverviewProvider;
import 'package:health_tribe_app/features/challenges/providers/challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/providers/official_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/services/challenges_coordinator.dart';

class DiscoverChallengesState {
  final List<DiscoverChallenge> allChallenges;
  final String searchQuery;
  final String selectedCategory; // 'For you', 'Trending', 'Challenge', 'Nutrition', 'Wellness'
  final bool isLoading;
  final bool hasLoadError;

  const DiscoverChallengesState({
    this.allChallenges = const [],
    this.searchQuery = '',
    this.selectedCategory = 'For you',
    this.isLoading = false,
    this.hasLoadError = false,
  });

  DiscoverChallengesState copyWith({
    List<DiscoverChallenge>? allChallenges,
    String? searchQuery,
    String? selectedCategory,
    bool? isLoading,
    bool? hasLoadError,
  }) {
    return DiscoverChallengesState(
      allChallenges: allChallenges ?? this.allChallenges,
      searchQuery: searchQuery ?? this.searchQuery,
      selectedCategory: selectedCategory ?? this.selectedCategory,
      isLoading: isLoading ?? this.isLoading,
      hasLoadError: hasLoadError ?? this.hasLoadError,
    );
  }

  /// Filtered challenges based on selected category and search query
  DiscoverChallenge? get featuredChallenge => allChallenges
      .where((challenge) => challenge.tags.any(
            (tag) => tag.trim().toLowerCase() == 'featured',
          ))
      .firstOrNull;

  List<DiscoverChallenge> get filteredChallenges {
    final query = searchQuery.trim().toLowerCase();
    final cat = selectedCategory.trim().toLowerCase();

    Iterable<DiscoverChallenge> list = allChallenges;

    if (cat == 'series') {
      return const [];
    } else if (cat == 'nutrition') {
      list = list.where((c) {
        final cCat = c.category.toLowerCase();
        final cTags = c.tags.map((t) => t.toLowerCase()).toList();
        return ChallengeTaskConfig.isMealChallenge(c) ||
            cCat.contains('nutrition') ||
            cTags.any((t) => t == 'nutrition' || t == 'meal' || t == 'food' || t == 'klik');
      });
    } else if (cat == 'challenge') {
      list = list.where((c) {
        final cCat = c.category.toLowerCase();
        final cTags = c.tags.map((t) => t.toLowerCase()).toList();
        return !ChallengeTaskConfig.isMealChallenge(c) &&
            (cCat.contains('challenge') ||
                cCat.isEmpty ||
                cTags.any((t) => t == 'challenge') ||
                cTags.isNotEmpty);
      });
    } else if (cat == 'trending') {
      final trendingList = list.where((c) {
        final cCat = c.category.toLowerCase();
        final cTags = c.tags.map((t) => t.toLowerCase()).toList();
        return cCat.contains('trending') ||
            cTags.any((t) => t == 'trending' || t == 'featured' || t == 'popular') ||
            c.participantCount > 0;
      }).toList();
      trendingList.sort((a, b) => b.participantCount.compareTo(a.participantCount));
      list = trendingList;
    }

    if (query.isEmpty) return list.toList();
    return list.where((c) {
      return c.title.toLowerCase().contains(query) ||
          c.description.toLowerCase().contains(query) ||
          c.tags.any((t) => t.toLowerCase().contains(query));
    }).toList();
  }
}

class DiscoverChallengesNotifier extends StateNotifier<DiscoverChallengesState> {
  static const String _catalogCacheBox = 'discover_official_challenges_v1';
  static const String _catalogCacheKey = 'available_challenges';
  static const int _catalogPageSize = 20;
  static const Duration _catalogCacheTtl = Duration(minutes: 30);

  final Ref? _ref;
  Future<void>? _activeFetch;
  bool _activeFetchIsForceRefresh = false;
  int? _activeFetchEpoch;
  int _loadEpoch = 0;
  bool _authGateActive = false;
  bool _isAuthenticated = false;
  String? _accountId;
  final Set<String> _coordinatorEnrolledIds = <String>{};

  DiscoverChallengesNotifier([this._ref]) : super(const DiscoverChallengesState()) {
    loadChallenges();
    _listenToCoordinator();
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
    if (!mounted || state.allChallenges.isEmpty) return;
    var changed = false;
    final updated = state.allChallenges.map((c) {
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
        changed = true;
      }
      return next;
    }).toList();

    if (changed) {
      state = state.copyWith(allChallenges: updated);
    }
  }

  bool get _canAccessPersonalized {
    if (!_authGateActive) return true;
    return _isAuthenticated && _accountId != null && _accountId!.isNotEmpty;
  }

  String? _scopedCatalogCacheKeyFor(String? accountId) {
    final uid = accountId?.trim();
    if (uid != null && uid.isNotEmpty) {
      return '${uid}_$_catalogCacheKey';
    }
    if (_authGateActive) return null;
    return _catalogCacheKey;
  }

  void setAuthState({
    required bool isAuthenticated,
    String? accountId,
  }) {
    _authGateActive = true;
    final normalized = accountId?.trim();
    final nextAccount =
        (isAuthenticated && normalized != null && normalized.isNotEmpty)
            ? normalized
            : null;
    _loadEpoch++;
    _activeFetch = null;
    _activeFetchIsForceRefresh = false;
    _activeFetchEpoch = null;
    _coordinatorEnrolledIds.clear();
    _isAuthenticated = nextAccount != null;
    _accountId = nextAccount;
    unawaited(ChallengeWidgetService.setAccount(nextAccount));
    unawaited(RunYourWayWidget.setAccount(nextAccount));
    unawaited(KlikMealWidget.setAccount(nextAccount));
    if (mounted) {
      state = const DiscoverChallengesState();
    }
    if (nextAccount != null) {
      unawaited(loadChallenges());
    }
  }

  void _listenToCoordinator() {
    if (_ref == null) return;
    try {
      _ref.listen<ChallengesCoordinator>(challengesCoordinatorProvider, (_, coordinator) {
        _syncFromCoordinator(coordinator);
      });
    } catch (_) {}
  }

  void _syncFromCoordinator(ChallengesCoordinator coordinator) {
    if (!mounted) return;
    final updated = state.allChallenges.map((c) {
      final enrollment = coordinator.getEnrollment(c.id);
      if (enrollment != null) {
        _coordinatorEnrolledIds.add(c.id);
        return c.copyWith(
          isJoined: enrollment.isActive,
          progress: enrollment.progressRatio,
        );
      }
      if (_coordinatorEnrolledIds.remove(c.id)) {
        return c.copyWith(
          isJoined: c.overview?.isJoined ?? false,
          progress: 0.0,
        );
      }
      return c;
    }).toList();
    state = state.copyWith(allChallenges: updated);
  }

  List<Map<String, dynamic>>? _extractChallengeMaps(dynamic payload) {
    List<dynamic>? items;
    if (payload is List) {
      items = payload;
    } else if (payload is Map) {
      final map = OfficialChallengesService.normalizeJsonMap(payload);
      if (map['data'] is List) {
        items = map['data'] as List;
      } else if (map['challenges'] is List) {
        items = map['challenges'] as List;
      } else if (map['available_challenges'] is List) {
        items = map['available_challenges'] as List;
      } else if (map['results'] is List) {
        items = map['results'] as List;
      }
    }

    if (items == null || items.any((item) => item is! Map)) return null;
    return items
        .whereType<Map>()
        .map(
          (item) => item is Map<String, dynamic>
              ? item
              : OfficialChallengesService.normalizeJsonMap(item),
        )
        .toList();
  }

  List<DiscoverChallenge> _resolveCatalog(List<DiscoverChallenge> rawCatalog) {
    final existingOverviews = <String, OfficialChallengeOverview>{
      for (final c in state.allChallenges)
        if (c.overview != null) c.id: c.overview!,
    };

    var resolved = rawCatalog.map((c) {
      final cachedOverview = OfficialChallengesService.instance.getCachedOverview(c.id) ??
          existingOverviews[c.id];
      return cachedOverview != null ? c.applyOverview(cachedOverview) : c;
    }).toList();

    if (_ref != null) {
      try {
        final coordinator = _ref.read(challengesCoordinatorProvider);
        resolved = resolved.map((c) {
          final enrollment = coordinator.getEnrollment(c.id);
          if (enrollment != null) {
            return c.copyWith(
              isJoined: enrollment.isActive,
              progress: enrollment.progressRatio,
            );
          }
          return c.copyWith(
            isJoined: c.isJoined || coordinator.isEnrolled(c.id),
            progress: c.progress,
          );
        }).toList();
      } catch (_) {}
    }

    // Official running stays hidden until ingestion and reconciliation ship.
    return resolved.where((challenge) {
      if (challenge.localPromotion != null) return true;
      return challenge.overview?.running == null &&
          !OfficialRunConfig.matches(
            challenge.experienceHint,
            challenge.activitySourceTypes,
          );
    }).toList();
  }

  Future<List<DiscoverChallenge>> _readCachedCatalog({
    required int epoch,
    required String? accountId,
  }) async {
    try {
      final cacheKey = _scopedCatalogCacheKeyFor(accountId);
      if (cacheKey == null) return const [];
      final cached = await HiveService.instance.getValidCache(
        _catalogCacheBox,
        cacheKey,
      );
      if (epoch != _loadEpoch || accountId != _accountId) return const [];
      final rawMaps = _extractChallengeMaps(cached);
      if (rawMaps == null || rawMaps.isEmpty) return const [];
      return rawMaps.map(DiscoverChallenge.fromJson).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Loads challenges using Stale-While-Revalidate:
  /// 1. Hydrates cached challenges from Hive immediately (0ms).
  /// 2. Revalidates against `/api/challenges-v2/official/available` in the background.
  ///
  /// Uses synchronous single-flight registration before any `await` so concurrent
  /// callers (e.g. constructor + auth initialization) share one in-flight operation.
  Future<void> loadChallenges({bool forceRefresh = false}) {
    if (!_canAccessPersonalized) {
      return Future<void>.value();
    }
    final existing = _activeFetch;
    if (existing != null && (!forceRefresh || _activeFetchIsForceRefresh)) {
      return existing;
    }

    final int epoch = _loadEpoch;
    final String? capturedAccountId = _accountId;
    if (existing != null && forceRefresh && !_activeFetchIsForceRefresh) {
      return existing.then((_) {
        if (!mounted || epoch != _loadEpoch || capturedAccountId != _accountId) {
          return Future<void>.value();
        }
        return loadChallenges(forceRefresh: true);
      });
    }

    _activeFetchIsForceRefresh = forceRefresh;
    _activeFetchEpoch = epoch;
    final future = _runLoadChallenges(
      forceRefresh: forceRefresh,
      epoch: epoch,
      accountId: capturedAccountId,
    ).whenComplete(() {
      if (_activeFetchEpoch == epoch) {
        _activeFetch = null;
        _activeFetchIsForceRefresh = false;
        _activeFetchEpoch = null;
      }
    });
    _activeFetch = future;
    return future;
  }

  Future<void> _runLoadChallenges({
    required bool forceRefresh,
    required int epoch,
    required String? accountId,
  }) async {
    if (!forceRefresh && state.allChallenges.isEmpty) {
      final cachedChallenges = await _readCachedCatalog(
        epoch: epoch,
        accountId: accountId,
      );
      if (!mounted || epoch != _loadEpoch || accountId != _accountId) return;
      if (cachedChallenges.isNotEmpty) {
        final resolvedCached = _resolveCatalog(cachedChallenges);
        state = state.copyWith(
          allChallenges: resolvedCached,
          isLoading: false,
        );
      }
    }

    if (!mounted || epoch != _loadEpoch || accountId != _accountId) return;
    state = state.copyWith(
      isLoading: state.allChallenges.isEmpty,
      hasLoadError: false,
    );

    await _fetchAndCacheCatalog(
      epoch: epoch,
      accountId: accountId,
    );
  }

  Future<void> _fetchAndCacheCatalog({
    required int epoch,
    required String? accountId,
  }) async {
    bool isCurrentLoad() =>
        mounted && epoch == _loadEpoch && accountId == _accountId;

    final rawItemsById = <String, Map<String, dynamic>>{};
    final challengesById = <String, DiscoverChallenge>{};

    try {
      final dio = DioClient.instance.dio;
      for (var page = 1; isCurrentLoad(); page++) {
        final response = await dio.get(
          '/api/challenges-v2/official/available',
          queryParameters: {'page': page, 'limit': _catalogPageSize},
          options: Options(extra: {'useCache': false}),
        );
        if (!isCurrentLoad()) return;

        final items = _extractChallengeMaps(response.data);
        if (response.statusCode != 200 || items == null) {
          throw const FormatException('Invalid official challenge catalog page');
        }

        final previousCount = challengesById.length;
        for (final item in items) {
          final challenge = DiscoverChallenge.fromJson(item);
          if (challenge.id.trim().isEmpty) {
            throw const FormatException('Official challenge is missing an ID');
          }
          rawItemsById.putIfAbsent(challenge.id, () => item);
          challengesById.putIfAbsent(challenge.id, () => challenge);
        }
        if (items.length < _catalogPageSize) break;
        if (challengesById.length == previousCount) {
          throw const FormatException('Official challenge catalog page repeated');
        }
      }
    } catch (e) {
      if (!isCurrentLoad()) return;
      debugPrint('[DiscoverChallengesProvider] Failed to fetch official challenges: $e');
      state = state.copyWith(isLoading: false, hasLoadError: true);
      return;
    }

    if (!isCurrentLoad()) return;
    final cacheKey = _scopedCatalogCacheKeyFor(accountId);
    if (cacheKey != null) {
      try {
        await HiveService.instance.putCache(
          _catalogCacheBox,
          cacheKey,
          rawItemsById.values.toList(),
          ttl: _catalogCacheTtl,
        );
      } catch (_) {}
    }

    if (!isCurrentLoad()) return;
    final resolvedChallenges = _resolveCatalog(challengesById.values.toList());
    if (resolvedChallenges.isNotEmpty && _ref != null) {
      try {
        _ref.read(officialChallengesProvider.notifier).registerActiveOfficialIds(
              resolvedChallenges
                  .where((c) => c.isJoined)
                  .map((c) => c.id),
            );
      } catch (_) {}
    }
    state = state.copyWith(
      allChallenges: resolvedChallenges,
      isLoading: false,
      hasLoadError: false,
    );
  }

  void updateSearch(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void selectCategory(String category) {
    state = state.copyWith(selectedCategory: category);
  }

  Future<OfficialChallengeJoinResult> joinOfficialChallenge(String challengeId) async {
    if (!_canAccessPersonalized) {
      return OfficialChallengeJoinResult(
        success: false,
        challengeId: challengeId,
        errorMessage: 'Authentication required',
      );
    }
    final capturedEpoch = _loadEpoch;
    final capturedAccountId = _accountId;
    final OfficialChallengeJoinResult result;
    if (_ref != null) {
      result = await _ref
          .read(officialChallengesProvider.notifier)
          .joinChallenge(challengeId);
    } else {
      result = await OfficialChallengesService.instance.joinOfficialChallenge(challengeId);
    }
    if (!mounted || !result.success || capturedEpoch != _loadEpoch || capturedAccountId != _accountId) {
      return result;
    }

    final cachedOverview = OfficialChallengesService.instance.getCachedOverview(challengeId);
    final updated = state.allChallenges.map((c) {
      if (c.id == challengeId) {
        final nextCount = result.alreadyJoined
            ? c.participantCount
            : (cachedOverview != null ? cachedOverview.joinedCount : c.participantCount + 1);
        final updatedChallenge = c.copyWith(
          isJoined: true,
          participantCount: nextCount,
          joinedCount: cachedOverview?.displayJoinedCount,
          progress: c.progress > 0 ? c.progress : 0.05,
          overview: cachedOverview ??
              c.overview?.copyWith(
                enrollmentId: result.enrollmentId,
                enrollmentStatus: result.status ?? 'ACTIVE',
                isJoined: true,
                joinedCount: nextCount,
              ),
        );
        return updatedChallenge;
      }
      return c;
    }).toList();

    state = state.copyWith(allChallenges: updated);
    unawaited(OfficialChallengesService.instance.fetchProgress(challengeId, forceRefresh: true));
    return result;
  }

  void toggleJoin(String challengeId) {
    bool nextJoinedState = false;
    final updated = state.allChallenges.map((c) {
      if (c.id == challengeId) {
        final newJoined = !c.isJoined;
        nextJoinedState = newJoined;
        final newCount = newJoined
            ? c.participantCount + 1
            : (c.participantCount > 0 ? c.participantCount - 1 : 0);
        return c.copyWith(
          isJoined: newJoined,
          participantCount: newCount,
          // Preserve past progress if user rejoins, or default to initial 0.05
          progress: newJoined ? (c.progress > 0 ? c.progress : 0.05) : c.progress,
        );
      }
      return c;
    }).toList();

    state = state.copyWith(allChallenges: updated);

    if (_ref != null) {
      try {
        final coordinator = _ref.read(challengesCoordinatorProvider);
        if (nextJoinedState) {
          coordinator.enrollInChallenge(challengeId: challengeId);
        } else {
          coordinator.leaveChallenge(challengeId);
        }
      } catch (_) {}
    }
  }

  void updateProgress(String challengeId, double progress) {
    final updated = state.allChallenges.map((c) {
      if (c.id == challengeId) {
        return c.copyWith(progress: progress.clamp(0.0, 1.0));
      }
      return c;
    }).toList();

    state = state.copyWith(allChallenges: updated);
  }

  void updateChallengeWithOverview(String challengeId, OfficialChallengeOverview overview) {
    final updated = state.allChallenges.map((c) {
      if (c.id == challengeId) {
        return c.applyOverview(overview);
      }
      return c;
    }).toList();

    state = state.copyWith(allChallenges: updated);
  }

  Future<bool> leaveOfficialChallenge(String challengeId) async {
    if (!_canAccessPersonalized) return false;
    final capturedEpoch = _loadEpoch;
    final capturedAccountId = _accountId;
    bool serverAborted = false;
    final isOfficialUuid = OfficialChallengesService.isValidUuid(challengeId);
    if (isOfficialUuid) {
      if (_ref != null) {
        final result = await _ref
            .read(officialChallengesProvider.notifier)
            .quitChallenge(challengeId);
        serverAborted = result.success;
      } else {
        final result = await OfficialChallengesService.instance.quitOfficialChallenge(challengeId);
        serverAborted = result.success;
      }
    }

    if (!mounted || capturedEpoch != _loadEpoch || capturedAccountId != _accountId) {
      return serverAborted;
    }

    _coordinatorEnrolledIds.remove(challengeId);
    final updated = state.allChallenges.map((c) {
      if (c.id == challengeId) {
        final nextCount = c.participantCount > 0 ? c.participantCount - 1 : 0;
        final nextOverview = c.overview?.copyWith(
          enrollmentStatus: 'ABORTED',
          isJoined: false,
          joinedCount: nextCount,
        );
        return c.copyWith(
          isJoined: false,
          participantCount: nextCount,
          joinedCount: nextOverview?.displayJoinedCount ?? '$nextCount Joined',
          progress: 0.0,
          overview: nextOverview,
        );
      }
      return c;
    }).toList();

    state = state.copyWith(allChallenges: updated);

    if (_ref != null) {
      try {
        final coordinator = _ref.read(challengesCoordinatorProvider);
        if (!isOfficialUuid || coordinator.isEnrolled(challengeId)) {
          await coordinator.leaveChallenge(challengeId);
        }
      } catch (_) {}
    }

    return serverAborted;
  }

  Future<void> clearCache() async {
    _loadEpoch++;
    _coordinatorEnrolledIds.clear();
    _activeFetch = null;
    _activeFetchIsForceRefresh = false;
    _activeFetchEpoch = null;
    if (mounted) {
      state = const DiscoverChallengesState();
    }
    try {
      await HiveService.instance.clear(_catalogCacheBox);
    } catch (_) {}
  }

  @override
  void dispose() {
    _loadEpoch++;
    _activeFetch = null;
    _activeFetchIsForceRefresh = false;
    _activeFetchEpoch = null;
    super.dispose();
  }
}

final discoverChallengesProvider =
    StateNotifierProvider<DiscoverChallengesNotifier, DiscoverChallengesState>(
  (ref) => DiscoverChallengesNotifier(ref),
);

