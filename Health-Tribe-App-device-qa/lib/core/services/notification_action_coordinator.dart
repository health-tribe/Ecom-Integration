import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenge_experience.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/challenges_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/local_meal_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/presentation/screens/run_challenge_page.dart';
import 'package:health_tribe_app/features/challenges/providers/discover_challenges_provider.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';
import 'package:health_tribe_app/features/stories/presentation/screens/create_story_page.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/notification/notification.dart';
import 'package:health_tribe_app/main.dart';
import 'engagement/engagement_coordinator.dart';
import 'engagement/host_external_notification_inventory.dart';
import 'meal_reminder_service.dart';

/// Central coordinator for notification action handling across:
/// 1. Remote OneSignal push notifications (action buttons, direct taps)
/// 2. Local scheduled meal reminders (shutter, mic, logger, skip)
class NotificationActionCoordinator {
  NotificationActionCoordinator._();

  // Canonical Action IDs
  static const String actionSnapMeal = 'snap_meal';
  static const String actionVoiceLog = 'voice_log';
  static const String actionOpenMealLogger = 'open_meal_logger';
  static const String actionSkipReminder = 'skip_reminder';

  static const String _prefPendingActionKey =
      'ht_notification_pending_action_v2';

  static Map<String, dynamic>? _pendingAction;
  static String? _lastDispatchedKey;
  static int _lastDispatchedTimestamp = 0;
  static bool _isAppReady = false;
  static bool _isAuthenticated = false;
  static bool _isDispatching = false;
  static String? _currentAccountId;

  /// Initialize cold-start launch checks from both Local Notifications and SharedPreferences
  static void initialize() {
    _checkColdStartLaunchNotification();
    _restorePendingAction();
  }

