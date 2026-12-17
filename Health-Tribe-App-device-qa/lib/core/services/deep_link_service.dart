import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/core/services/story_service.dart';
import 'package:health_tribe_app/features/challenges/domain/models/discover_challenge_model.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_finished_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/ongoing_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/services/official_challenges_service.dart';
import 'package:health_tribe_app/features/discover/presentation/screens/discover_page.dart';
import 'package:health_tribe_app/features/stories/domain/models/story_post.dart';
import 'package:health_tribe_app/features/community/presentation/screens/mybuddy/friends_share_page.dart';
import 'package:health_tribe_app/features/profile/user_profile_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/story_viewer_page.dart';
import 'package:health_tribe_app/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Service responsible for receiving and routing deep links (App Links & Universal Links).
class DeepLinkService {
  DeepLinkService._();
  static final DeepLinkService instance = DeepLinkService._();

  late final AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSub;
  String? _lastHandledUri;
  DateTime? _lastHandledTime;

  /// Initialize deep linking listeners
  Future<void> init() async {
    _appLinks = AppLinks();

    // 1. Check if the app was opened via a link from terminated state (cold start)
    try {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        _scheduleHandling(initialUri, isColdStart: true);
      }
    } catch (e) {
      debugPrint('[DeepLinkService] Error getting initial link: $e');
    }

