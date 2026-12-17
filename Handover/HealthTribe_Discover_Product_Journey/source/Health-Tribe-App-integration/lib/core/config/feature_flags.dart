import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

/// Admin-controlled remote feature flags and copy for HealthTribe.
class FeatureFlagKeys {
  FeatureFlagKeys._();

  static const String discoverTrendingPostsEnabled =
      'discover_trending_posts_enabled';
  static const String discoverTrendingPostsTitle =
      'discover_trending_posts_title';
  static const String discoverSeriesProgramsEnabled =
      'discover_series_programs_enabled';
  static const String discoverProductsEnabled =
      'discover_products_enabled';
}

class FeatureFlagsState {
  static const String defaultTrendingPostsTitle = 'View trending posts';
  static const int maxTitleLength = 60;

  final bool discoverTrendingPostsEnabled;
  final String discoverTrendingPostsTitle;
  final bool discoverSeriesProgramsEnabled;
  final bool discoverProductsEnabled;
  final bool isLoading;
  final DateTime? lastSyncedAt;

  const FeatureFlagsState({
    required this.discoverTrendingPostsEnabled,
    this.discoverTrendingPostsTitle = defaultTrendingPostsTitle,
    this.discoverSeriesProgramsEnabled = false,
    this.discoverProductsEnabled = false,
    this.isLoading = false,
    this.lastSyncedAt,
  });

  static String sanitizeTitle(String? raw) {
    final cleaned = (raw ?? '')
        .replaceAll(
          RegExp(r'[\x00-\x1F\x7F\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]'),
          '',
        )
        .trim();
    if (cleaned.isEmpty) return defaultTrendingPostsTitle;
    if (cleaned.length <= maxTitleLength) return cleaned;
    return cleaned.substring(0, maxTitleLength);
  }

  FeatureFlagsState copyWith({
    bool? discoverTrendingPostsEnabled,
    String? discoverTrendingPostsTitle,
    bool? discoverSeriesProgramsEnabled,
    bool? discoverProductsEnabled,
    bool? isLoading,
    DateTime? lastSyncedAt,
  }) {
    return FeatureFlagsState(
      discoverTrendingPostsEnabled:
          discoverTrendingPostsEnabled ?? this.discoverTrendingPostsEnabled,
      discoverTrendingPostsTitle:
          discoverTrendingPostsTitle ?? this.discoverTrendingPostsTitle,
      discoverSeriesProgramsEnabled:
          discoverSeriesProgramsEnabled ?? this.discoverSeriesProgramsEnabled,
      discoverProductsEnabled:
          discoverProductsEnabled ?? this.discoverProductsEnabled,
      isLoading: isLoading ?? this.isLoading,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }
}

class FeatureFlagsNotifier extends StateNotifier<FeatureFlagsState> {
  static const String _enabledCacheKey =
      'ff_discover_trending_posts_enabled_v1';
  static const String _titleCacheKey = 'ff_discover_trending_posts_title_v1';
  static const String _seriesEnabledCacheKey =
      'ff_discover_series_programs_enabled_v1';
  static const String _productsEnabledCacheKey =
      'ff_discover_products_enabled_v1';
  static const Duration _refreshTtl = Duration(minutes: 5);

  /// Compile-time fallback before the first remote sync completes.
  static const bool _compileDefaultEnabled = bool.fromEnvironment(
    'ENABLE_DISCOVER_TRENDING_POSTS',
    defaultValue: false,
  );
  static const bool _compileSeriesDefaultEnabled = bool.fromEnvironment(
    'ENABLE_DISCOVER_SERIES_PROGRAMS',
    defaultValue: false,
  );
  static const bool _qaProductsOverride = bool.fromEnvironment(
    'ENABLE_DISCOVER_PRODUCTS',
    defaultValue: false,
  );

  /// QA-only compile-time override for local testing (ignored in production).
  static bool get isProductsQaOverrideEnabled => !Env.isProd && _qaProductsOverride;

  final Future<Map<String, dynamic>?> Function()? _remoteFetcher;
  bool _initialized = false;
  Future<void>? _inFlightInit;

  FeatureFlagsNotifier({
    Future<Map<String, dynamic>?> Function()? remoteFetcher,
  })  : _remoteFetcher = remoteFetcher,
        super(
          FeatureFlagsState(
            discoverTrendingPostsEnabled:
                (!Env.isProd || kDebugMode) ? true : _compileDefaultEnabled,
            discoverSeriesProgramsEnabled: _compileSeriesDefaultEnabled,
            discoverProductsEnabled: isProductsQaOverrideEnabled,
          ),
        );

  Future<void> initIfNeeded({bool forceRefresh = false}) {
    if (!forceRefresh && _inFlightInit != null) {
      return _inFlightInit!;
    }
    if (_initialized && !forceRefresh) {
      final last = state.lastSyncedAt;
      if (last != null && DateTime.now().difference(last) < _refreshTtl) {
        return Future.value();
      }
    }
    final future = _runInit();
    _inFlightInit = future;
    future.whenComplete(() {
      if (identical(_inFlightInit, future)) {
        _inFlightInit = null;
      }
    });
    return future;
  }

  Future<void> _runInit() async {
    _initialized = true;
    await _loadCachedState();
    await refreshRemoteFlags();
  }

  Future<void> _loadCachedState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedEnabled = prefs.getBool(_enabledCacheKey);
      final cachedTitle = prefs.getString(_titleCacheKey);
      final cachedSeriesEnabled = prefs.getBool(_seriesEnabledCacheKey);
      final cachedProductsEnabled = prefs.getBool(_productsEnabledCacheKey);

