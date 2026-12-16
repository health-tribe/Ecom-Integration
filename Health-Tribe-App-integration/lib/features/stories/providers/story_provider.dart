import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/user_block_service.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/core/services/story_content_validator.dart';
import 'package:health_tribe_app/core/services/story_media_pipeline.dart';
import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_draft_model.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';

class StoryProvider with ChangeNotifier {
  static const String draftsBoxName = 'story_drafts_box';

  final String? accountId;
  final Future<Set<String>> Function()? _loadBlockedIds;
  final Future<Set<String>> Function()? _loadMutedIds;
  final Future<List<StoryPost>> Function({int page, int limit})? _loadFriends;
  final Future<List<StoryPost>> Function({int page, int limit})? _loadDiscover;
  final Future<List<StoryPost>> Function({int page, int limit})? _loadChallenges;
  final Future<StoryPost> Function({
    required String caption,
    required List<String> imageUrls,
    required String audience,
    String? location,
  })? _createStory;

  String? _visibilityError;
  String? get visibilityError => _visibilityError;
  Set<String> _blockedIds = {};
  Set<String> _mutedIds = {};
  final Set<String> _hiddenStoryIds = {};
  bool _isDisposed = false;

  List<StoryPost> _rawFriendsPosts = [];
  List<StoryPost> _rawDiscoverPosts = [];
  List<StoryPost> _rawChallengesPosts = [];

  List<StoryPost> _friendsPosts = [];
  List<StoryPost> _discoverPosts = [];
  List<StoryPost> _challengesPosts = [];
  List<StoryDraft> _drafts = [];
  bool _isLoading = false;
  bool _isLoadingMoreFriends = false;
  bool _isLoadingMoreDiscover = false;
  bool _isLoadingMoreChallenges = false;
  int _challengesPage = 1;
  bool _hasMoreChallenges = true;
  DateTime? _lastFetchTime;

  int _friendsPage = 1;
  int _discoverPage = 1;
  bool _hasMoreFriends = true;
  bool _hasMoreDiscover = true;

  final Set<String> _pendingLikes = {};
  final Set<String> _pendingCommentLikes = {};
  final Set<String> _pendingFires = {};
  final Set<String> _pendingDeletions = {};
  final Set<String> _deletedStoryIds = {};
  int _fetchEpoch = 0;
  int _activeCacheWrites = 0;
  Future<void>? _inFlightInit;

  @visibleForTesting
  bool get hasPendingCacheWrites => _activeCacheWrites > 0;

  static const _freshnessDuration = Duration(minutes: 2);

  StoryProvider({
    this.accountId,
    Future<Set<String>> Function()? loadBlockedIds,
    Future<Set<String>> Function()? loadMutedIds,
    Future<List<StoryPost>> Function({int page, int limit})? loadFriends,
    Future<List<StoryPost>> Function({int page, int limit})? loadDiscover,
    Future<List<StoryPost>> Function({int page, int limit})? loadChallenges,
    Future<StoryPost> Function({
      required String caption,
      required List<String> imageUrls,
      required String audience,
      String? location,
    })? createStory,
  })  : _loadBlockedIds = loadBlockedIds,
        _loadMutedIds = loadMutedIds,
        _loadFriends = loadFriends,
        _loadDiscover = loadDiscover,
        _loadChallenges = loadChallenges,
        _createStory = createStory;

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  String _boxKey(String name) =>
      accountId != null ? '${name}_$accountId' : name;

  static String hiddenStoriesKey(String accountId) =>
      'hidden_story_ids_v1_$accountId';

  List<StoryPost> get posts =>
      _dedupePosts([..._friendsPosts, ..._discoverPosts, ..._challengesPosts]);
  List<StoryPost> get friendsPosts => _friendsPosts;
  List<StoryPost> get discoverPosts => _discoverPosts;
  List<StoryPost> get challengesPosts => _challengesPosts;
  List<StoryDraft> get drafts => _drafts;
  bool _friendsLoadFailed = false;
  bool get friendsLoadFailed => _friendsLoadFailed;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMoreFriends || _isLoadingMoreDiscover;
  bool get isLoadingMoreFriends => _isLoadingMoreFriends;
  bool get isLoadingMoreDiscover => _isLoadingMoreDiscover;
  bool get hasMoreFriends => _hasMoreFriends;
  bool get hasMoreDiscover => _hasMoreDiscover;
  Set<String> get deletedStoryIds => Set.unmodifiable(_deletedStoryIds);

  /// Called by screens — skips network fetch if data is still fresh or an init is already running.
  Future<void> initIfNeeded() {
    if (_inFlightInit != null) {
      return _inFlightInit!;
    }
    if (!_friendsLoadFailed && (_friendsPosts.isNotEmpty || _discoverPosts.isNotEmpty) &&
        _lastFetchTime != null &&
        DateTime.now().difference(_lastFetchTime!) < _freshnessDuration) {
      return Future.value(); // Data is fresh, skip refetch
    }
    return init();
  }