    // 2. Listen for links while the app is in memory/background (warm start)
    _linkSub = _appLinks.uriLinkStream.listen(
      (Uri uri) {
        _scheduleHandling(uri, isColdStart: false);
      },
      onError: (err) {
        debugPrint('[DeepLinkService] Stream error: $err');
      },
    );
  }

  void dispose() {
    _linkSub?.cancel();
  }

  void _scheduleHandling(Uri uri, {required bool isColdStart}) {
    // Avoid double handling identical URLs within 2 seconds
    final now = DateTime.now();
    if (_lastHandledUri == uri.toString() &&
        _lastHandledTime != null &&
        now.difference(_lastHandledTime!) < const Duration(seconds: 2)) {
      return;
    }
    _lastHandledUri = uri.toString();
    _lastHandledTime = now;

    // On cold start, wait for Flutter UI and MaterialApp navigatorKey to be fully ready
    final delay = isColdStart
        ? const Duration(milliseconds: 1200)
        : const Duration(milliseconds: 100);
    Future.delayed(delay, () => handleUri(uri));
  }

  /// Public method to handle a parsed URI
  Future<void> handleUri(Uri uri) async {
    debugPrint('[DeepLinkService] Handling link: $uri');

    // Extract path segments (handles both https://healthtribe.app/path and healthtribe://path)
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty &&
        (uri.host.isEmpty || uri.host == 'healthtribe.app')) {
      return;
    }

    // If scheme is custom, host might be the first segment (e.g. healthtribe://stories/123)
    final first = (segments.isNotEmpty
        ? segments.first.toLowerCase()
        : uri.host.toLowerCase());
    final second = segments.length > 1
        ? segments[1]
        : (segments.isNotEmpty &&
                  uri.host.isNotEmpty &&
                  uri.host != 'healthtribe.app'
              ? segments.first
              : null);

    // Wait until navigator is mounted
    var retries = 0;
    while (navigatorKey.currentState == null && retries < 15) {
      await Future.delayed(const Duration(milliseconds: 200));
      retries++;
    }

    final nav = navigatorKey.currentState;
    if (nav == null) {
      debugPrint('[DeepLinkService] Navigator state not available.');
      return;
    }

    try {
      if (first == 'stories' ||
          first == 'story' ||
          first == 'post' ||
          first == 'posts') {
        if (second != null && second.isNotEmpty) {
          await _routeToStory(nav, second);
        }
      } else if (first == 'challenges' || first == 'challenge') {
        if (second != null && second.isNotEmpty) {
          await _routeToChallenge(nav, second);
        } else {
          nav.push(
            MaterialPageRoute(
              builder: (_) => const DiscoverPage(showBackButton: true),
            ),
          );
        }
      } else if (first == 'user' || first == 'profile') {
        if (second != null && second.isNotEmpty) {
          final username = second.replaceAll('_', ' ');
          nav.push(
            MaterialPageRoute(
              builder: (_) => UserProfilePage(userId: '', userName: username),
            ),
          );
        }
      } else if (first == 'invite') {
        // Handle invite / referral query parameter
        final refCode = uri.queryParameters['ref'] ?? second;
        if (refCode != null && refCode.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('pending_referral_code', refCode);
        }
        nav.push(MaterialPageRoute(builder: (_) => const FriendsSharePage()));
      } else if (first == 'support') {
        final container = ProviderScope.containerOf(nav.context, listen: false);
        final third = segments.length > 2 ? segments[2] : null;
        await CustomerSupportNavigator.openFromContainer(
          nav,
          container,
          surface: SupportEntrySurface.deepLinkToken,
          ticketId: second == 'tickets' ? third : null,
          callbackId: second == 'callbacks' ? third : null,
          deepLinkToken:
              (second == 'deep-link' ? third : null) ??
              uri.queryParameters['token'],
        );
      } else {
        debugPrint('[DeepLinkService] Unhandled route segment: $first');
      }
    } catch (e) {
      debugPrint('[DeepLinkService] Error routing deep link: $e');
    }
  }

  Future<void> _routeToChallenge(NavigatorState nav, String challengeId) async {
    final cleanId = challengeId.trim();
    if (cleanId.isEmpty) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => const DiscoverPage(showBackButton: true),
        ),
      );
      return;
    }

    if (OfficialChallengesService.isValidUuid(cleanId)) {
      try {
        final overview = await OfficialChallengesService.instance.fetchOverview(
          cleanId,
        );
        if (overview != null) {
          if (overview.enrollmentStatus == 'COMPLETED') {
            nav.push(
              MaterialPageRoute(
                builder: (_) => ChallengeFinishedPage(challengeId: cleanId),
              ),
            );
            return;
          }
          final challenge = DiscoverChallenge(
            id: cleanId,
            title: overview.title,
            description: overview.description,
            category: 'Challenge',
            imageUrl: overview.cardImageUrl,
            isSvg: overview.isSvg,
            progressPromptText: overview.progressPromptText,
            duration: overview.durationDays > 0
                ? '${overview.durationDays} Days'
                : '',
            participantCount: overview.joinedCount,
            isJoined: overview.isJoined ?? false,
            overview: overview,
          );
          nav.push(
            MaterialPageRoute(
              builder: (_) => buildChallengeExperience(challenge: challenge),
            ),
          );
          return;
        }
      } catch (e) {
        debugPrint('[DeepLinkService] Official overview lookup error: $e');
      }
    }

    try {
      final buddyDetail = await BuddyService.getChallengeDetail(cleanId);
      if (buddyDetail != null) {
        if (buddyDetail.isFinished) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => ChallengeFinishedPage(
                challengeId: cleanId,
                initialChallenge: buddyDetail,
              ),
            ),
          );
        } else {
          nav.push(
            MaterialPageRoute(
              builder: (_) => OngoingChallengePage(
                challengeId: cleanId,
                initialChallenge: buddyDetail,
              ),
            ),
          );
        }
        return;
      }
    } catch (e) {
      debugPrint('[DeepLinkService] Buddy challenge lookup error: $e');
    }

    nav.push(
      MaterialPageRoute(
        builder: (_) => const DiscoverPage(showBackButton: true),
      ),
    );
  }

  Future<void> _routeToStory(NavigatorState nav, String storyId) async {
    try {
      final story = await StoryService.getStoryById(storyId);
      if (story != null) {
        nav.push(
          MaterialPageRoute(
            builder: (_) => StoryViewerPage(stories: [story], initialIndex: 0),
          ),
        );
      } else {
        final context = nav.context;
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Story not found or no longer available.'),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('[DeepLinkService] Could not fetch story $storyId: $e');
    }
  }
}
