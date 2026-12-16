import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import '../../main.dart';
import '../../notification/notification.dart';
import 'notification_action_coordinator.dart';
import 'api_service.dart';

enum PushPermissionStatus { granted, denied, permanentlyDenied, notConfigured }

class PushNotificationService {
  PushNotificationService._();

  static Future<void>? _initializationFuture;
  static Future<void>? _inFlightSync;
  static int _sessionEpoch = 0;
  static String? _lastLoggedInUserId;
  static String? _lastSyncedUserId;
  static String? _lastSyncedOneSignalId;
  static String? _initializationIssue;
  static bool _oneSignalConfigured = false;
  static bool _observersAttached = false;

  @visibleForTesting
  static Future<String?> Function()? userIdProviderOverride;
  @visibleForTesting
  static Future<String?> Function()? oneSignalIdProviderOverride;
  @visibleForTesting
  static Future<void> Function(String token, String platform)? registerOverride;
  @visibleForTesting
  static Future<void> Function(String userId)? oneSignalLoginOverride;
  @visibleForTesting
  static Future<void> Function()? oneSignalLogoutOverride;

  static bool get isOneSignalConfigured => _oneSignalConfigured;
  static String? get configurationIssueMessage => _initializationIssue;

  static Future<void> initialize() {
    return _initializationFuture ??= _initializeInternal();
  }

