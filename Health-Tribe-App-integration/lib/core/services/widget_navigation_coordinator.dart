import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenges_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/local_meal_challenge_page.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';

class WidgetNavigationCoordinator {
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  static const String _prefPendingActionKey = 'widget_pending_action_uri';

  static StreamSubscription<Uri?>? _sub;
  static Uri? _pendingUri;
  static String? _lastDispatchedUriString;
  static int _lastDispatchedTimestamp = 0;
  static bool _isAppReady = false;
  static bool _isAuthenticated = false;
  static bool _isDispatching = false;

  static void initialize() {
    // 1. Check cold start launch URI
    HomeWidget.initiallyLaunchedFromHomeWidget().then((uri) {
      if (uri != null) _queueOrNavigate(uri);
    });

    // 2. Listen to clicks when app is in background or already running
    _sub?.cancel();
    _sub = HomeWidget.widgetClicked.listen((uri) {
      if (uri != null) _queueOrNavigate(uri);
    });

    // 3. Check for any previously persisted pending action
    _restorePendingUri();
  }

  static Future<void> _restorePendingUri() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefPendingActionKey);
      if (saved != null && saved.isNotEmpty && _pendingUri == null) {
        _pendingUri = Uri.tryParse(saved);
        _attemptDispatch();
      }
    } catch (_) {}
  }

  static void setAuthState({required bool isAuthenticated}) {
    _isAuthenticated = isAuthenticated;
    if (_isAuthenticated) {
      _attemptDispatch();
    }
  }

  static void setNavigationReady() {
    _isAppReady = true;
    _attemptDispatch();
  }

  static void _queueOrNavigate(Uri uri) {
    if (uri.scheme != 'healthtribe') return;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (uri.toString() == _lastDispatchedUriString && (now - _lastDispatchedTimestamp) < 1200) {
      return;
    }

    _pendingUri = uri;

    // Persist pending URI so if user is signed out or process is recycled, it survives
    unawaited(SharedPreferences.getInstance().then((prefs) {
      prefs.setString(_prefPendingActionKey, uri.toString());
    }));

    _attemptDispatch();
  }

  static Future<void> _attemptDispatch() async {
    if (!_isAppReady || !_isAuthenticated || _pendingUri == null || _isDispatching) return;

    final nav = navigatorKey.currentState;
    if (nav == null || !nav.mounted) return;

    _isDispatching = true;
    final uri = _pendingUri!;
    final host = uri.host.toLowerCase();
    final path = uri.path.replaceAll('/', '').toLowerCase();
    final action = host.isNotEmpty ? host : path;

    bool dispatched = false;

    try {
      final challengeId = uri.queryParameters['id']?.trim();
      if (action == 'challenges' &&
          (challengeId == localRunChallengeCard.id ||
              challengeId == localMealChallengeCard.id)) {
        final account = DioClient.instance.activeAccountId;
        if (account == null) return;

        nav.push(MaterialPageRoute<void>(
          builder: (_) => challengeId == localRunChallengeCard.id
              ? RunChallengePage(accountId: account)
              : LocalMealChallengePage(accountId: account),
        ));
        dispatched = true;
      } else if (action == 'challenges' || action == 'challenge' ||
          action == 'step-challenge') {
        final container = ProviderScope.containerOf(nav.context, listen: false);
        final id = uri.queryParameters['id']?.trim();
        final account = DioClient.instance.activeAccountId;
        if (account == null) return;

        var challenge = container.read(discoverChallengesProvider)
            .allChallenges.where((item) => item.id == id).firstOrNull;
        if (challenge == null && id != null && id.isNotEmpty) {
          await container.read(discoverChallengesProvider.notifier)
              .loadChallenges(forceRefresh: true);
          if (!nav.mounted || !_isAuthenticated ||
              DioClient.instance.activeAccountId != account || _pendingUri != uri) return;
          challenge = container.read(discoverChallengesProvider)
              .allChallenges.where((item) => item.id == id).firstOrNull;
        }

        final selected = challenge;
        final postPhoto = uri.queryParameters['action'] == 'post_photo' ||
            uri.queryParameters['photo'] == 'true';
        nav.push(MaterialPageRoute<void>(builder: (_) {
          if (selected == null) return const ChallengesPage();
          if (selected.isJoined && postPhoto) {
            return CreateStoryPage(initialChallengeTitle: selected.title, initialChallengeId: selected.id);
          }
          return buildChallengeExperience(challenge: selected, openCurrentDay: selected.isJoined);
        }));
        dispatched = true;
      } else if (action == 'camera' || action == 'snap' || action == 'snap_meal') {
        dispatched = await _handleCameraAction(nav);
      } else if (action == 'voice' || action == 'speak' || action == 'speak_meal') {
        dispatched = await _handleVoiceAction(nav);
      } else if (action == 'log_meal') {
        nav.push(MaterialPageRoute(builder: (_) => const SearchMealsPage()));
        dispatched = true;
      } else if (action == 'nutrition') {
        nav.push(MaterialPageRoute(
          builder: (_) => const NutritionScannerScreen(initialView: AppView.diary),
        ));
        dispatched = true;
      }
    } catch (e) {
      debugPrint('[WidgetNavigationCoordinator] Error dispatching widget route: $e');
    } finally {
      _isDispatching = false;
      if (_pendingUri != null && _pendingUri != uri) {
        unawaited(_attemptDispatch());
      }
    }

    if (dispatched) {
      _lastDispatchedUriString = uri.toString();
      _lastDispatchedTimestamp = DateTime.now().millisecondsSinceEpoch;
      if (_pendingUri != uri) return;
      _pendingUri = null;
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_pendingUri == null && prefs.getString(_prefPendingActionKey) == uri.toString()) {
          await prefs.remove(_prefPendingActionKey);
        }
      } catch (_) {}
    }
  }

  static Future<bool> _handleCameraAction(NavigatorState nav) async {
    final status = await Permission.camera.status;
    if (status.isPermanentlyDenied || status.isRestricted) {
      final context = nav.context;
      if (context.mounted) {
        _showPermissionRecoveryDialog(
          context,
          title: 'Camera Permission Needed',
          message: 'Health Tribe uses your camera so you can photograph and log your meals. Please grant access in Settings.',
        );
      }
      return false;
    }

    nav.push(
      MaterialPageRoute(
        builder: (_) => const FullCameraScreen(initToHealth: false),
      ),
    );
    return true;
  }

  static Future<bool> _handleVoiceAction(NavigatorState nav) async {
    final status = await Permission.microphone.status;
    if (status.isPermanentlyDenied || status.isRestricted) {
      final context = nav.context;
      if (context.mounted) {
        _showPermissionRecoveryDialog(
          context,
          title: 'Microphone Permission Needed',
          message: 'Health Tribe uses your microphone so you can log your meals by speaking. Please grant access in Settings.',
        );
      }
      return false;
    }

    // Opens voice logger ready for explicit user action (mic tap), does NOT auto-record
    nav.push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const VoiceLoggingSheet(captureMode: CaptureMode.nutrition),
      ),
    );
    return true;
  }

  static void _showPermissionRecoveryDialog(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 14, color: Color(0xFF4A5568)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF14AE5C),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              Navigator.of(ctx).pop();
              openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  static void dispose() {
    _sub?.cancel();
  }
}