  /// Check if the app was launched by tapping a local notification
  static Future<void> _checkColdStartLaunchNotification() async {
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      final launchDetails = await plugin.getNotificationAppLaunchDetails();
      if (launchDetails != null &&
          launchDetails.didNotificationLaunchApp &&
          launchDetails.notificationResponse != null) {
        debugPrint(
          '[NotificationActionCoordinator] Cold-start launched via local notification',
        );
        handleLocalNotificationResponse(launchDetails.notificationResponse!);
      }
    } catch (e) {
      debugPrint('[NotificationActionCoordinator] Cold-start check error: $e');
    }
  }

  static Future<void> _restorePendingAction() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedJson = prefs.getString(_prefPendingActionKey);
      if (savedJson != null && savedJson.isNotEmpty && _pendingAction == null) {
        final parsed = jsonDecode(savedJson) as Map<String, dynamic>;
        // Discard expired pending actions (older than 15 minutes)
        final enqueuedAt = parsed['enqueuedAt'] as int? ?? 0;
        final age = DateTime.now().millisecondsSinceEpoch - enqueuedAt;
        if (age >= 0 && age < const Duration(minutes: 15).inMilliseconds) {
          final actionAccountId = parsed['accountId'] as String?;
          if (actionAccountId == null ||
              _currentAccountId == null ||
              actionAccountId == _currentAccountId) {
            _pendingAction = parsed;
            _attemptDispatch();
          } else {
            await prefs.remove(_prefPendingActionKey);
          }
        } else {
          await prefs.remove(_prefPendingActionKey);
        }
      }
    } catch (e) {
      debugPrint('[NotificationActionCoordinator] Restore pending error: $e');
    }
  }

  /// Inform coordinator of current user authentication status and account ID
  static void setAuthState({required bool isAuthenticated, String? accountId}) {
    _isAuthenticated = isAuthenticated;

    // Account switch or logout: clear queued actions to prevent account cross-contamination
    if (!isAuthenticated ||
        (_currentAccountId != null && _currentAccountId != accountId)) {
      clearQueuedActions();
    }

    _currentAccountId = accountId;

    if (_isAuthenticated) {
      _attemptDispatch();
    }
  }

  /// Clear all enqueued actions (e.g. on user logout)
  static void clearQueuedActions() {
    _pendingAction = null;
    unawaited(
      SharedPreferences.getInstance().then(
        (p) => p.remove(_prefPendingActionKey),
      ),
    );
  }

  /// Inform coordinator that root navigation & shell are fully mounted
  static void setNavigationReady() {
    _isAppReady = true;
    _attemptDispatch();
  }

  /// Universal entry-point for enqueuing or dispatching an action
  static void handleAction({
    required String actionId,
    Map<String, dynamic>? data,
    int? notificationId,
  }) {
    final normalizedAction = actionId.trim().toLowerCase();

    // 1. Handle Skip immediately in background without waiting for auth or navigation
    if (normalizedAction == actionSkipReminder || normalizedAction == 'skip') {
      _handleSkipReminder(data, notificationId: notificationId);
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final dedupeKey =
        '$normalizedAction:${notificationId ?? ''}:${data?['mealType'] ?? ''}:${data?['date'] ?? ''}:${data?['ticket_id'] ?? ''}:${data?['callback_id'] ?? ''}:${data?['token'] ?? ''}';
    if (dedupeKey == _lastDispatchedKey &&
        (now - _lastDispatchedTimestamp) < 1200) {
      return; // Deduplicate rapid clicks
    }

    _pendingAction = {
      'actionId': normalizedAction,
      if (data != null) 'data': data,
      if (notificationId != null) 'notificationId': notificationId,
      'accountId': _currentAccountId,
      'enqueuedAt': now,
    };

    // Persist pending action so cold starts survive process recycling
    unawaited(
      SharedPreferences.getInstance().then((prefs) {
        prefs.setString(_prefPendingActionKey, jsonEncode(_pendingAction));
      }),
    );

    _attemptDispatch();
  }

  /// Handle local notification tap or action button selection
  static void handleLocalNotificationResponse(NotificationResponse response) {
    final actionId = response.actionId;
    final payloadString = response.payload;
    final notifId = response.id;

    Map<String, dynamic> data = {};
    if (payloadString != null && payloadString.isNotEmpty) {
      try {
        data = jsonDecode(payloadString) as Map<String, dynamic>;
      } catch (_) {}
    }

    // Determine target action (recognize engagement [900000..999000] & support [700000..799999])
    final isEngagementRange =
        notifId != null &&
        notifId >= HostExternalNotificationInventory.engagementFirstId &&
        notifId <= HostExternalNotificationInventory.engagementLastId;
    final isSupportRange =
        notifId != null &&
        notifId >= CustomerSupportNavigator.notificationIdRangeStart &&
        notifId <= CustomerSupportNavigator.notificationIdRangeEnd;
    final hasEngagementPayload =
        data['route'] != null && data['key'] != null && data['account'] != null;
    final hasSupportPayload =
        data['ticket_id'] != null ||
        data['callback_id'] != null ||
        data['token'] != null;

    String targetAction = actionOpenMealLogger;
    if (isEngagementRange || hasEngagementPayload) {
      targetAction = 'engagement_open';
    } else if (actionId != null && actionId.isNotEmpty) {
      targetAction = actionId;
    } else if (data['action'] != null) {
      targetAction = data['action'].toString();
    } else if (isSupportRange || hasSupportPayload) {
      if (data['callback_id'] != null) {
        targetAction = 'open_support_callback';
      } else if (data['token'] != null) {
        targetAction = 'support_deep_link';
      } else {
        targetAction = 'open_support_ticket';
      }
    }

    handleAction(actionId: targetAction, data: data, notificationId: notifId);
  }

  /// Handle remote OneSignal push notification click
  static void handleOneSignalClick(OSNotificationClickEvent event) {
    debugPrint(
      '[NotificationActionCoordinator] OneSignal clicked: ${event.notification.title}',
    );

    final rawActionId = event.result.actionId;
    final additionalData = event.notification.additionalData ?? {};
    final rawCategory =
        (event.notification.category ?? additionalData['category'] ?? '')
            .toString()
            .toLowerCase();
    final payloadAction =
        additionalData['action']?.toString() ??
        additionalData['action_id']?.toString();
    final rawType =
        (additionalData['notification_type'] ?? additionalData['type'] ?? '')
            .toString()
            .toUpperCase();

    // Check if this is a recognized meal notification
    final isExplicitMealAction =
        rawActionId == actionSnapMeal ||
        rawActionId == actionVoiceLog ||
        rawActionId == actionSkipReminder;
    final isPayloadMealAction =
        payloadAction == actionSnapMeal ||
        payloadAction == actionVoiceLog ||
        payloadAction == actionOpenMealLogger ||
        payloadAction == actionSkipReminder;
    final isMealCategory = rawCategory == 'meal_reminder_category';
    final isMealType =
        rawType.contains('MEAL') || rawType.contains('NUTRITION');

    if (isExplicitMealAction) {
      handleAction(actionId: rawActionId!, data: additionalData);
      return;
    }
    if (isPayloadMealAction) {
      handleAction(actionId: payloadAction!, data: additionalData);
      return;
    }
    if (isMealCategory || isMealType) {
      handleAction(actionId: actionOpenMealLogger, data: additionalData);
      return;
    }

    final isSupportPayload =
        payloadAction == 'open_support_ticket' ||
        payloadAction == 'open_support_callback' ||
        payloadAction == 'support_deep_link' ||
        rawType.contains('SUPPORT');
    if (isSupportPayload) {
      final supportAction =
          (payloadAction == 'open_support_ticket' ||
                  payloadAction == 'open_support_callback' ||
                  payloadAction == 'support_deep_link')
              ? payloadAction!
              : (additionalData['callback_id'] != null
                    ? 'open_support_callback'
                    : (additionalData['token'] != null
                          ? 'support_deep_link'
                          : 'open_support_ticket'));
      handleAction(actionId: supportAction, data: additionalData);
      return;
    }

    // 4. All non-meal notifications (challenges, invites, friend requests, system notifications):
    // Preserves existing application behavior by routing directly to NotificationPage with filter.
    // Queued through handleAction so cold starts wait until authentication and navigation are mounted.
    String? filter;
    if (rawType.contains('CHALLENGE')) {
      filter = 'Challenges';
    } else if (rawType.contains('INVITE')) {
      filter = 'Invites';
    } else if (rawType.contains('REQUEST') || rawType.contains('FRIEND')) {
      filter = 'Requests';
    }

    handleAction(actionId: 'notification_center', data: {'filter': filter});
  }

  static Future<void> _attemptDispatch() async {
    if (!_isAppReady ||
        !_isAuthenticated ||
        _pendingAction == null ||
        _isDispatching) {
      return;
    }

    final nav = navigatorKey.currentState;
    if (nav == null || !nav.mounted) return;

    _isDispatching = true;
    final actionPayload = _pendingAction!;
    final actionId = (actionPayload['actionId'] as String? ?? '').toLowerCase();
    final data = (actionPayload['data'] as Map<String, dynamic>?) ?? {};
    final notifId = actionPayload['notificationId'] as int?;

    bool dispatched = false;

    // Expiry check (15 minutes)
    final enqueuedAt = actionPayload['enqueuedAt'] as int? ?? 0;
    final age = DateTime.now().millisecondsSinceEpoch - enqueuedAt;
    if (age > const Duration(minutes: 15).inMilliseconds) {
      clearQueuedActions();
      _isDispatching = false;
      return;
    }

    // Account check: discard action if signed into a different account
    final actionAccountId = actionPayload['accountId'] as String?;
    if (actionAccountId != null &&
        _currentAccountId != null &&
        actionAccountId != _currentAccountId) {
      clearQueuedActions();
      _isDispatching = false;
      return;
    }

    try {
      if (actionId == actionSnapMeal ||
          actionId == 'camera' ||
          actionId == 'snap') {
        dispatched = await _handleCameraAction(nav);
      } else if (actionId == actionVoiceLog ||
          actionId == 'voice' ||
          actionId == 'speak') {
        dispatched = await _handleVoiceAction(nav);
      } else if (actionId == actionOpenMealLogger ||
          actionId == 'log_meal' ||
          actionId == 'meal_logger') {
        dispatched = await _handleMealLoggerAction(nav, data);
      } else if (actionId == 'open_challenge' ||
          actionId == 'challenge' ||
          actionId == 'challenges') {
        dispatched = await _handleChallengeAction(nav, data);
      } else if (actionId == 'engagement_open') {
        final key = data['key']?.toString() ?? '';
        final routeName = data['route']?.toString() ?? '';
        final payloadAccount =
            data['account']?.toString() ?? _currentAccountId ?? '';
        final entityId = data['entityId']?.toString();
        final challengeId = data['challengeId']?.toString();
        dispatched = await EngagementCoordinator.instance.handleNotificationTap(
          accountId: payloadAccount,
          key: key,
          routeName: routeName,
          entityId: entityId,
          challengeId: challengeId,
        );
      } else if (actionId == 'notification_center') {
        final filter = data['filter']?.toString();
        nav.push(
          MaterialPageRoute(
            builder: (_) => NotificationPage(initialFilter: filter),
          ),
        );
        dispatched = true;
      } else if (actionId == 'open_support_ticket' ||
          actionId == 'open_support_callback' ||
          actionId == 'support_deep_link') {
        final container = ProviderScope.containerOf(nav.context, listen: false);
        await CustomerSupportNavigator.openFromContainer(
          nav,
          container,
          surface: actionId == 'support_deep_link'
              ? SupportEntrySurface.deepLinkToken
              : SupportEntrySurface.notificationAction,
          ticketId: data['ticket_id']?.toString(),
          callbackId: data['callback_id']?.toString(),
          deepLinkToken: data['token']?.toString(),
        );
        dispatched = true;
      }
    } catch (e) {
      debugPrint(
        '[NotificationActionCoordinator] Error dispatching action: $e',
      );
    } finally {
      _isDispatching = false;
    }

    // Immediately clear queued action so it can never replay on a later app launch
    _lastDispatchedKey =
        '$actionId:${notifId ?? ''}:${data['mealType'] ?? ''}:${data['date'] ?? ''}';
    _lastDispatchedTimestamp = DateTime.now().millisecondsSinceEpoch;
    clearQueuedActions();
  }

  static Future<bool> _handleCameraAction(NavigatorState nav) async {
    final status = await Permission.camera.status;
    if (status.isPermanentlyDenied || status.isRestricted) {
      final context = nav.context;
      if (context.mounted) {
        _showPermissionRecoveryDialog(
          context,
          title: 'Camera Permission Needed',
          message:
              'Health Tribe uses your camera so you can photograph and log your meals. Please grant access in Settings.',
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
          message:
              'Health Tribe uses your microphone so you can log your meals by speaking. Please grant access in Settings.',
        );
      }
      return false;
    }

    nav.push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            const VoiceLoggingSheet(captureMode: CaptureMode.nutrition),
      ),
    );
    return true;
  }

  static Future<bool> _handleChallengeAction(
    NavigatorState nav,
    Map<String, dynamic> data,
  ) async {
    final challengeId = data['challengeId']?.toString().trim();
    final postPhoto = data['postPhoto'] == true;
    final account = DioClient.instance.activeAccountId;

    if (account != null &&
        (challengeId == localRunChallengeCard.id ||
            challengeId == localMealChallengeCard.id)) {
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => challengeId == localRunChallengeCard.id
              ? RunChallengePage(accountId: account)
              : LocalMealChallengePage(accountId: account),
        ),
      );
      return true;
    }

    if (challengeId != null && challengeId.isNotEmpty) {
      final container = ProviderScope.containerOf(nav.context, listen: false);
      var challenge = container
          .read(discoverChallengesProvider)
          .allChallenges
          .where((item) => item.id == challengeId)
          .firstOrNull;
      if (challenge == null) {
        await container
            .read(discoverChallengesProvider.notifier)
            .loadChallenges(forceRefresh: true);
        if (!nav.mounted) return false;
        challenge = container
            .read(discoverChallengesProvider)
            .allChallenges
            .where((item) => item.id == challengeId)
            .firstOrNull;
      }

      final selected = challenge;
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) {
            if (selected == null) return const ChallengesPage();
            if (selected.isJoined && postPhoto) {
              return CreateStoryPage(
                initialChallengeTitle: selected.title,
                initialChallengeId: selected.id,
              );
            }
            return buildChallengeExperience(
              challenge: selected,
              openCurrentDay: selected.isJoined,
            );
          },
        ),
      );
      return true;
    }

    nav.push(MaterialPageRoute<void>(builder: (_) => const ChallengesPage()));
    return true;
  }

  /// Opens the agreed meal logging chooser: SearchMealsPage configured for the intended meal type
  static Future<bool> _handleMealLoggerAction(
    NavigatorState nav,
    Map<String, dynamic> data,
  ) async {
    final rawMealType = data['mealType']?.toString() ?? 'breakfast';
    final mealType = NutritionMealType.values.firstWhere(
      (m) => m.name.toLowerCase() == rawMealType.toLowerCase(),
      orElse: () => NutritionMealType.breakfast,
    );

    nav.push(
      MaterialPageRoute(
        builder: (_) => SearchMealsPage(initialMealType: mealType),
      ),
    );
    return true;
  }

  static void _handleSkipReminder(
    Map<String, dynamic>? data, {
    int? notificationId,
  }) {
    try {
      if (notificationId != null) {
        FlutterLocalNotificationsPlugin().cancel(id: notificationId);
      }
      if (data != null) {
        final rawMealType = data['mealType']?.toString();
        final rawDate = data['date']?.toString();
        if (rawMealType != null && rawDate != null) {
          final date = DateTime.tryParse(rawDate) ?? DateTime.now();
          final mealType = NutritionMealType.values.firstWhere(
            (m) => m.name.toLowerCase() == rawMealType.toLowerCase(),
            orElse: () => NutritionMealType.breakfast,
          );
          unawaited(
            MealReminderService.instance.markMealSkipped(date, mealType),
          );
        }
      }
    } catch (e) {
      debugPrint('[NotificationActionCoordinator] Error skipping reminder: $e');
    }
  }

  static void _navigateToNotificationCenter({String? filter}) {
    final nav = navigatorKey.currentState;
    if (nav == null || !nav.mounted) return;

    nav.push(
      MaterialPageRoute(
        builder: (_) => NotificationPage(initialFilter: filter),
      ),
    );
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
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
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
}