  static Future<void> _initializeInternal() async {
    if (!_hasValidAppId) {
      _oneSignalConfigured = false;
      _initializationIssue = 'OneSignal app ID is missing.';
      return;
    }

    if (!_isSupportedPlatform) {
      _oneSignalConfigured = false;
      _initializationIssue =
          'Push notifications are only supported on Android and iOS. Current platform: $_platformLabel.';
      return;
    }

    try {
      await OneSignal.initialize(ApiConstants.oneSignalAppId);

      // Attach notification listeners immediately so cold-start clicks and
      // permission checks are never delayed by 1.5s.
      _attachNotificationObservers();
      _oneSignalConfigured = true;
      _initializationIssue = null;

      // Defer OneSignal.User observer + ID sync briefly in the background so
      // native OneSignal user initialization settles without blocking callers.
      unawaited(
        Future.delayed(const Duration(milliseconds: 500)).then((_) {
          _attachUserObservers();
          return _syncTokenIfPossibleAfterInitialization();
        }),
      );
    } catch (error, stackTrace) {
      _oneSignalConfigured = false;
      _initializationIssue = 'OneSignal initialization failed: $error';
      debugPrint(
        'PushNotificationService: OneSignal initialization skipped: $error',
      );
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  static Future<PushPermissionStatus> getPermissionStatus() async {
    await initialize();

    if (!_oneSignalConfigured) {
      return PushPermissionStatus.notConfigured;
    }

    final osStatus = await Permission.notification.status;
    if (osStatus.isGranted || OneSignal.Notifications.permission) {
      return PushPermissionStatus.granted;
    }
    if (osStatus.isPermanentlyDenied || osStatus.isRestricted) {
      return PushPermissionStatus.permanentlyDenied;
    }

    return PushPermissionStatus.denied;
  }

  static Future<PushPermissionStatus> requestPermission() async {
    await initialize();

    if (!_oneSignalConfigured) {
      return PushPermissionStatus.notConfigured;
    }

    final currentStatus = await Permission.notification.status;
    if (currentStatus.isGranted || OneSignal.Notifications.permission) {
      await syncTokenIfPossible(force: true);
      return PushPermissionStatus.granted;
    }
    if (currentStatus.isPermanentlyDenied || currentStatus.isRestricted) {
      return PushPermissionStatus.permanentlyDenied;
    }

    try {
      final granted = await OneSignal.Notifications.requestPermission(true);
      if (granted) {
        await syncTokenIfPossible(force: true);
        return PushPermissionStatus.granted;
      }
    } catch (error, stackTrace) {
      debugPrint(
        'PushNotificationService: OneSignal permission request failed: $error',
      );
      debugPrintStack(stackTrace: stackTrace);
    }

    return getPermissionStatus();
  }

  static Future<void> syncTokenIfPossible({bool force = false}) async {
    await initialize();

    if (!_oneSignalConfigured) {
      return;
    }

    await _syncTokenIfPossibleAfterInitialization(force: force);
  }

  static Future<void> _syncTokenIfPossibleAfterInitialization({
    bool force = false,
  }) async {
    if (!_oneSignalConfigured) {
      return;
    }

    final existing = _inFlightSync;
    if (existing != null) {
      await existing;
    }

    final syncFuture = _executeSync(force: force);
    _inFlightSync = syncFuture;
    try {
      await syncFuture;
    } finally {
      if (identical(_inFlightSync, syncFuture)) {
        _inFlightSync = null;
      }
    }
  }

  static Future<void> _executeSync({required bool force}) async {
    final startEpoch = _sessionEpoch;
    final userId = userIdProviderOverride != null
        ? await userIdProviderOverride!()
        : await ApiService.userId;
    if (_sessionEpoch != startEpoch) return;

    final normalizedUserId = userId?.trim() ?? '';

    if (normalizedUserId.isEmpty) {
      if (force || _lastLoggedInUserId != null) {
        await _logoutFromOneSignal();
      }
      return;
    }

    try {
      if (_lastLoggedInUserId != normalizedUserId) {
        if (oneSignalLoginOverride != null) {
          await oneSignalLoginOverride!(normalizedUserId);
        } else {
          await OneSignal.login(normalizedUserId);
        }
        if (_sessionEpoch != startEpoch) return;
        _lastLoggedInUserId = normalizedUserId;
        _lastSyncedUserId = null;
        _lastSyncedOneSignalId = null;
      }

      final oneSignalId = oneSignalIdProviderOverride != null
          ? await oneSignalIdProviderOverride!()
          : await OneSignal.User.getOnesignalId();
      if (_sessionEpoch != startEpoch) return;
      if (oneSignalId == null || oneSignalId.trim().isEmpty) {
        return;
      }
      final trimmedId = oneSignalId.trim();

      if (!force &&
          _lastSyncedUserId == normalizedUserId &&
          _lastSyncedOneSignalId == trimmedId) {
        return;
      }

      await _registerPushToken(trimmedId);
      if (_sessionEpoch != startEpoch) return;

      _lastSyncedUserId = normalizedUserId;
      _lastSyncedOneSignalId = trimmedId;
    } catch (error, stackTrace) {
      debugPrint(
        'PushNotificationService: Failed to sync OneSignal ID: $error',
      );
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  static Future<void> resetRegistrationCache() async {
    _sessionEpoch++;
    _lastSyncedUserId = null;
    _lastSyncedOneSignalId = null;
    await _logoutFromOneSignal();
  }

  @visibleForTesting
  static Future<void> syncTokenForTesting({bool force = false}) {
    _oneSignalConfigured = true;
    return _syncTokenIfPossibleAfterInitialization(force: force);
  }

  @visibleForTesting
  static void resetForTesting() {
    _sessionEpoch = 0;
    _inFlightSync = null;
    _initializationFuture = null;
    _lastLoggedInUserId = null;
    _lastSyncedUserId = null;
    _lastSyncedOneSignalId = null;
    _oneSignalConfigured = false;
    userIdProviderOverride = null;
    oneSignalIdProviderOverride = null;
    registerOverride = null;
    oneSignalLoginOverride = null;
    oneSignalLogoutOverride = null;
  }

  static bool _notificationObserversAttached = false;
  static bool _userObserversAttached = false;

  static void _attachNotificationObservers() {
    if (_notificationObserversAttached) {
      return;
    }

    OneSignal.Notifications.addPermissionObserver(_handlePermissionChange);
    OneSignal.Notifications.addClickListener(_handleNotificationClick);
    OneSignal.Notifications.addForegroundWillDisplayListener(
      _handleForegroundDisplay,
    );
    _notificationObserversAttached = true;
  }

  static void _attachUserObservers() {
    if (_userObserversAttached) {
      return;
    }

    OneSignal.User.addObserver(_handleUserChange);
    OneSignal.User.pushSubscription.addObserver(_handlePushSubscriptionChange);
    _userObserversAttached = true;
    _observersAttached = true;
  }

  static void _handleNotificationClick(OSNotificationClickEvent event) {
    NotificationActionCoordinator.handleOneSignalClick(event);
  }

  static void _handleForegroundDisplay(OSNotificationWillDisplayEvent event) {
    debugPrint(
      'PushNotificationService: Foreground notification received: ${event.notification.title}',
    );
    event.notification.display();
  }

  static void _navigateToNotificationPage({String? filter}) {
    final state = navigatorKey.currentState;
    if (state == null) {
      debugPrint(
        'PushNotificationService: Cannot navigate, navigatorKey.currentState is null',
      );
      return;
    }

    state.push(
      MaterialPageRoute(
        builder: (_) => NotificationPage(initialFilter: filter),
      ),
    );
  }

  static void _handleUserChange(OSUserChangedState _) {
    unawaited(syncTokenIfPossible());
  }

  static void _handlePushSubscriptionChange(OSPushSubscriptionChangedState _) {
    unawaited(syncTokenIfPossible());
  }

  static void _handlePermissionChange(bool permission) {
    if (!permission) {
      return;
    }

    unawaited(syncTokenIfPossible());
  }

  static Future<void> _registerPushToken(String token) async {
    if (registerOverride != null) {
      await registerOverride!(token, _pushRegisterPlatform ?? 'android');
      return;
    }
    final platform = _pushRegisterPlatform;
    if (platform == null) {
      return;
    }

    final response = await ApiService.authPost(
      'api/push/register',
      body: {'token': token, 'platform': platform},
      baseUrl: ApiConstants.tribeBaseUrl,
    );

    if (!response.success) {
      throw response.error ?? 'Failed to register push token';
    }
  }

  static Future<void> _logoutFromOneSignal() async {
    if (oneSignalLogoutOverride != null) {
      await oneSignalLogoutOverride!();
      _lastLoggedInUserId = null;
      _lastSyncedUserId = null;
      _lastSyncedOneSignalId = null;
      return;
    }
    if (!_oneSignalConfigured) {
      _lastLoggedInUserId = null;
      _lastSyncedUserId = null;
      _lastSyncedOneSignalId = null;
      return;
    }

    try {
      await OneSignal.logout();
    } catch (error, stackTrace) {
      debugPrint('PushNotificationService: OneSignal logout failed: $error');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      _lastLoggedInUserId = null;
      _lastSyncedUserId = null;
      _lastSyncedOneSignalId = null;
    }
  }

  static bool get _hasValidAppId {
    final appId = ApiConstants.oneSignalAppId.trim();
    return appId.isNotEmpty &&
        appId.toLowerCase() != 'your_onesignal_app_id' &&
        appId.toLowerCase() != 'null';
  }

  static bool get _isSupportedPlatform {
    if (kIsWeb) {
      return false;
    }

    return Platform.isAndroid || Platform.isIOS;
  }

  static String? get _pushRegisterPlatform {
    if (kIsWeb) {
      return 'web';
    }
    if (Platform.isAndroid) {
      return 'android';
    }
    if (Platform.isIOS) {
      return 'ios';
    }
    return null;
  }

  static String get _platformLabel {
    if (kIsWeb) {
      return 'web';
    }
    if (Platform.isAndroid) {
      return 'android';
    }
    if (Platform.isIOS) {
      return 'ios';
    }
    if (Platform.isWindows) {
      return 'windows';
    }
    if (Platform.isMacOS) {
      return 'macos';
    }
    if (Platform.isLinux) {
      return 'linux';
    }
    return 'unknown';
  }
}