      if (!mounted) return;
      state = state.copyWith(
        discoverTrendingPostsEnabled:
            cachedEnabled ?? state.discoverTrendingPostsEnabled,
        discoverTrendingPostsTitle: cachedTitle != null
            ? FeatureFlagsState.sanitizeTitle(cachedTitle)
            : state.discoverTrendingPostsTitle,
        discoverSeriesProgramsEnabled:
            cachedSeriesEnabled ?? state.discoverSeriesProgramsEnabled,
        discoverProductsEnabled: isProductsQaOverrideEnabled ||
            (cachedProductsEnabled ?? state.discoverProductsEnabled),
      );
    } catch (e) {
      debugPrint('FeatureFlagsNotifier._loadCachedState warning: $e');
    }
  }

  Future<void> refreshRemoteFlags() async {
    if (!mounted) return;
    state = state.copyWith(isLoading: true);

    try {
      final payload = await (_remoteFetcher != null
          ? _remoteFetcher()
          : _defaultRemoteFetch());

      if (payload != null) {
        bool nextEnabled = state.discoverTrendingPostsEnabled;
        String nextTitle = state.discoverTrendingPostsTitle;
        bool nextSeriesEnabled = state.discoverSeriesProgramsEnabled;
        bool nextProductsEnabled = state.discoverProductsEnabled;
        final prefs = await SharedPreferences.getInstance();

        if (payload.containsKey(FeatureFlagKeys.discoverTrendingPostsEnabled)) {
          final raw = payload[FeatureFlagKeys.discoverTrendingPostsEnabled];
          nextEnabled = raw == true || raw?.toString().toLowerCase() == 'true';
          await prefs.setBool(_enabledCacheKey, nextEnabled);
        }

        if (payload.containsKey(FeatureFlagKeys.discoverTrendingPostsTitle)) {
          final rawTitle =
              payload[FeatureFlagKeys.discoverTrendingPostsTitle]?.toString();
          nextTitle = FeatureFlagsState.sanitizeTitle(rawTitle);
          await prefs.setString(_titleCacheKey, nextTitle);
        }

        if (payload.containsKey(FeatureFlagKeys.discoverSeriesProgramsEnabled)) {
          final rawSeries =
              payload[FeatureFlagKeys.discoverSeriesProgramsEnabled];
          nextSeriesEnabled =
              rawSeries == true || rawSeries?.toString().toLowerCase() == 'true';
          await prefs.setBool(_seriesEnabledCacheKey, nextSeriesEnabled);
        }

        if (payload.containsKey(FeatureFlagKeys.discoverProductsEnabled)) {
          final rawProducts = payload[FeatureFlagKeys.discoverProductsEnabled];
          final remoteEnabled =
              rawProducts == true || rawProducts?.toString().toLowerCase() == 'true';
          nextProductsEnabled = isProductsQaOverrideEnabled || remoteEnabled;
          await prefs.setBool(_productsEnabledCacheKey, remoteEnabled);
        }

        if (!mounted) return;
        state = state.copyWith(
          discoverTrendingPostsEnabled: nextEnabled,
          discoverTrendingPostsTitle: nextTitle,
          discoverSeriesProgramsEnabled: nextSeriesEnabled,
          discoverProductsEnabled: nextProductsEnabled,
          isLoading: false,
          lastSyncedAt: DateTime.now(),
        );
        return;
      }
    } catch (e) {
      debugPrint('FeatureFlagsNotifier.refreshRemoteFlags fallback: $e');
    }

    if (!mounted) return;
    state = state.copyWith(
      isLoading: false,
      lastSyncedAt: DateTime.now(),
    );
  }

  Future<Map<String, dynamic>?> _defaultRemoteFetch() async {
    final res = await ApiService.authGet('api/config/features');
    if (res.statusCode == 404) {
      debugPrint('FeatureFlagsNotifier: api/config/features returned 404; using defaults');
      return null;
    }
    if (!res.success || res.data == null) return null;

    if (res.data is Map<String, dynamic>) {
      final map = res.data as Map<String, dynamic>;
      if (map['features'] is Map<String, dynamic>) {
        return map['features'] as Map<String, dynamic>;
      }
      return map;
    }
    if (res.data is String) {
      final decoded = jsonDecode(res.data as String);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    }
    return null;
  }
}

final featureFlagsProvider =
    StateNotifierProvider<FeatureFlagsNotifier, FeatureFlagsState>(
  (ref) => FeatureFlagsNotifier(),
);

final discoverTrendingPostsEnabledProvider = Provider<bool>(
  (ref) => ref.watch(
    featureFlagsProvider.select((s) => s.discoverTrendingPostsEnabled),
  ),
);

final discoverTrendingPostsTitleProvider = Provider<String>(
  (ref) => ref.watch(
    featureFlagsProvider.select((s) => s.discoverTrendingPostsTitle),
  ),
);

final discoverSeriesProgramsEnabledProvider = Provider<bool>(
  (ref) => ref.watch(
    featureFlagsProvider.select((s) => s.discoverSeriesProgramsEnabled),
  ),
);

final discoverProductsEnabledProvider = Provider<bool>(
  (ref) => ref.watch(
    featureFlagsProvider.select(
      (s) =>
          s.discoverProductsEnabled ||
          FeatureFlagsNotifier.isProductsQaOverrideEnabled,
    ),
  ),
);