  /// Full init: show cached data instantly, then refresh from network in parallel.
  Future<void> init() {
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
    final int epoch = ++_fetchEpoch;
    _visibilityError = null;

    // 1. Kick off all 3 remote story requests immediately in parallel with local
    // cache & moderation reads so network latency isn't stalled behind disk I/O.
    // Wrap each future immediately so errors never surface as unhandled async exceptions.
    final friendsFuture = _captureFeedFetch(
      () => _loadFriends != null
          ? _loadFriends(page: 1, limit: 30)
          : StoryService.getFriendsStories(page: 1, limit: 30),
      'friends',
    );
    final discoverFuture = _captureFeedFetch(
      () => _loadDiscover != null
          ? _loadDiscover(page: 1, limit: 30)
          : StoryService.getDiscoverStories(page: 1, limit: 30),
      'discover',
    );
    final challengesFuture = _captureFeedFetch(
      () => _loadChallenges != null
          ? _loadChallenges(page: 1, limit: 30)
          : StoryService.getChallengesStories(page: 1, limit: 30),
      'challenge',
    );

    // 2. Run hidden-stories, moderation (blocks + mutes), and all Hive cache
    // reads concurrently instead of awaiting them one by one.
    final hiddenFuture = _loadHiddenStories();
    final blockedFuture = _loadBlockedIds != null
        ? _loadBlockedIds()
        : MockUserBlockService().getBlockedUserIds();
    final mutedFuture = _loadMutedIds != null
        ? _loadMutedIds()
        : Future<Set<String>>.value(<String>{});
    final cachedFriendsFuture = _loadFeedCache(_boxKey('story_posts_friends'));
    final cachedDiscoverFuture = _loadFeedCache(_boxKey('story_posts_discover'));
    final cachedChallengesFuture =
        _loadFeedCache(_boxKey('story_posts_challenges'));
    final draftsFuture = loadDrafts();

    late final Set<String> rawBlocked;
    late final Set<String> rawMuted;
    try {
      final moderation = await Future.wait([blockedFuture, mutedFuture]);
      rawBlocked = moderation[0];
      rawMuted = moderation[1];
    } catch (e) {
      debugPrint('Error loading moderation blocks/mutes: $e');
      if (epoch == _fetchEpoch && !_isDisposed) {
        _visibilityError = e.toString();
        _rawFriendsPosts = [];
        _rawDiscoverPosts = [];
        _rawChallengesPosts = [];
        _friendsPosts = [];
        _discoverPosts = [];
        _challengesPosts = [];
        _isLoading = false;
        notifyListeners();
      }
      return;
    }

    _blockedIds = rawBlocked
        .map((id) => canonicalModerationId(id) ?? id.toLowerCase().trim())
        .toSet();
    _mutedIds = rawMuted
        .map((id) => canonicalModerationId(id) ?? id.toLowerCase().trim())
        .toSet();

    final localCaches = await Future.wait([
      hiddenFuture,
      cachedFriendsFuture,
      cachedDiscoverFuture,
      cachedChallengesFuture,
      draftsFuture,
    ]);

    if (_isDisposed || epoch != _fetchEpoch) return;

    final cachedFriends = localCaches[1] as List<StoryPost>;
    final cachedDiscover = localCaches[2] as List<StoryPost>;
    final cachedChallenges = localCaches[3] as List<StoryPost>;

    // 3. Paint cached data immediately (no spinner if cache exists).
    if (cachedFriends.isNotEmpty ||
        cachedDiscover.isNotEmpty ||
        cachedChallenges.isNotEmpty) {
      if (_friendsPosts.isEmpty) {
        _rawFriendsPosts =
            cachedFriends.where((p) => !_deletedStoryIds.contains(p.id)).toList();
        _friendsPosts = _filterList(_rawFriendsPosts);
      }
      if (_discoverPosts.isEmpty) {
        _rawDiscoverPosts = cachedDiscover
            .where((p) => !_deletedStoryIds.contains(p.id))
            .toList();
        _discoverPosts = _filterList(_rawDiscoverPosts);
      }
      if (_challengesPosts.isEmpty) {
        _rawChallengesPosts = cachedChallenges
            .where((p) => !_deletedStoryIds.contains(p.id))
            .toList();
        _challengesPosts = _filterList(_rawChallengesPosts);
      }
      _crossMapChallengePosts();
      notifyListeners();
    }

    // 4. Only show spinner if all streams were empty.
    if (_friendsPosts.isEmpty &&
        _discoverPosts.isEmpty &&
        _challengesPosts.isEmpty) {
      _isLoading = true;
      notifyListeners();
    }

    // 5. Reset pagination counters.
    _friendsPage = 1;
    _discoverPage = 1;
    _challengesPage = 1;
    _hasMoreChallenges = false;
    _hasMoreFriends = true;
    _hasMoreDiscover = true;

    // 6. Decouple the 3 story feeds so each updates UI & cache as soon as it arrives.
    var anyFeedSucceeded = false;
    final sliceTasks = <Future<void>>[
      friendsFuture.then((items) async {
        if (_isDisposed || epoch != _fetchEpoch) return;
        _friendsLoadFailed = items == null;
        if (items == null) {
          notifyListeners();
          return;
        }
        anyFeedSucceeded = true;
        _rawFriendsPosts = _dedupePosts(
          items.where((p) => !_deletedStoryIds.contains(p.id)).toList(),
        );
        _friendsPosts = _filterList(_rawFriendsPosts);
        _hasMoreFriends = items.length >= 30;
        _isLoading = false;
        notifyListeners();
        await _saveFeedCache(_boxKey('story_posts_friends'), _friendsPosts);
      }),
      discoverFuture.then((items) async {
        if (items == null || _isDisposed || epoch != _fetchEpoch) return;
        anyFeedSucceeded = true;
        _rawDiscoverPosts = _dedupePosts(
          items.where((p) => !_deletedStoryIds.contains(p.id)).toList(),
        );
        _discoverPosts = _filterList(_rawDiscoverPosts);
        _hasMoreDiscover = items.length >= 30;
        _isLoading = false;
        notifyListeners();
        await _saveFeedCache(_boxKey('story_posts_discover'), _discoverPosts);
      }),
      challengesFuture.then((items) async {
        if (items == null || _isDisposed || epoch != _fetchEpoch) return;
        anyFeedSucceeded = true;
        _hasMoreChallenges = items.length >= 30;
        _rawChallengesPosts = _dedupePosts(
          items.where((p) => !_deletedStoryIds.contains(p.id)).toList(),
        );
        _challengesPosts = _filterList(_rawChallengesPosts);
        _isLoading = false;
        notifyListeners();
        await _saveFeedCache(
          _boxKey('story_posts_challenges'),
          _challengesPosts,
        );
      }),
    ];

    try {
      await Future.wait(sliceTasks);
      if (_isDisposed || epoch != _fetchEpoch) return;

      if (anyFeedSucceeded) {
        _crossMapChallengePosts();
        _lastFetchTime = DateTime.now();
        await Future.wait([
          _saveFeedCache(_boxKey('story_posts_friends'), _friendsPosts),
          _saveFeedCache(_boxKey('story_posts_discover'), _discoverPosts),
          _saveFeedCache(_boxKey('story_posts_challenges'), _challengesPosts),
        ]);
      } else if (_friendsPosts.isEmpty && _discoverPosts.isEmpty) {
        _rawFriendsPosts = cachedFriends
            .where((p) => !_deletedStoryIds.contains(p.id))
            .toList();
        _rawDiscoverPosts = cachedDiscover
            .where((p) => !_deletedStoryIds.contains(p.id))
            .toList();
        _rawChallengesPosts = cachedChallenges
            .where((p) => !_deletedStoryIds.contains(p.id))
            .toList();
        _friendsPosts = _filterList(_rawFriendsPosts);
        _discoverPosts = _filterList(_rawDiscoverPosts);
        _challengesPosts = _filterList(_rawChallengesPosts);
        _crossMapChallengePosts();
      }
    } finally {
      if (epoch == _fetchEpoch && !_isDisposed) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<List<StoryPost>?> _captureFeedFetch(
    Future<List<StoryPost>> Function() loader,
    String label,
  ) async {
    try {
      return await loader();
    } catch (e) {
      debugPrint('Error loading remote $label stories: $e');
      return null;
    }
  }

  Future<void> _loadHiddenStories() async {
    if (accountId == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final hidden = prefs.getStringList(hiddenStoriesKey(accountId!)) ?? [];
      _hiddenStoryIds.addAll(hidden);
      final box = await HiveService.instance.getBox(_boxKey('story_hidden'));
      _hiddenStoryIds.addAll(box.keys.map((k) => k.toString()));
    } catch (e) {
      debugPrint('Error loading hidden stories: $e');
    }
  }

  /// Ensures stories associated with challenges are properly mapped and synchronized
  /// across Challenges, Feed (Discover), and Friends as requested.
  void _crossMapChallengePosts() {
    // 1. Stories from challenges feed that are discoverable should be mapped into Feed & Friends
    for (final post in _challengesPosts) {
      if (post.audience != 'friends') {
        if (!_discoverPosts.any((p) => p.id == post.id)) {
          _discoverPosts.add(post);
        }
        if (!_friendsPosts.any((p) => p.id == post.id)) {
          _friendsPosts.add(post);
        }
        if (!_rawDiscoverPosts.any((p) => p.id == post.id)) {
          _rawDiscoverPosts.add(post);
        }
        if (!_rawFriendsPosts.any((p) => p.id == post.id)) {
          _rawFriendsPosts.add(post);
        }
      }
    }

    // 2. Stories in discover or friends that are tagged with a challenge should be in challengesPosts
    for (final post in [..._discoverPosts, ..._friendsPosts]) {
      final hasChallenge = (post.challengeTitle != null && post.challengeTitle!.trim().isNotEmpty) ||
          (post.challengeId != null && post.challengeId!.trim().isNotEmpty);
      if (hasChallenge) {
        if (!_challengesPosts.any((p) => p.id == post.id)) {
          _challengesPosts.add(post);
        }
        if (!_rawChallengesPosts.any((p) => p.id == post.id)) {
          _rawChallengesPosts.add(post);
        }
      }
    }

    _discoverPosts = _dedupePosts(_discoverPosts);
    _friendsPosts = _dedupePosts(_friendsPosts);
    _challengesPosts = _dedupePosts(_challengesPosts);
    _rawDiscoverPosts = _dedupePosts(_rawDiscoverPosts);
    _rawFriendsPosts = _dedupePosts(_rawFriendsPosts);
    _rawChallengesPosts = _dedupePosts(_rawChallengesPosts);
  }

  /// Returns all non-expired, non-hidden stories for a specific user, strictly newest first.
  List<StoryPost> storiesForUser(
    String userId, {
    String? fallbackAuthorName,
    List<StoryPost> profilePosts = const [],
  }) {
    final targetId = userId.trim();
    final targetName = fallbackAuthorName?.trim().toLowerCase() ?? '';

    final userPosts = posts.where((p) {
      if (targetId.isNotEmpty && p.userId == targetId) return true;
      if (targetId.isEmpty &&
          targetName.isNotEmpty &&
          p.authorName.trim().toLowerCase() == targetName) {
        return true;
      }
      return false;
    }).toList();

    return _dedupePosts([...userPosts, ..._filterList(profilePosts)]);
  }

  /// Load more stories for the Friends feed (Pagination)
  Future<void> loadMoreFriendsPosts() async {
    if (_isLoadingMoreFriends || !_hasMoreFriends) return;
    _isLoadingMoreFriends = true;
    notifyListeners();

    try {
      final nextPage = _friendsPage + 1;
      final newItems = await (_loadFriends != null
          ? _loadFriends(page: nextPage, limit: 30)
          : StoryService.getFriendsStories(
              page: nextPage,
              limit: 30,
            ));
      if (_isDisposed) return;
      if (newItems.isEmpty) {
        _hasMoreFriends = false;
      } else {
        _friendsPage = nextPage;
        final existingIds = _rawFriendsPosts.map((p) => p.id).toSet();
        final uniqueNew = newItems
            .where((p) => !existingIds.contains(p.id) && !_deletedStoryIds.contains(p.id))
            .toList();

        _rawFriendsPosts = _dedupePosts([..._rawFriendsPosts, ...uniqueNew]);
        _friendsPosts = _dedupePosts(_filterList(_rawFriendsPosts));
        _crossMapChallengePosts();

        if (newItems.length < 30) _hasMoreFriends = false;
        await _saveFeedCache(_boxKey('story_posts_friends'), _friendsPosts);
      }
    } catch (e) {
      debugPrint('Error loading more friends stories: $e');
    } finally {
      if (!_isDisposed) {
        _isLoadingMoreFriends = false;
        notifyListeners();
      }
    }
  }


  Future<void> loadMoreChallengePosts() async {
    if (_isLoadingMoreChallenges || !_hasMoreChallenges || _isLoading) return;
    _isLoadingMoreChallenges = true;
    final epoch = _fetchEpoch;
    notifyListeners();
    try {
      final page = _challengesPage + 1;
      final items = await (_loadChallenges?.call(page: page, limit: 30) ??
          StoryService.getChallengesStories(page: page, limit: 30));
      if (_isDisposed || epoch != _fetchEpoch) return;
      _challengesPage = page;
      _hasMoreChallenges = items.length >= 30;
      _rawChallengesPosts = _dedupePosts([
        ..._rawChallengesPosts,
        ...items.where((post) => !_deletedStoryIds.contains(post.id)),
      ]);
      _challengesPosts = _filterList(_rawChallengesPosts);
      _crossMapChallengePosts();
      await _saveAllCaches();
    } catch (error) {
      debugPrint('Error loading more challenge stories: $error');
    } finally {
      _isLoadingMoreChallenges = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Load more stories for the Discover / Feed stream (Pagination)
  Future<void> loadMoreDiscoverPosts() async {
    if (_isLoadingMoreDiscover || !_hasMoreDiscover) return;
    _isLoadingMoreDiscover = true;
    notifyListeners();

    try {
      final nextPage = _discoverPage + 1;
      final newItems = await (_loadDiscover != null
          ? _loadDiscover(page: nextPage, limit: 30)
          : StoryService.getDiscoverStories(
              page: nextPage,
              limit: 30,
            ));
      if (_isDisposed) return;
      if (newItems.isEmpty) {
        _hasMoreDiscover = false;
      } else {
        _discoverPage = nextPage;
        final existingIds = _rawDiscoverPosts.map((p) => p.id).toSet();
        final uniqueNew = newItems
            .where((p) => !existingIds.contains(p.id) && !_deletedStoryIds.contains(p.id))
            .toList();

        _rawDiscoverPosts = _dedupePosts([..._rawDiscoverPosts, ...uniqueNew]);
        _discoverPosts = _dedupePosts(_filterList(_rawDiscoverPosts));
        _crossMapChallengePosts();

        if (newItems.length < 30) _hasMoreDiscover = false;
        await _saveFeedCache(_boxKey('story_posts_discover'), _discoverPosts);
      }
    } catch (e) {
      debugPrint('Error loading more discover stories: $e');
    } finally {
      if (!_isDisposed) {
        _isLoadingMoreDiscover = false;
        notifyListeners();
      }
    }
  }

  Future<StoryPost> addPost(
    String caption,
    List<String> imageUrls,
    String audience, {
    String? location,
    String? idempotencyKey,
    String? challengeId,
    String? challengeTitle,
    bool? mapToChallenges,
    bool? mapToFeed,
    bool? mapToFriends,
  }) async {
    final sanitizedAudience = StoryContentValidator.sanitizeAudience(audience);
    final StoryPost newPost;
    if (_createStory != null) {
      newPost = await _createStory(
        caption: caption,
        imageUrls: imageUrls,
        audience: sanitizedAudience,
        location: location,
      );
    } else {
      newPost = await StoryService.createStory(
        caption: caption,
        imageUrls: imageUrls,
        audience: sanitizedAudience,
        location: location,
        idempotencyKey: idempotencyKey,
        challengeId: challengeId,
        challengeTitle: challengeTitle,
      );
    }

    insertPublishedPost(
      newPost,
      sanitizedAudience,
      mapToChallenges: mapToChallenges,
      mapToFeed: mapToFeed,
      mapToFriends: mapToFriends,
    );
    return newPost;
  }

  /// Directly inserts an already-confirmed published story into in-memory and local cache feeds
  /// (e.g. after recovering from an ambiguous network timeout).
  /// Maps challenge stories across Challenges, Feed, and Friends according to user request.
  void insertPublishedPost(
    StoryPost newPost,
    String audience, {
    bool? mapToChallenges,
    bool? mapToFeed,
    bool? mapToFriends,
  }) {
    if (_filterList([newPost]).isEmpty) {
      return;
    }

    final cleanAudience = StoryContentValidator.sanitizeAudience(audience);
    final isChallenge = (newPost.challengeTitle != null && newPost.challengeTitle!.trim().isNotEmpty) ||
        (newPost.challengeId != null && newPost.challengeId!.trim().isNotEmpty);

    // If destination flags are explicitly given, respect them.
    // Otherwise, for challenge posts:
    // - If audience is 'discover', map to Challenges, Feed, and Friends as per user request!
    // - If audience is 'friends', map to Challenges and Friends.
    // For regular stories:
    // - If audience is 'friends', map to Friends.
    // - If audience is 'discover', map to Feed and Friends.
    final bool shouldMapChallenges = mapToChallenges ?? isChallenge;
    final bool shouldMapFeed = mapToFeed ?? (cleanAudience != 'friends');
    final bool shouldMapFriends = mapToFriends ?? (cleanAudience == 'friends' || isChallenge);

    if (shouldMapFriends) {
      _rawFriendsPosts.insert(0, newPost);
      _rawFriendsPosts = _dedupePosts(_rawFriendsPosts);
      _friendsPosts.insert(0, newPost);
      _friendsPosts = _dedupePosts(_friendsPosts);
      _saveFeedCache(_boxKey('story_posts_friends'), _friendsPosts).catchError((e) {
        debugPrint('Warning: unable to save friends feed cache: $e');
      });
    }

    if (shouldMapFeed) {
      _rawDiscoverPosts.insert(0, newPost);
      _rawDiscoverPosts = _dedupePosts(_rawDiscoverPosts);
      _discoverPosts.insert(0, newPost);
      _discoverPosts = _dedupePosts(_discoverPosts);
      _saveFeedCache(_boxKey('story_posts_discover'), _discoverPosts).catchError((e) {
        debugPrint('Warning: unable to save discover feed cache: $e');
      });
    }

    if (shouldMapChallenges) {
      _rawChallengesPosts.insert(0, newPost);
      _rawChallengesPosts = _dedupePosts(_rawChallengesPosts);
      _challengesPosts.insert(0, newPost);
      _challengesPosts = _dedupePosts(_challengesPosts);
      _saveFeedCache(_boxKey('story_posts_challenges'), _challengesPosts).catchError((e) {
        debugPrint('Warning: unable to save challenges feed cache: $e');
      });
    }

    notifyListeners();
  }

  Future<void> updatePostCaption(String postId, String newCaption) async {
    final originalPost = posts.where((p) => p.id == postId).firstOrNull;
    final previousCaption = originalPost?.caption ?? '';

    _updatePostInLists(postId, (p) => p.copyWith(caption: newCaption));
    notifyListeners();

    try {
      await StoryService.updateStory(postId, caption: newCaption);
      await _saveAllCaches();
    } catch (e) {
      debugPrint('Warning: Server story caption sync failed: $e');
      // Rollback to previous caption on failure
      _updatePostInLists(postId, (p) => p.copyWith(caption: previousCaption));
      notifyListeners();
      await _saveAllCaches();
      rethrow;
    }
  }

  Future<bool> toggleLike(String postId) async {
    if (_pendingLikes.contains(postId)) {
      debugPrint('StoryProvider: toggleLike ignored for $postId (action in-flight)');
      return false;
    }

    StoryPost? currentPost;
    for (final p in posts) {
      if (p.id == postId) {
        currentPost = p;
        break;
      }
    }
    if (currentPost == null) return false;

    _pendingLikes.add(postId);
    final previousLiked = currentPost.isLiked;
    final previousCount = currentPost.likesCount;

    final optimisticLiked = !previousLiked;
    final optimisticCount = previousCount + (optimisticLiked ? 1 : -1);

    // 1. Optimistic Update (Selective update preserving comments/other fields)
    _updatePostInLists(
      postId,
      (p) => p.copyWith(
        isLiked: optimisticLiked,
        likesCount: optimisticCount >= 0 ? optimisticCount : 0,
      ),
    );
    notifyListeners();

    try {
      // 2. Perform background network sync
      final remote = await StoryService.toggleLike(postId);

      // 3. Confirm with actual server count
      _updatePostInLists(
        postId,
        (p) => p.copyWith(isLiked: remote.isActive, likesCount: remote.count),
      );
      notifyListeners();
      await _saveAllCaches();
      return true;
    } catch (e) {
      debugPrint('Error updating post like, rolling back state: $e');
      // 4. Selective rollback without overwriting concurrent fields
      _updatePostInLists(
        postId,
        (p) => p.copyWith(
          isLiked: previousLiked,
          likesCount: previousCount,
        ),
      );
      notifyListeners();
      return false;
    } finally {
      _pendingLikes.remove(postId);
    }
  }

  Future<bool> toggleFire(String postId) async {
    if (_pendingFires.contains(postId)) {
      debugPrint('StoryProvider: toggleFire ignored for $postId (action in-flight)');
      return false;
    }

    StoryPost? currentPost;
    for (final p in posts) {
      if (p.id == postId) {
        currentPost = p;
        break;
      }
    }
    if (currentPost == null) return false;

    _pendingFires.add(postId);
    final previousFired = currentPost.isFired;
    final previousCount = currentPost.fireCount;

    final optimisticFired = !previousFired;
    final optimisticCount = previousCount + (optimisticFired ? 1 : -1);

    // 1. Optimistic Update (Instant UI state change)
    _updatePostInLists(
      postId,
      (p) => p.copyWith(
        isFired: optimisticFired,
        fireCount: optimisticCount >= 0 ? optimisticCount : 0,
      ),
    );
    notifyListeners();

    try {
      final remote = await StoryService.toggleFire(postId);
      _updatePostInLists(
        postId,
        (p) => p.copyWith(isFired: remote.isActive, fireCount: remote.count),
      );
      notifyListeners();
      await _saveAllCaches();
      return true;
    } catch (e) {
      debugPrint('Error updating post fire, rolling back state: $e');
      // 4. Selective rollback
      _updatePostInLists(
        postId,
        (p) => p.copyWith(
          isFired: previousFired,
          fireCount: previousCount,
        ),
      );
      notifyListeners();
      return false;
    } finally {
      _pendingFires.remove(postId);
    }
  }

  Future<void> addComment(
    String postId,
    String text, {
    String? authorName,
    String? authorAvatar,
    String? userId,
  }) async {
    final cleanText = text.trim();
    if (cleanText.isEmpty) return;

    final tempId = 'temp_${DateTime.now().millisecondsSinceEpoch}';
    final optimisticComment = StoryComment(
      id: tempId,
      userId: userId,
      authorName: authorName ?? 'You',
      authorAvatar: authorAvatar,
      text: cleanText,
      createdAt: DateTime.now(),
      likesCount: 0,
      isLiked: false,
    );

    // 1. Instant Optimistic Append (< 1ms)
    _updatePostInLists(
      postId,
      (p) => p.copyWith(comments: [...p.comments, optimisticComment]),
    );
    notifyListeners();

    try {
      // 2. Background network save
      final serverComment = await StoryService.addComment(postId, cleanText);
      _updatePostInLists(postId, (p) {
        final updated = p.comments
            .map((c) => c.id == tempId ? serverComment : c)
            .toList();
        return p.copyWith(comments: updated);
      });
      notifyListeners();
      await _saveAllCaches();
    } catch (e) {
      debugPrint('Error saving comment, removing optimistic comment: $e');
      // Rollback on network failure
      _updatePostInLists(
        postId,
        (p) => p.copyWith(
          comments: p.comments.where((c) => c.id != tempId).toList(),
        ),
      );
      notifyListeners();
      rethrow;
    }
  }

  Future<void> toggleCommentLike(String postId, String commentId) async {
    final post = posts.where((post) => post.id == postId).firstOrNull;
    final comment = post?.comments.where((item) => item.id == commentId).firstOrNull;
    if (comment == null || !_pendingCommentLikes.add(commentId)) return;

    try {
      final reaction = await StoryService.setCommentLike(
        postId, commentId, !comment.isLiked,
      );
      if (_isDisposed) return;
      _updatePostInLists(postId, (post) => post.copyWith(
        comments: [
          for (final item in post.comments)
            if (item.id == commentId)
              item.copyWith(isLiked: reaction.isActive, likesCount: reaction.count)
            else
              item,
        ],
      ));
      notifyListeners();
      await _saveAllCaches();
    } finally {
      _pendingCommentLikes.remove(commentId);
    }
  }

  Future<bool> deletePost(String postId) async {
    if (_pendingDeletions.contains(postId)) {
      debugPrint('StoryProvider: deletePost ignored for $postId (action in-flight)');
      return false;
    }

    _pendingDeletions.add(postId);
    try {
      await StoryService.deleteStory(postId);
      _deletedStoryIds.add(postId);
      _rawFriendsPosts.removeWhere((p) => p.id == postId);
      _rawDiscoverPosts.removeWhere((p) => p.id == postId);
      _rawChallengesPosts.removeWhere((p) => p.id == postId);
      _friendsPosts.removeWhere((p) => p.id == postId);
      _discoverPosts.removeWhere((p) => p.id == postId);
      _challengesPosts.removeWhere((p) => p.id == postId);
      notifyListeners();
      await _saveAllCaches();
      return true;
    } catch (e) {
      debugPrint('Error deleting post on server: $e');
      rethrow;
    } finally {
      _pendingDeletions.remove(postId);
    }
  }

  Future<void> hideStory(String storyId) async {
    if (accountId == null) {
      throw StateError('Cannot hide a story without an active account');
    }
    _hiddenStoryIds.add(storyId);
    _rawFriendsPosts.removeWhere((p) => p.id == storyId);
    _rawDiscoverPosts.removeWhere((p) => p.id == storyId);
    _rawChallengesPosts.removeWhere((p) => p.id == storyId);
    _friendsPosts.removeWhere((p) => p.id == storyId);
    _discoverPosts.removeWhere((p) => p.id == storyId);
    _challengesPosts.removeWhere((p) => p.id == storyId);
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(hiddenStoriesKey(accountId!)) ?? [];
      if (!list.contains(storyId)) {
        await prefs.setStringList(hiddenStoriesKey(accountId!), [...list, storyId]);
      }
      final box = await HiveService.instance.getBox(_boxKey('story_hidden'));
      await box.put(storyId, DateTime.now().toIso8601String());
    } catch (e) {
      debugPrint('Error saving hidden story: $e');
    }
    notifyListeners();
    await _saveAllCaches();
  }

  void updateBlockedIds(Set<String> ids) {
    _blockedIds = ids
        .map((id) => canonicalModerationId(id) ?? id.toLowerCase().trim())
        .toSet();
    _friendsPosts = _filterList(_rawFriendsPosts);
    _discoverPosts = _filterList(_rawDiscoverPosts);
    _challengesPosts = _filterList(_rawChallengesPosts);
    notifyListeners();
    _saveAllCaches();
  }

  void updateMutedIds(Set<String> ids) {
    _mutedIds = ids
        .map((id) => canonicalModerationId(id) ?? id.toLowerCase().trim())
        .toSet();
    _friendsPosts = _filterList(_rawFriendsPosts);
    _discoverPosts = _filterList(_rawDiscoverPosts);
    _challengesPosts = _filterList(_rawChallengesPosts);
    notifyListeners();
    _saveAllCaches();
  }

  Future<bool> toggleComments(String postId) async {
    StoryPost? originalPost;
    for (final p in posts) {
      if (p.id == postId) {
        originalPost = p;
        break;
      }
    }
    if (originalPost == null) return false;

    final optimisticState = !originalPost.isCommentsDisabled;

    // 1. Optimistic Update
    _updatePostInLists(
      postId,
      (p) => p.copyWith(isCommentsDisabled: optimisticState),
    );
    notifyListeners();

    try {
      final confirmedState = await StoryService.toggleComments(postId);
      _updatePostInLists(
        postId,
        (p) => p.copyWith(isCommentsDisabled: confirmedState),
      );
      notifyListeners();
      await _saveAllCaches();
      return confirmedState;
    } catch (e) {
      debugPrint('Error toggling comments, rolling back state: $e');
      _updatePostInLists(postId, (_) => originalPost!);
      notifyListeners();
      rethrow;
    }
  }

  Future<bool> toggleHideLikes(String postId) async {
    StoryPost? originalPost;
    for (final p in posts) {
      if (p.id == postId) {
        originalPost = p;
        break;
      }
    }
    if (originalPost == null) return false;

    final optimisticState = !originalPost.isLikesHidden;

    // 1. Optimistic Update
    _updatePostInLists(
      postId,
      (p) => p.copyWith(isLikesHidden: optimisticState),
    );
    notifyListeners();

    try {
      final confirmedState = await StoryService.toggleHideLikes(postId);
      _updatePostInLists(
        postId,
        (p) => p.copyWith(isLikesHidden: confirmedState),
      );
      notifyListeners();
      await _saveAllCaches();
      return confirmedState;
    } catch (e) {
      debugPrint('Error toggling hide likes, rolling back state: $e');
      _updatePostInLists(postId, (_) => originalPost!);
      notifyListeners();
      rethrow;
    }
  }

  void _updatePostInLists(
    String postId,
    StoryPost Function(StoryPost) updater,
  ) {
    _rawFriendsPosts = _rawFriendsPosts
        .map((p) => p.id == postId ? updater(p) : p)
        .toList();
    _rawDiscoverPosts = _rawDiscoverPosts
        .map((p) => p.id == postId ? updater(p) : p)
        .toList();
    _rawChallengesPosts = _rawChallengesPosts
        .map((p) => p.id == postId ? updater(p) : p)
        .toList();
    _friendsPosts = _friendsPosts
        .map((p) => p.id == postId ? updater(p) : p)
        .toList();
    _discoverPosts = _discoverPosts
        .map((p) => p.id == postId ? updater(p) : p)
        .toList();
    _challengesPosts = _challengesPosts
        .map((p) => p.id == postId ? updater(p) : p)
        .toList();
  }

  /// Immediately hides all content authored by [userId] from in-memory feed lists,
  /// strips their comments from all posts, saves updated caches to Hive, and notifies listeners.
  Future<void> hideBlockedUserContent(String userId) async {
    final cleanUserId = userId.trim();
    if (cleanUserId.isEmpty) return;
    final canon = canonicalModerationId(cleanUserId);
    if (canon == null) return;

    _blockedIds.add(canon);
    _friendsPosts = _filterList(_rawFriendsPosts);
    _discoverPosts = _filterList(_rawDiscoverPosts);
    _challengesPosts = _filterList(_rawChallengesPosts);

    notifyListeners();
    await _saveAllCaches();
  }

  List<StoryPost> _filterList(List<StoryPost> posts) {
    final result = <StoryPost>[];
    for (final p in posts) {
      if (p.isExpired) continue;
      if (_hiddenStoryIds.contains(p.id)) continue;
      if (_deletedStoryIds.contains(p.id)) continue;
      final canonAuthor = canonicalModerationId(p.userId);
      if (canonAuthor != null) {
        if (_blockedIds.contains(canonAuthor) || _mutedIds.contains(canonAuthor)) {
          continue;
        }
      }

      final filteredComments = p.comments.where((c) {
        final canonCommenter = canonicalModerationId(c.userId);
        if (canonCommenter != null && _blockedIds.contains(canonCommenter)) {
          return false;
        }
        return true;
      }).toList();

      result.add(p.copyWith(comments: filteredComments));
    }
    return result;
  }

  List<StoryPost> _dedupePosts(List<StoryPost> posts) {
    final seen = <String>{};
    final deduped = <StoryPost>[];
    for (final post in posts) {
      if (post.id.isEmpty || seen.contains(post.id) || _deletedStoryIds.contains(post.id)) {
        continue;
      }
      seen.add(post.id);
      deduped.add(post);
    }
    deduped.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.id.compareTo(a.id);
    });
    return deduped;
  }

  Future<List<StoryPost>> _loadFeedCache(String boxName) async {
    if (_isDisposed || accountId == null || accountId!.trim().isEmpty) {
      return [];
    }
    try {
      final box = await HiveService.instance.getBox(boxName);
      if (_isDisposed || !box.isOpen) return [];
      final loadedPosts = <StoryPost>[];
      for (final key in box.keys) {
        final rawData = box.get(key);
        if (rawData == null) continue;
        try {
          final map = Map<String, dynamic>.from(rawData as Map);
          loadedPosts.add(StoryPost.fromJson(map));
        } catch (e) {
          debugPrint('Error decoding cached story post $key from $boxName: $e');
        }
      }
      return _dedupePosts(loadedPosts);
    } catch (e) {
      debugPrint('Error loading story feed cache $boxName: $e');
      return [];
    }
  }

  Future<void> _saveFeedCache(String boxName, List<StoryPost> posts) async {
    if (_isDisposed || accountId == null || accountId!.trim().isEmpty) return;
    _activeCacheWrites++;
    try {
      final box = await HiveService.instance.getBox(boxName);
      if (_isDisposed || !box.isOpen) return;
      await box.clear();
      for (final post in posts) {
        if (_isDisposed || !box.isOpen) return;
        await box.put(post.id, post.toJson());
      }
    } catch (e) {
      debugPrint('Error saving story feed cache $boxName: $e');
    } finally {
      _activeCacheWrites--;
    }
  }

  Future<void> loadDrafts() async {
    try {
      final box = await HiveService.instance.getBox(draftsBoxName);
      final loaded = <StoryDraft>[];
      final recoveredDrafts = <StoryDraft>[];

      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw == null) continue;
        try {
          if (raw is Map) {
            var draft = StoryDraft.fromMap(raw);

            // Startup Interruption Recovery:
            // If the app terminated/crashed while draft was uploading, safely recover it to 'failed_upload'
            if (draft.status == 'uploading') {
              draft = draft.copyWith(
                status: 'failed_upload',
                uploadError: draft.uploadError ?? 'Upload was interrupted by app restart',
                updatedAt: DateTime.now(),
              );
              recoveredDrafts.add(draft);
            }

            loaded.add(draft);
          }
        } catch (e) {
          debugPrint('Error parsing draft $key: $e');
        }
      }

      // Persist any recovered interrupted drafts back to Hive
      for (final recovered in recoveredDrafts) {
        await box.put(recovered.id, recovered.toMap());
      }

      loaded.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _drafts = loaded;
      notifyListeners();
    } catch (e) {
      debugPrint('Error loading story drafts: $e');
    }
  }

  Future<void> saveDraft(StoryDraft draft) async {
    try {
      final box = await HiveService.instance.getBox(draftsBoxName);
      await box.put(draft.id, draft.toMap());
      final index = _drafts.indexWhere((d) => d.id == draft.id);
      if (index >= 0) {
        _drafts[index] = draft;
      } else {
        _drafts.insert(0, draft);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Error saving story draft: $e');
      rethrow;
    }
  }

  Future<void> deleteDraft(
    String draftId, {
    bool cleanupUploadedMedia = false,
  }) async {
    try {
      final box = await HiveService.instance.getBox(draftsBoxName);
      final raw = box.get(draftId);
      StoryDraft? targetDraft;

      if (raw is Map) {
        targetDraft = StoryDraft.fromMap(raw);
        if (cleanupUploadedMedia) {
          for (final url in targetDraft.uploadedMediaUrls) {
            StoryService.deleteUploadedMedia(url);
          }
        }
      }

      await box.delete(draftId);
      _drafts.removeWhere((d) => d.id == draftId);
      notifyListeners();

      // Safe local durable file cleanup: ensure no other remaining draft references these files
      if (targetDraft != null) {
        final remainingReferences = <String>{};
        for (final d in _drafts) {
          remainingReferences.addAll(d.originalMediaPaths);
          remainingReferences.addAll(d.renderedMediaByIndex.values);
          if (d.renderedMediaPath != null) {
            remainingReferences.add(d.renderedMediaPath!);
          }
        }

        final pathsToClean = [
          ...targetDraft.originalMediaPaths,
          ...targetDraft.renderedMediaByIndex.values,
          if (targetDraft.renderedMediaPath != null) targetDraft.renderedMediaPath!,
        ];

        await StoryMediaPipeline.cleanupDurableFiles(
          pathsToClean: pathsToClean,
          activeReferences: remainingReferences,
        );
      }
    } catch (e) {
      debugPrint('Error deleting story draft: $e');
    }
  }

  Future<void> cleanExpiredDrafts() async {
    try {
      final box = await HiveService.instance.getBox(draftsBoxName);
      final now = DateTime.now();
      final expiredDrafts = <StoryDraft>[];
      final keysToDelete = <dynamic>[];

      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw is Map) {
          final draft = StoryDraft.fromMap(raw);
          // Protect drafts that are actively uploading
          if (draft.status == 'uploading') continue;

          // Drafts older than 7 days can be pruned
          if (now.difference(draft.updatedAt).inDays > 7) {
            keysToDelete.add(key);
            expiredDrafts.add(draft);
          }
        }
      }

      for (final key in keysToDelete) {
        await box.delete(key);
      }

      _drafts.removeWhere((d) => keysToDelete.contains(d.id));
      notifyListeners();

      // Clean up local media files of expired drafts if not referenced by active drafts
      final remainingReferences = <String>{};
      for (final d in _drafts) {
        remainingReferences.addAll(d.originalMediaPaths);
        remainingReferences.addAll(d.renderedMediaByIndex.values);
        if (d.renderedMediaPath != null) {
          remainingReferences.add(d.renderedMediaPath!);
        }
      }

      for (final exp in expiredDrafts) {
        final pathsToClean = [
          ...exp.originalMediaPaths,
          ...exp.renderedMediaByIndex.values,
          if (exp.renderedMediaPath != null) exp.renderedMediaPath!,
        ];
        await StoryMediaPipeline.cleanupDurableFiles(
          pathsToClean: pathsToClean,
          activeReferences: remainingReferences,
        );
      }
    } catch (e) {
      debugPrint('Error cleaning expired story drafts: $e');
    }
  }

  Future<void> _saveAllCaches() async {
    if (_isDisposed) return;
    await Future.wait([
      _saveFeedCache(_boxKey('story_posts_friends'), _friendsPosts),
      _saveFeedCache(_boxKey('story_posts_discover'), _discoverPosts),
      _saveFeedCache(_boxKey('story_posts_challenges'), _challengesPosts),
    ]);
  }
}
