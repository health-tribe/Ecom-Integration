import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/auth/domain/onboarding_routing_snapshot.dart';
import 'package:health_tribe_app/core/storage/secure_store.dart';
import 'package:health_tribe_app/core/utils/perf_probe.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:path/path.dart' as path;

import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'board_service.dart';
import 'api_service.dart';
import 'push_notification_service.dart';
import 'snapshot_service.dart';
import 'widget_navigation_coordinator.dart';
import 'challenge_reminder_service.dart';
import 'meal_reminder_service.dart';

enum ProfileResolutionState {
  unresolved,
  loading,
  resolved,
  failed,
}

class AuthProvider extends ChangeNotifier {
  Ref? _ref;
  static final _storage = SecureStore.instance;
  static const _userCacheKey = 'auth_user_cache';
  static const _profileCacheKey = 'auth_profile_cache';
  static const _rolesCacheKey = 'auth_roles_cache';
  static const _loginSessionKey = 'auth_login_session_id';
  static const _loginExpiresAtKey = 'auth_login_expires_at';
  // static const _exploreIntroShownSessionKey =
  //     'auth_explore_intro_shown_session_id';
  static const _loginSessionDuration = Duration(days: 30);
  static const _authStateCacheKey = 'auth_state_cache_v2';

  static Future<String?> _safeRead(String key) async {
    try {
      return await _storage.read(key);
    } catch (e, stack) {
      debugPrint("SecureStore read error for key $key: $e\n$stack");
      return null;
    }
  }

  static Future<void> _safeWrite(String key, String value) async {
    try {
      await _storage.write(key, value);
    } catch (e, stack) {
      debugPrint("SecureStore write error for key $key: $e\n$stack");
    }
  }

  static Future<void> _safeDelete(String key) async {
    try {
      await _storage.delete(key);
    } catch (e, stack) {
      debugPrint("SecureStore delete error for key $key: $e\n$stack");
    }
  }

  bool _isLoggedIn = false;
  bool _isInitialized = false;
  Map<String, dynamic>? _user;
  Map<String, dynamic>? _profile;
  List<String> _roles = [];
  String? _loginSessionId;
  // String? _exploreIntroShownSessionId;

  ProfileResolutionState _profileResolutionState = ProfileResolutionState.unresolved;
  String? _profileResolutionError;
  Future<ApiResponse>? _inFlightProfileRefresh;

  bool get isLoggedIn => _isLoggedIn;
  bool get isInitialized => _isInitialized;
  ProfileResolutionState get profileResolutionState => _profileResolutionState;
  bool get isProfileResolved => _profileResolutionState == ProfileResolutionState.resolved;
  bool get isProfileLoading => _profileResolutionState == ProfileResolutionState.loading;
  bool get hasProfileResolutionFailed => _profileResolutionState == ProfileResolutionState.failed;
  String? get profileResolutionError => _profileResolutionError;
  Map<String, dynamic>? get user => _user;
  Map<String, dynamic>? get profile => _profile;
  List<String> get roles => _roles;
  bool get isExpert => _roles.contains('expert');
  bool get isAdmin => _roles.contains('admin');
  /// Checks whether a name is a genuine, user-provided username rather than
  /// an empty string, phone number, generic placeholder (e.g. 'User'), UUID, or email.
  static bool isGenuineUsername(
    String? name, {
    String? phone,
    String? userId,
  }) {
    if (name == null) return false;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;

    final lower = trimmed.toLowerCase();

    // 1. Common system/placeholder names
    const placeholders = {
      'user',
      'new user',
      'new_user',
      'anonymous',
      'guest',
      'unknown',
      'null',
      'undefined',
      'username',
      'default',
      'member',
      'profile',
      'profile 1',
      'profile 2',
      'primary',
      'personal',
      'account',
    };
    if (placeholders.contains(lower)) return false;

    // Pattern matching for generic slot/placeholder labels (e.g., "Profile 1", "User 123", "Profile-1", "profile_1")
    if (RegExp(r'^(profile|user)[\s\-_]*\d*$').hasMatch(lower)) return false;

    // 2. UUID string
    final uuidRegex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    if (uuidRegex.hasMatch(trimmed)) return false;

    // 3. Email address
    if (trimmed.contains('@')) return false;

    // 4. Phone number (digits, with optional +, spaces, dashes, parentheses)
    final digitsOnly = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digitsOnly.length >= 7 &&
        RegExp(r'^[\+\d\s\-\(\)]+$').hasMatch(trimmed)) {
      return false;
    }
    if (phone != null && phone.isNotEmpty) {
      final phoneDigits = phone.replaceAll(RegExp(r'\D'), '');
      if (phoneDigits.isNotEmpty && digitsOnly == phoneDigits) {
        return false;
      }
    }

    // 5. Matched user ID
    if (userId != null && userId.isNotEmpty && trimmed == userId.trim()) {
      return false;
    }

    return true;
  }

  String get profileName =>
      _firstNonEmptyString([
        _profile?['name'],
        _profile?['full_name'],
        _profile?['username'],
        _profile?['user_name'],
        _user?['name'],
        _user?['full_name'],
        _user?['username'],
        _user?['user_name'],
        _userMetadata['name'],
        _userMetadata['full_name'],
        _userMetadata['username'],
        _userMetadata['user_name'],
      ]) ??
      '';
  bool get hasProfileName => isGenuineUsername(
        profileName,
        phone: phoneNumber,
        userId: _user?['id']?.toString() ?? _profile?['id']?.toString(),
      );
  String get displayName => profileName.isNotEmpty ? profileName : 'User';
  String get email =>
      _profile?['email']?.toString() ?? _user?['email']?.toString() ?? '';
  String get phoneNumber =>
      _firstNonEmptyString([
        _profile?['mobile_no'],
        _profile?['phone'],
        _user?['phone'],
        _user?['mobile'],
        _user?['mobile_no'],
        _userMetadata['phone'],
        _userMetadata['mobile'],
        _userMetadata['mobile_no'],
      ]) ??
      '';

  StreamSubscription<void>? _sessionExpiredSubscription;

  void init(Ref ref) {
    _ref = ref;
    _sessionExpiredSubscription ??= ApiService.onSessionExpired.listen((
      _,
    ) async {
      await logout();
    });

    ref.listen<AuthState>(authControllerProvider, (previous, next) async {
      _isLoggedIn = next is Authenticated || next is Refreshing;

      if (next is Authenticated || next is Refreshing) {
        WidgetNavigationCoordinator.setAuthState(isAuthenticated: true);
        unawaited(MealReminderService.instance.replenishRollingWindow());
        final nextUserId = next is Authenticated
            ? next.userId
            : (next as Refreshing).userId;
        PerfProbe.markOnce('auth_restore_cache_start');
        final hasCached = await _restoreCachedState(
          skipExpiryCheck: true,
          knownUserId: nextUserId,
        );
        PerfProbe.markOnce('auth_restore_cache_done', 'hasCached=$hasCached');
        unawaited(PushNotificationService.syncTokenIfPossible());

        // Avoid duplicate background session/profile fetching if user was just
        // authenticated in-memory (e.g., fresh OTP login) with an active session.
        final isFreshMemorySession = _user != null &&
            _isLoggedIn &&
            (_user?['id']?.toString() == nextUserId);

        if (!isFreshMemorySession) {
          if (!hasCached) {
            await _syncSessionInBackground();
          } else {
            unawaited(_syncSessionInBackground());
          }
        }

        _isInitialized = true;
        notifyListeners();
        unawaited(ensureLoginExpiryExists());
      } else if (next is Unauthenticated) {
        WidgetNavigationCoordinator.setAuthState(isAuthenticated: false);
        unawaited(MealReminderService.instance.cancelAllLocalReminders());
        unawaited(ChallengeReminderService.instance.cancelAll());
        await _clearCachedState();
        _clearLocalState();
        _isInitialized = true;
        notifyListeners();
      } else {
        _isInitialized = false;
        notifyListeners();
      }
    }, fireImmediately: true);
  }

  Future<ApiResponse> login(String email, String password) async {
    try {
      final response = await ApiService.post(
        'api/auth/login',
        body: {'email': email, 'password': password},
      );

      if (!response.success || response.data is! Map<String, dynamic>) {
        return ApiResponse(
          success: false,
          error: response.error ?? 'Login failed.',
        );
      }

      final authPayload = _normalizeAuthPayload(
        response.data as Map<String, dynamic>,
      );
      if (authPayload == null) {
        return ApiResponse(
          success: false,
          error: 'Login succeeded, but session payload was missing.',
        );
      }

      await _applyAuthState(authPayload);
      await _startFreshLoginSession();
      unawaited(_hydrateProfileFromSession());
      return ApiResponse(
        success: true,
        data: {
          'user': _user,
          'profile': _profile,
          'roles': _roles,
          'session': _sessionMap,
        },
      );
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> signUp(
    String email,
    String password, {
    String? fullName,
    String? mobileNo,
  }) async {
    try {
      final normalizedFullName = _normalizedValue(fullName);
      final normalizedMobileNo = _normalizedValue(mobileNo);
      final response = await ApiService.post(
        'api/auth/signup',
        body: {
          'email': email,
          'password': password,
          'full_name': normalizedFullName ?? email.split('@').first,
          if (normalizedMobileNo != null) 'mobile_no': normalizedMobileNo,
        },
      );

      if (!response.success || response.data is! Map<String, dynamic>) {
        return ApiResponse(
          success: false,
          error: response.error ?? 'Sign-up failed.',
        );
      }

      final authPayload = _normalizeAuthPayload(
        response.data as Map<String, dynamic>,
      );
      if (authPayload == null) {
        return ApiResponse(
          success: false,
          error: 'Sign-up succeeded, but session payload was missing.',
        );
      }

      await _applyAuthState(authPayload);
      await _syncSignedUpProfile(
        fullName: normalizedFullName,
        mobileNo: normalizedMobileNo,
      );
      await _hydrateProfileFromSession();
      await _startFreshLoginSession();
      return ApiResponse(
        success: true,
        data: {
          'user': _user,
          'profile': _profile,
          'roles': _roles,
          'session': _sessionMap,
        },
      );
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> forgotPassword(String email, {String? redirectTo}) async {
    try {
      final response = await ApiService.post(
        'api/auth/forgot-password',
        body: {
          'email': email,
          if (redirectTo != null && redirectTo.trim().isNotEmpty)
            'redirect_to': redirectTo.trim(),
        },
      );

      if (!response.success) {
        return ApiResponse(
          success: false,
          error: response.error ?? 'Failed to send reset link.',
        );
      }

      return ApiResponse(success: true, data: response.data);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> sendOtp(String phone) async {
    try {
      debugPrint('HealthTribe AuthProvider: sendOtp called with phone=$phone');
      final authResponse = await _sendAuthOtp(phone);
      debugPrint(
        'HealthTribe AuthProvider: _sendAuthOtp success=${authResponse.success}, statusCode=${authResponse.statusCode}, error=${authResponse.error}',
      );
      if (authResponse.success) {
        return ApiResponse(success: true, data: authResponse.data);
      }

      if (_shouldStopOtpFallback(authResponse)) {
        debugPrint(
          'HealthTribe AuthProvider: _shouldStopOtpFallback is true. Stopping.',
        );
        return ApiResponse(
          success: false,
          error: _friendlyOtpError(authResponse) ?? authResponse.error,
          statusCode: authResponse.statusCode,
        );
      }

      debugPrint('HealthTribe AuthProvider: Falling back to _sendMessagingOtp');
      final messagingResponse = await _sendMessagingOtp(phone);
      debugPrint(
        'HealthTribe AuthProvider: _sendMessagingOtp success=${messagingResponse.success}, statusCode=${messagingResponse.statusCode}, error=${messagingResponse.error}',
      );
      if (messagingResponse.success) {
        return ApiResponse(success: true, data: messagingResponse.data);
      }

      final response = _preferredOtpFailure([
        authResponse,
        messagingResponse,
      ], fallbackMessage: 'Failed to send OTP.');

      if (!response.success) {
        return ApiResponse(
          success: false,
          error: response.error ?? 'Failed to send OTP.',
        );
      }

      return ApiResponse(success: true, data: response.data);
    } catch (e) {
      debugPrint('HealthTribe AuthProvider: sendOtp caught exception: $e');
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> verifyOtp(String phone, String token) async {
    final totalTimer = Stopwatch()..start();

    try {
      final otpTimer = Stopwatch()..start();

      final authResponse = await _verifyAuthOtp(phone, token);

      otpTimer.stop();

      debugPrint(
        '[AUTH PERF] verify-otp API: ${otpTimer.elapsedMilliseconds} ms',
      );

      if (authResponse.success) {
        final completeTimer = Stopwatch()..start();

        final result = await _completeOtpLogin(authResponse);

        completeTimer.stop();
        totalTimer.stop();

        debugPrint(
          '[AUTH PERF] completeOtpLogin: '
          '${completeTimer.elapsedMilliseconds} ms',
        );

        debugPrint(
          '[AUTH PERF] TOTAL login: ${totalTimer.elapsedMilliseconds} ms',
        );

        return result;
      }

      if (_shouldStopOtpFallback(authResponse)) {
        return ApiResponse(
          success: false,
          error: _friendlyOtpError(authResponse) ?? authResponse.error,
          statusCode: authResponse.statusCode,
        );
      }

      final messagingResponse = await _verifyMessagingOtp(phone, token);
      if (messagingResponse.success) {
        return await _completeOtpLogin(messagingResponse);
      }

      final response = _preferredOtpFailure([
        authResponse,
        messagingResponse,
      ], fallbackMessage: 'OTP verification failed.');

      return ApiResponse(
        success: false,
        error: response.error ?? 'OTP verification failed.',
      );
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> resendOtp(
    String phone, {
    String retryType = 'sms',
  }) async {
    try {
      final response = await _resendAuthOtp(phone, retryType: retryType);
      if (response.success) {
        return ApiResponse(success: true, data: response.data);
      }

      if (_shouldStopOtpFallback(response)) {
        return ApiResponse(
          success: false,
          error: _friendlyOtpError(response) ?? response.error,
          statusCode: response.statusCode,
        );
      }

      final messagingResponse = await _resendMessagingOtp(
        phone,
        retryType: retryType,
      );
      if (messagingResponse.success) {
        return ApiResponse(success: true, data: messagingResponse.data);
      }

      if (!response.success) {
        return await sendOtp(phone);
      }

      return ApiResponse(success: true, data: response.data);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<void> validateSession() async {
    await _loadSessionMarkers();
    if (await _isLoginSessionExpired()) {
      await ApiService.clearTokens();
      await PushNotificationService.resetRegistrationCache();
      await _clearCachedState();
      _isInitialized = true;
      _clearLocalState(notify: true);
      return;
    }

    final restored = await _restoreCachedState();
    var token = await ApiService.accessToken;
    if (token == null || token.isEmpty) {
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed) {
        token = await ApiService.accessToken;
      }
    }

    if (token == null || token.isEmpty) {
      _isInitialized = true;
      await _clearCachedState();
      _clearLocalState(notify: true);
      return;
    }

    if (restored) {
      _isInitialized = true;
      await ensureLoginExpiryExists();
      notifyListeners();
      unawaited(PushNotificationService.syncTokenIfPossible());
      _syncSessionInBackground();
      return;
    }

    final response = await ApiService.authGet('api/auth/session');
    if (!response.success || response.data is! Map<String, dynamic>) {
      _isInitialized = true;
      final restoredFromUserId = await _restoreStickyStateFromSavedUserId();
      if (!restoredFromUserId) {
        _clearLocalState();
      } else {
        await ensureLoginExpiryExists();
      }
      notifyListeners();
      return;
    }

    await _applyAuthState(response.data as Map<String, dynamic>, notify: false);
    await refreshProfile(notify: false);
    await ensureLoginExpiryExists();
    notifyListeners();
  }

  Future<bool> _restoreStickyStateFromSavedUserId() async {
    final savedUserId = await ApiService.userId;
    final hasSavedUserId = savedUserId != null && savedUserId.isNotEmpty;
    if (!hasSavedUserId) {
      return false;
    }

    _user = {
      'id': savedUserId,
      'email': null,
      'user_metadata': const <String, dynamic>{},
      'session': const <String, dynamic>{},
    };
    _profile = {'id': savedUserId};
    _roles = [];
    _isLoggedIn = true;
    await _cacheAuthState();
    return true;
  }

  Future<void> logout() async {
    if (_ref != null) {
      await _ref?.read(authControllerProvider.notifier).logout();
    } else {
      await ApiService.clearTokens();
      await _clearCachedState();
      _clearLocalState(notify: true);
    }
  }

  // updatePassword(String) removed in v4.2 — /api/auth/update-password is now 410 Gone.
  // Use UserAliasService.requestPasswordChangeOtp() + .changePassword(otp, newPassword)
  // via the ChangePasswordOtpPage screen (lib/login/change_password_otp_page.dart).

  Future<ApiResponse> refreshProfile({bool notify = true}) {
    if (_inFlightProfileRefresh != null) {
      return _inFlightProfileRefresh!;
    }
    _inFlightProfileRefresh = _executeRefreshProfile(notify: notify);
    return _inFlightProfileRefresh!;
  }

  Future<ApiResponse> _executeRefreshProfile({bool notify = true}) async {
    final timer = Stopwatch()..start();
    _profileResolutionState = ProfileResolutionState.loading;
    _profileResolutionError = null;
    if (notify) notifyListeners();

    try {
      final response = await ApiService.authGet('api/users-v2/profile');
      if (!response.success || response.data is! Map<String, dynamic>) {
        _profileResolutionState = ProfileResolutionState.failed;
        _profileResolutionError = response.error ?? 'Failed to fetch profile.';
        if (notify) notifyListeners();
        return ApiResponse(
          success: false,
          error: _profileResolutionError,
          statusCode: response.statusCode,
        );
      }

      final remoteProfile = Map<String, dynamic>.from(response.data as Map);
      if (remoteProfile.isEmpty) {
        _profileResolutionState = ProfileResolutionState.resolved;
        if (notify) notifyListeners();
        return ApiResponse(success: true, data: {'profile': _profile});
      }

      _profile = {...?_profile, ...remoteProfile};

      final resolvedPhone = _firstNonEmptyString([
        remoteProfile['mobile_no'],
        remoteProfile['phone'],
        _profile?['mobile_no'],
        _profile?['phone'],
        _user?['phone'],
      ]);
      final rawRemoteName = _firstNonEmptyString([
        remoteProfile['full_name'],
        remoteProfile['name'],
        remoteProfile['username'],
        remoteProfile['user_name'],
      ]);
      final resolvedName = isGenuineUsername(
        rawRemoteName,
        phone: resolvedPhone,
        userId: _user?['id']?.toString() ?? remoteProfile['id']?.toString(),
      )
          ? rawRemoteName
          : null;
      final rawAvatarUrl = _firstNonEmptyString([
        remoteProfile['avatar_url'],
        _profile?['avatar_url'],
        _user?['avatar_url'],
        _userMetadata['avatar_url'],
      ]);
      final resolvedAvatarUrl = rawAvatarUrl == null
          ? null
          : ApiConstants.normalizeMediaUrl(rawAvatarUrl);
      if (resolvedAvatarUrl != null && resolvedAvatarUrl.isNotEmpty) {
        _profile = {...?_profile, 'avatar_url': resolvedAvatarUrl};
      }

      _user = {
        ...?_user,
        'email': _firstNonEmptyString([remoteProfile['email'], _user?['email']]),
        if (resolvedPhone != null) 'phone': resolvedPhone,
        if (resolvedAvatarUrl != null) 'avatar_url': resolvedAvatarUrl,
        'user_metadata': {
          ..._userMetadata,
          if (resolvedName != null) 'name': resolvedName,
          if (resolvedName != null) 'full_name': resolvedName,
          if (resolvedAvatarUrl != null) 'avatar_url': resolvedAvatarUrl,
          if (resolvedPhone != null) 'phone': resolvedPhone,
        },
      };

      _profileResolutionState = ProfileResolutionState.resolved;
      timer.stop();
      debugPrint('[AUTH PERF] refreshProfile completed in ${timer.elapsedMilliseconds}ms. hasProfileName: $hasProfileName');

      await _cacheAuthState();
      if (notify) {
        notifyListeners();
      }

      return ApiResponse(success: true, data: {'profile': _profile});
    } catch (e) {
      _profileResolutionState = ProfileResolutionState.failed;
      _profileResolutionError = e.toString();
      if (notify) notifyListeners();
      return ApiResponse(success: false, error: e.toString());
    } finally {
      _inFlightProfileRefresh = null;
    }
  }

  Future<ApiResponse> updateProfileDetails({
    String? mobileNo,
    String? fullName,
    String? avatarUrl,
    File? avatarFile,
    bool clearAvatar = false,
    String? bio,
    String? location,
  }) async {
    try {
      final normalizedMobileNo = _normalizedValue(mobileNo);
      final normalizedFullName = _normalizedValue(fullName);
      final normalizedAvatarUrl = _normalizedValue(avatarUrl);
      final normalizedBio = _normalizedValue(bio);
      final normalizedLocation = _normalizedValue(location);
      String? uploadedAvatarUrl;

      if (avatarFile != null) {
        try {
          uploadedAvatarUrl = await _uploadProfileAvatar(avatarFile);
        } catch (error) {
          return ApiResponse(success: false, error: error.toString());
        }
      }

      final resolvedAvatarUrl = uploadedAvatarUrl ?? normalizedAvatarUrl;

      final requestBody = <String, dynamic>{
        if (normalizedMobileNo != null) 'mobile_no': normalizedMobileNo,
        if (normalizedMobileNo != null) 'phone': normalizedMobileNo,
        if (normalizedFullName != null) 'full_name': normalizedFullName,
        if (normalizedFullName != null) 'name': normalizedFullName,
        if (normalizedBio != null) 'bio': normalizedBio,
        if (normalizedBio != null) 'caption': normalizedBio,
        if (normalizedLocation != null) 'location': normalizedLocation,
        if (normalizedLocation != null) 'live_location': normalizedLocation,
        if (normalizedLocation != null) 'current_location': normalizedLocation,
        if (clearAvatar && uploadedAvatarUrl == null) 'avatar_url': null,
        if (!clearAvatar && resolvedAvatarUrl != null)
          'avatar_url': resolvedAvatarUrl,
      };
      final localProfilePatch = <String, dynamic>{
        if (normalizedMobileNo != null) 'mobile_no': normalizedMobileNo,
        if (normalizedMobileNo != null) 'phone': normalizedMobileNo,
        if (normalizedFullName != null) 'full_name': normalizedFullName,
        if (normalizedFullName != null) 'name': normalizedFullName,
        if (normalizedBio != null) 'bio': normalizedBio,
        if (normalizedBio != null) 'caption': normalizedBio,
        if (normalizedLocation != null) 'location': normalizedLocation,
        if (normalizedLocation != null) 'live_location': normalizedLocation,
        if (normalizedLocation != null) 'current_location': normalizedLocation,
        if (clearAvatar && uploadedAvatarUrl == null) 'avatar_url': null,
        if (!clearAvatar && resolvedAvatarUrl != null)
          'avatar_url': resolvedAvatarUrl,
      };

      if (requestBody.isEmpty) {
        return ApiResponse(success: true, data: {'profile': _profile});
      }

      final remoteUpdate = await _updateProfileRemotely(requestBody);
      final canFallbackLocally = _canFallbackToLocalSave(remoteUpdate);

      if (!remoteUpdate.success && !canFallbackLocally) {
        final statusSuffix = remoteUpdate.statusCode == null
            ? ''
            : ' (status ${remoteUpdate.statusCode})';
        return ApiResponse(
          success: false,
          error:
              '${remoteUpdate.error ?? 'Failed to update profile.'}$statusSuffix',
          statusCode: remoteUpdate.statusCode,
        );
      }

      final updatedProfilePayload =
          remoteUpdate.success && remoteUpdate.data is Map
          ? Map<String, dynamic>.from(remoteUpdate.data as Map)
          : <String, dynamic>{};
      final updatedProfile = updatedProfilePayload['profile'] is Map
          ? Map<String, dynamic>.from(updatedProfilePayload['profile'] as Map)
          : updatedProfilePayload;

      _profile = {...?_profile, ...localProfilePatch, ...updatedProfile};

      final refreshedProfile = remoteUpdate.success
          ? await refreshProfile(notify: false)
          : ApiResponse(success: false);
      if (!refreshedProfile.success) {
        final resolvedPhone = _firstNonEmptyString([
          normalizedMobileNo,
          _profile?['mobile_no'],
          _profile?['phone'],
          _user?['phone'],
        ]);
        final resolvedName = _firstNonEmptyString([
          normalizedFullName,
          _profile?['full_name'],
          _profile?['name'],
          _profile?['username'],
          _profile?['user_name'],
          _userMetadata['name'],
          _userMetadata['full_name'],
          _userMetadata['username'],
          _userMetadata['user_name'],
        ]);
        final shouldClearAvatar = clearAvatar && uploadedAvatarUrl == null;
        final resolvedUserAvatar = shouldClearAvatar
            ? null
            : _firstNonEmptyString([
                resolvedAvatarUrl,
                _profile?['avatar_url'],
                _user?['avatar_url'],
              ]);

        _user = {
          ...?_user,
          'email': _firstNonEmptyString([_profile?['email'], _user?['email']]),
          if (resolvedPhone != null) 'phone': resolvedPhone,
          if (shouldClearAvatar) 'avatar_url': null,
          if (!shouldClearAvatar && resolvedUserAvatar != null)
            'avatar_url': resolvedUserAvatar,
          'user_metadata': {
            ..._userMetadata,
            if (resolvedName != null) 'name': resolvedName,
            if (resolvedName != null) 'full_name': resolvedName,
            if (shouldClearAvatar) 'avatar_url': null,
            if (!shouldClearAvatar && resolvedAvatarUrl != null)
              'avatar_url': resolvedAvatarUrl,
            if (resolvedPhone != null) 'phone': resolvedPhone,
          },
        };
      }

      final shouldClearAvatar = clearAvatar && uploadedAvatarUrl == null;
      _user = {
        ...?_user,
        'email': _firstNonEmptyString([_profile?['email'], _user?['email']]),
        if (normalizedMobileNo != null) 'phone': normalizedMobileNo,
        if (shouldClearAvatar) 'avatar_url': null,
        if (!shouldClearAvatar && resolvedAvatarUrl != null)
          'avatar_url': resolvedAvatarUrl,
        'user_metadata': {
          ..._userMetadata,
          if (normalizedFullName != null) 'name': normalizedFullName,
          if (normalizedFullName != null) 'full_name': normalizedFullName,
          if (shouldClearAvatar) 'avatar_url': null,
          if (!shouldClearAvatar && resolvedAvatarUrl != null)
            'avatar_url': resolvedAvatarUrl,
          if (normalizedMobileNo != null) 'phone': normalizedMobileNo,
        },
      };
      if (shouldClearAvatar) {
        _user = {...?_user, 'avatar_url': null};
      }

      if (normalizedFullName != null) {
        await _syncBoardNameWithProfileName(normalizedFullName);
      }

      if (normalizedFullName != null || normalizedMobileNo != null) {
        final uid = _user?['id']?.toString() ?? await ApiService.userId;
        await OnboardingSnapshotStore.instance.clearForAccount(uid);
      }

      await _cacheAuthState();
      notifyListeners();
      return ApiResponse(
        success: true,
        data: {
          'profile': _profile,
          if (canFallbackLocally) 'saved_locally': true,
        },
      );
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> _updateProfileRemotely(
    Map<String, dynamic> requestBody,
  ) async {
    const endpoint = 'api/users-v2/profile';

    final putResponse = await ApiService.authPut(endpoint, body: requestBody);
    if (putResponse.success) {
      return putResponse;
    }

    // Some deployments expose PATCH semantics for profile updates.
    final patchResponse = await ApiService.authPatch(
      endpoint,
      body: requestBody,
    );
    if (patchResponse.success) {
      return patchResponse;
    }

    if (!_isRetriableProfileUpdateStatus(patchResponse.statusCode)) {
      return patchResponse;
    }

    return patchResponse.error == null && putResponse.error != null
        ? putResponse
        : patchResponse;
  }

  bool _isRetriableProfileUpdateStatus(int? statusCode) {
    return statusCode == 400 ||
        statusCode == 404 ||
        statusCode == 405 ||
        statusCode == 422 ||
        statusCode == 501;
  }

  bool _canFallbackToLocalSave(ApiResponse response) {
    if (response.success) return false;
    final status = response.statusCode;
    if (status == 404 || status == 405 || status == 501) return true;

    final message = (response.error ?? '').toLowerCase();
    return message.contains('not found') ||
        message.contains('not implemented') ||
        message.contains('method not allowed') ||
        message.contains('no fields to update');
  }

  Future<void> _syncBoardNameWithProfileName(String fullName) async {
    final trimmedName = fullName.trim();
    if (trimmedName.isEmpty) return;

    try {
      final board = await BoardService.getMyBoard();
      final currentBoardName = board.profile.name.trim();

      if (currentBoardName != trimmedName) {
        await BoardService.updateProfile(
          name: trimmedName,
          year: board.profile.year,
          progress: board.profile.progress,
          achievementBadge: board.profile.achievementBadge,
        );
      }

      await BoardService.clearMyBoardCache();
    } catch (_) {
      // Keep profile updates successful even if board sync is unavailable.
    }
  }

  Future<String> _uploadProfileAvatar(File file) async {
    final filename = path.basename(file.path).trim();
    final safeFilename = filename.isNotEmpty
        ? filename
        : 'avatar_${DateTime.now().millisecondsSinceEpoch}.jpg';

    String? snapshotUploadError;
    try {
      final upload = await SnapshotService.requestUploadUrl(safeFilename);
      await SnapshotService.uploadFile(file: file, uploadUrl: upload.uploadUrl);
      final uploadedUrl = upload.fileUrl.trim();
      if (uploadedUrl.isNotEmpty) {
        return uploadedUrl;
      }
      snapshotUploadError =
          'Snapshot upload returned an empty public URL for avatar.';
    } catch (error) {
      snapshotUploadError = error.toString();
    }

    try {
      final boardUploadedUrl = await BoardService.uploadBackground(file);
      final cleanedUrl = boardUploadedUrl.trim();
      if (cleanedUrl.isNotEmpty) {
        return cleanedUrl;
      }
      throw 'Board upload returned an empty public URL for avatar.';
    } catch (boardError) {
      throw 'Failed to upload profile photo. '
          'Snapshot upload error: $snapshotUploadError. '
          'Board upload error: $boardError';
    }
  }

  Future<void> _applyAuthState(
    Map<String, dynamic> payload, {
    bool notify = true,
  }) async {
    final normalizedPayload = _normalizeAuthPayload(payload) ?? payload;
    final user = _asMap(normalizedPayload['user']);
    final session = _asMap(normalizedPayload['session']);
    final profile = _asMap(normalizedPayload['profile']);
    final roles = _extractRoles(normalizedPayload['roles']);
    final profileOptions = normalizedPayload['profile_options'] is List
        ? normalizedPayload['profile_options'] as List
        : const [];
    final firstProfileOption =
        profileOptions.isNotEmpty && profileOptions.first is Map
        ? Map<String, dynamic>.from(profileOptions.first as Map)
        : <String, dynamic>{};
    final resolvedPhone = _firstNonEmptyString([
      firstProfileOption['mobile_no'],
      firstProfileOption['phone'],
      user['phone'],
      user['mobile'],
      user['mobile_no'],
      _user?['phone'],
      _profile?['mobile_no'],
      _profile?['phone'],
      _userMetadata['phone'],
      _userMetadata['mobile'],
      _userMetadata['mobile_no'],
    ]);
    final userId =
        _firstNonEmptyString([
          user['id'],
          profile['id'],
          normalizedPayload['user_id'],
          normalizedPayload['userId'],
        ]) ??
        '';

    final rawIncomingName = _firstNonEmptyString([
      firstProfileOption['full_name'],
      firstProfileOption['username'],
      firstProfileOption['user_name'],
      profile['full_name'],
      profile['username'],
      profile['user_name'],
      user['full_name'],
      user['username'],
      user['user_name'],
      if (isGenuineUsername(profile['name'], phone: resolvedPhone, userId: userId))
        profile['name'],
      if (isGenuineUsername(user['name'], phone: resolvedPhone, userId: userId))
        user['name'],
      normalizedPayload['full_name'],
      normalizedPayload['username'],
    ]);
    final resolvedName = isGenuineUsername(
      rawIncomingName,
      phone: resolvedPhone,
      userId: userId,
    )
        ? rawIncomingName
        : null;
    final accessToken =
        _firstNonEmptyString([
          session['access_token'],
          session['accessToken'],
          session['token'],
          session['jwt'],
          normalizedPayload['access_token'],
          normalizedPayload['accessToken'],
          normalizedPayload['token'],
          normalizedPayload['jwt'],
        ]) ??
        '';
    final refreshToken = _firstNonEmptyString([
      session['refresh_token'],
      session['refreshToken'],
      normalizedPayload['refresh_token'],
      normalizedPayload['refreshToken'],
    ]);
    final normalizedSession = session.isNotEmpty
        ? session
        : <String, dynamic>{
            if (accessToken.isNotEmpty) 'access_token': accessToken,
            if (refreshToken != null) 'refresh_token': refreshToken,
          };

    final tokenTimer = Stopwatch()..start();

    if (accessToken.isNotEmpty) {
      await ApiService.saveTokens(accessToken, refreshToken, userId: userId);
    }

    tokenTimer.stop();
    debugPrint('[AUTH PERF] saveTokens: ${tokenTimer.elapsedMilliseconds} ms');

    _roles = roles;
    _profile = profile.isNotEmpty
        ? profile
        : {
            'id': userId,
            'email': user['email'],
            if (resolvedName != null) 'name': resolvedName,
            if (resolvedName != null) 'full_name': resolvedName,
            'avatar_url': user['avatar_url'],
            if (resolvedPhone != null) 'mobile_no': resolvedPhone,
          };
    if (resolvedPhone != null &&
        (_profile?['mobile_no']?.toString().trim().isEmpty ?? true)) {
      _profile = {...?_profile, 'mobile_no': resolvedPhone};
    }
    if (resolvedName != null &&
        (_profile?['name']?.toString().trim().isEmpty ?? true) &&
        (_profile?['full_name']?.toString().trim().isEmpty ?? true)) {
      _profile = {
        ...?_profile,
        'name': resolvedName,
        'full_name': resolvedName,
      };
    }
    _user = {
      'id': userId,
      'email': user['email'] ?? _profile?['email'],
      'phone': resolvedPhone,
      'user_metadata': {
        'name': resolvedName,
        'full_name': resolvedName,
        'avatar_url': _profile?['avatar_url'],
        if (resolvedPhone != null) 'phone': resolvedPhone,
      },
      'session': normalizedSession,
    };
    _isLoggedIn = true;
    _isInitialized = true;
    unawaited(_cacheAuthState());
    unawaited(PushNotificationService.syncTokenIfPossible());

    final currentState = _ref?.read(authControllerProvider);
    if (currentState is! Authenticated && currentState is! Refreshing) {
      _ref?.read(authControllerProvider.notifier).markAuthenticated();
    }

    if (notify) {
      notifyListeners();
    }
  }

  Future<void> _syncSessionInBackground() async {
    if (await _isLoginSessionExpired()) {
      await logout();
      return;
    }
    await _hydrateProfileFromSession();
  }

  Future<void> _syncSignedUpProfile({
    String? fullName,
    String? mobileNo,
  }) async {
    final updateBody = <String, dynamic>{
      if (fullName != null) 'full_name': fullName,
      if (mobileNo != null) 'mobile_no': mobileNo,
    };

    if (updateBody.isEmpty) return;

    _profile = {...?_profile, ...updateBody};
    _user = {
      ...?_user,
      'user_metadata': {
        ..._userMetadata,
        if (fullName != null) 'name': fullName,
        if (fullName != null) 'full_name': fullName,
      },
    };
    await _cacheAuthState();
    final uid = _user?['id']?.toString() ?? await ApiService.userId;
    await OnboardingSnapshotStore.instance.clearForAccount(uid);
    notifyListeners();

    await ApiService.authPut('api/users-v2/profile', body: updateBody);
  }

  Future<void>? _inFlightSessionHydration;

  Future<void> _hydrateProfileFromSession({bool notify = true}) {
    if (_inFlightSessionHydration != null) {
      return _inFlightSessionHydration!;
    }
    _inFlightSessionHydration = _executeHydrateProfileFromSession(notify: notify);
    return _inFlightSessionHydration!;
  }

  Future<void> _executeHydrateProfileFromSession({bool notify = true}) async {
    try {
      if (await _isLoginSessionExpired()) {
        await logout();
        return;
      }
      var didApplySession = false;
      final response = await ApiService.authGet('api/auth/session');
      if (response.success && response.data is Map<String, dynamic>) {
        await _applyAuthState(
          response.data as Map<String, dynamic>,
          notify: false,
        );
        didApplySession = true;
      }

      final profileRefresh = await refreshProfile(notify: false);
      final didRefreshProfile = profileRefresh.success;

      // If cached profile was already present and profileRefresh failed due to network/server,
      // preserve the resolved status from cache so the user is not deadlocked.
      if (!didRefreshProfile && (_profile == null || _profile!.isEmpty)) {
        _profileResolutionState = ProfileResolutionState.failed;
        _profileResolutionError = profileRefresh.error ?? 'Failed to fetch profile.';
      }

      if (notify) {
        notifyListeners();
      }
    } catch (e) {
      if (_profile == null || _profile!.isEmpty) {
        _profileResolutionState = ProfileResolutionState.failed;
        _profileResolutionError = e.toString();
      }
      if (notify) notifyListeners();
    } finally {
      _inFlightSessionHydration = null;
    }
  }

  Future<void> _cacheAuthState() async {
    final payload = jsonEncode({
      'user': _user ?? const <String, dynamic>{},
      'profile': _profile ?? const <String, dynamic>{},
      'roles': _roles,
    });
    await _safeWrite(_authStateCacheKey, payload);
  }

  Future<bool> _restoreCachedState({
    bool skipExpiryCheck = false,
    String? knownUserId,
  }) async {
    if (!skipExpiryCheck && await _isLoginSessionExpired()) {
      await logout();
      return false;
    }

    // New combined cache format.
    final bundleRaw = await _safeRead(_authStateCacheKey);

    if (bundleRaw != null && bundleRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(bundleRaw);

        if (decoded is Map) {
          final bundle = Map<String, dynamic>.from(decoded);

          final cachedUser = _asMap(bundle['user']);
          final currentUserId = knownUserId ?? await ApiService.userId;
          if (currentUserId != null &&
              currentUserId.isNotEmpty &&
              cachedUser['id'] != null &&
              cachedUser['id'] != currentUserId) {
            // Stale cache from a previous account; discard.
            await _clearCachedState();
            return false;
          }
          _user = cachedUser;

          final profile = _asMap(bundle['profile']);
          _profile = profile.isEmpty ? null : profile;

          final rawRoles = bundle['roles'];
          _roles = rawRoles is List
              ? rawRoles.map((role) => role.toString()).toList()
              : <String>[];

          _isLoggedIn = true;
          if (_profile != null && _profile!.isNotEmpty) {
            _profileResolutionState = ProfileResolutionState.resolved;
            _profileResolutionError = null;
          }
          return true;
        }
      } catch (_) {
        // Fall through to legacy cache below.
      }
    }

    // Legacy cache format for existing installations.
    final userRaw = await _safeRead(_userCacheKey);
    final profileRaw = await _safeRead(_profileCacheKey);
    final rolesRaw = await _safeRead(_rolesCacheKey);

    if (userRaw == null || userRaw.isEmpty) {
      return false;
    }

    try {
      _user = _asMap(jsonDecode(userRaw));

      _profile = profileRaw == null || profileRaw.isEmpty
          ? null
          : _asMap(jsonDecode(profileRaw));

      final decodedRoles = rolesRaw == null || rolesRaw.isEmpty
          ? const <dynamic>[]
          : jsonDecode(rolesRaw) as List<dynamic>;

      _roles = decodedRoles.map((role) => role.toString()).toList();

      _isLoggedIn = true;
      if (_profile != null && _profile!.isNotEmpty) {
        _profileResolutionState = ProfileResolutionState.resolved;
        _profileResolutionError = null;
      }

      // Migrate legacy cache in the background.
      unawaited(_cacheAuthState());

      return true;
    } catch (_) {
      await _clearCachedState();
      return false;
    }
  }

  Future<void> _clearCachedState() async {
    await _safeDelete(_userCacheKey);
    await _safeDelete(_profileCacheKey);
    await _safeDelete(_rolesCacheKey);
    await _safeDelete(_loginSessionKey);
    await _safeDelete(_loginExpiresAtKey);
    await _safeDelete(_authStateCacheKey);
    // await _safeDelete(_exploreIntroShownSessionKey);
    _loginSessionId = null;
    // _exploreIntroShownSessionId = null;
  }

  // bool consumeExploreIntroAnimation() {
  //   final sessionId = _loginSessionId;
  //   if (!_isLoggedIn || sessionId == null || sessionId.isEmpty) {
  //     return false;
  //   }
  //
  //   if (_exploreIntroShownSessionId == sessionId) {
  //     return false;
  //   }
  //
  //   _exploreIntroShownSessionId = sessionId;
  //   unawaited(_safeWrite(_exploreIntroShownSessionKey, sessionId));
  //   return true;
  // }

  Future<void> _loadSessionMarkers() async {
    _loginSessionId = await _safeRead(_loginSessionKey);
    // _exploreIntroShownSessionId =
    //     await _safeRead(_exploreIntroShownSessionKey);
  }

  Future<void> _startFreshLoginSession() async {
    final userId =
        _user?['id']?.toString() ?? _profile?['id']?.toString() ?? 'user';

    final sessionId = '$userId-${DateTime.now().millisecondsSinceEpoch}';

    _loginSessionId = sessionId;
    // _exploreIntroShownSessionId = null;

    await Future.wait([
      _safeWrite(_loginSessionKey, sessionId),
      _writeLoginExpiry(DateTime.now().add(_loginSessionDuration)),
    ]);

    // await _safeDelete(_exploreIntroShownSessionKey);
  }

  Future<bool> _isLoginSessionExpired() async {
    final rawExpiry = await _safeRead(_loginExpiresAtKey);
    if (rawExpiry == null || rawExpiry.trim().isEmpty) {
      return false;
    }

    final expiresAt = DateTime.tryParse(rawExpiry);
    if (expiresAt == null) {
      await _safeDelete(_loginExpiresAtKey);
      return false;
    }

    final adjustedNow = DateTime.now().toUtc().add(TokenVault.drift);
    return !adjustedNow.isBefore(expiresAt.toUtc());
  }

  Future<void> ensureLoginExpiryExists() async {
    if (!_isLoggedIn) return;

    // Slide the login session duration forward by 30 days.
    await _writeLoginExpiry(DateTime.now().add(_loginSessionDuration));
  }

  Future<void> _writeLoginExpiry(DateTime expiresAt) {
    return _safeWrite(_loginExpiresAtKey, expiresAt.toUtc().toIso8601String());
  }

  List<String> _extractRoles(dynamic rawRoles) {
    if (rawRoles is List) {
      return rawRoles.map((role) => role.toString()).toList();
    }
    if (rawRoles is Map<String, dynamic>) {
      return _extractRoles(rawRoles['roles'] ?? rawRoles['role']);
    }
    if (rawRoles is String && rawRoles.isNotEmpty) {
      return [rawRoles];
    }
    return [];
  }

  Map<String, dynamic> get _userMetadata {
    final metadata = _user?['user_metadata'];
    if (metadata is Map<String, dynamic>) {
      return metadata;
    }
    if (metadata is Map) {
      return Map<String, dynamic>.from(metadata);
    }
    return {};
  }

  Map<String, dynamic> get _sessionMap => _asMap(_user?['session']);

  Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return {};
  }

  String? _normalizedValue(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  String _normalizedOtpPhone(String phone) {
    return phone.replaceAll(RegExp(r'[^0-9]'), '');
  }

  String _normalizedOtpPhoneE164(String phone) {
    final digits = _normalizedOtpPhone(phone);
    return digits.isEmpty ? digits : '+$digits';
  }

  String _normalizedOtpPhoneNational(String phone) {
    final digits = _normalizedOtpPhone(phone);
    if (digits.length <= 10) return digits;
    return digits.substring(digits.length - 10);
  }

  List<String> _messagingOtpPhoneCandidates(String phone) {
    final digitsOnly = _normalizedOtpPhone(phone);
    final e164 = _normalizedOtpPhoneE164(phone);
    if (digitsOnly.isEmpty) return [];
    if (digitsOnly == e164) return [digitsOnly];
    return [digitsOnly, e164];
  }

  List<String> _authOtpPhoneCandidates(String phone) {
    final digitsOnly = _normalizedOtpPhone(phone);
    final national = _normalizedOtpPhoneNational(phone);
    final e164 = _normalizedOtpPhoneE164(phone);
    if (digitsOnly.isEmpty) return [];
    return <String>{national, digitsOnly, e164}.where((value) {
      return value.isNotEmpty;
    }).toList();
  }

  bool _shouldRetryOtpWithAlternatePhone(ApiResponse response) {
    final message = (response.error ?? '').toLowerCase();
    return message.contains('unsupported mobile number') ||
        message.contains('invalid phone') ||
        message.contains('invalid mobile') ||
        message.contains('unsupported phone');
  }

  Future<ApiResponse> _sendMessagingOtp(String phone) {
    return _postOtpWithPhoneFallback(
      'api/messaging/otp/send',
      phoneCandidates: _messagingOtpPhoneCandidates(phone),
      bodyBuilder: (candidate) => {'mobile': candidate},
    );
  }

  Future<ApiResponse> _sendAuthOtp(String phone) {
    return _postOtpWithPhoneFallback(
      'api/auth/send-otp',
      phoneCandidates: _authOtpPhoneCandidates(phone),
      bodyBuilder: (candidate) => {'mobile': candidate},
    );
  }

  Future<ApiResponse> _verifyMessagingOtp(String phone, String token) {
    return _postOtpWithPhoneFallback(
      'api/messaging/otp/verify',
      phoneCandidates: _messagingOtpPhoneCandidates(phone),
      bodyBuilder: (candidate) => {'mobile': candidate, 'otp': token},
    );
  }

  Future<ApiResponse> _verifyAuthOtp(String phone, String token) {
    return _postOtpWithPhoneFallback(
      'api/auth/verify-otp',
      phoneCandidates: _authOtpPhoneCandidates(phone),
      bodyBuilder: (candidate) => {'mobile': candidate, 'otp': token},
    );
  }

  Future<ApiResponse> _resendMessagingOtp(
    String phone, {
    required String retryType,
  }) {
    return _postOtpWithPhoneFallback(
      'api/messaging/otp/resend',
      phoneCandidates: _messagingOtpPhoneCandidates(phone),
      bodyBuilder: (candidate) => {'mobile': candidate, 'retrytype': retryType},
    );
  }

  Future<ApiResponse> _resendAuthOtp(
    String phone, {
    required String retryType,
  }) {
    return _postOtpWithPhoneFallback(
      'api/auth/resend-otp',
      phoneCandidates: _authOtpPhoneCandidates(phone),
      bodyBuilder: (candidate) => {'mobile': candidate},
    );
  }

  Future<ApiResponse> _completeOtpLogin(ApiResponse response) async {
    if (!response.success || response.data is! Map) {
      return ApiResponse(
        success: false,
        error: response.error ?? 'OTP verification failed.',
      );
    }

    final payload = Map<String, dynamic>.from(response.data as Map);
    final authPayload = _normalizeAuthPayload(payload);

    if (authPayload == null) {
      return ApiResponse(
        success: false,
        error: 'OTP verified, but session payload was missing.',
      );
    }

    final applyTimer = Stopwatch()..start();
    await _applyAuthState(authPayload);
    applyTimer.stop();

    debugPrint(
      '[AUTH PERF] applyAuthState: ${applyTimer.elapsedMilliseconds} ms',
    );

    unawaited(_startFreshLoginSession());

    final rawProfile = _asMap(payload['profile']);
    final rawProfileOptions = payload['profile_options'] is List
        ? (payload['profile_options'] as List)
        : const [];
    final requiresProfileSelection =
        payload['requires_profile_selection'] == true;

    final currentUserId =
        _user?['id']?.toString() ?? _profile?['id']?.toString() ?? '';
    final hasSingleProfileOption =
        rawProfileOptions.length == 1 &&
        rawProfileOptions.first is Map &&
        !requiresProfileSelection;
    final singleOption = hasSingleProfileOption
        ? Map<String, dynamic>.from(rawProfileOptions.first as Map)
        : null;

    final singleOptionBelongsToUser = singleOption != null &&
        (singleOption['id'] == null ||
            singleOption['id'].toString().isEmpty ||
            currentUserId.isEmpty ||
            singleOption['id'].toString() == currentUserId);

    // Conclusive Decision 1: Genuine persisted username exists in session/profile
    if (hasProfileName) {
      _profileResolutionState = ProfileResolutionState.resolved;
      _profileResolutionError = null;
      debugPrint(
        '[AUTH PERF] Definitive genuine username in OTP response ($profileName). '
        'Skipping redundant GET. hasProfileName: true',
      );
      notifyListeners();
    }
    // Conclusive Decision 2: Single verified profile option belongs to authenticated user with null full_name
    else if (singleOptionBelongsToUser &&
        (singleOption.containsKey('full_name') &&
            (singleOption['full_name'] == null ||
                singleOption['full_name'].toString().trim().isEmpty)) &&
        (rawProfile['full_name'] == null ||
            rawProfile['full_name'].toString().trim().isEmpty)) {
      _profileResolutionState = ProfileResolutionState.resolved;
      _profileResolutionError = null;
      debugPrint(
        '[AUTH PERF] Definitive profile in OTP response with no saved username (full_name is null). '
        'Skipping redundant GET. hasProfileName: false',
      );
      notifyListeners();
    }
    // Conclusive Decision 3: Profile explicitly contains full_name: null
    else if (rawProfile.isNotEmpty &&
        rawProfile.containsKey('full_name') &&
        (rawProfile['full_name'] == null ||
            rawProfile['full_name'].toString().trim().isEmpty) &&
        !requiresProfileSelection) {
      _profileResolutionState = ProfileResolutionState.resolved;
      _profileResolutionError = null;
      debugPrint(
        '[AUTH PERF] Definitive raw profile with null full_name. '
        'Skipping redundant GET. hasProfileName: false',
      );
      notifyListeners();
    }
    // Ambiguous OTP response: fetch authenticated profile once before routing
    else {
      final profileTimer = Stopwatch()..start();
      await refreshProfile(notify: true);
      profileTimer.stop();
      debugPrint(
        '[AUTH PERF] Ambiguous profile in OTP response. Profile resolution completed in '
        '${profileTimer.elapsedMilliseconds} ms. hasProfileName: $hasProfileName',
      );
    }

    return ApiResponse(
      success: true,
      data: {
        'user': _user,
        'profile': _profile,
        'roles': _roles,
        'session': _sessionMap,
      },
    );
  }

  Future<ApiResponse> _postOtpWithPhoneFallback(
    String path, {
    required List<String> phoneCandidates,
    required Map<String, dynamic> Function(String candidate) bodyBuilder,
  }) async {
    ApiResponse? lastResponse;
    final candidates = phoneCandidates;
    debugPrint(
      'HealthTribe AuthProvider: _postOtpWithPhoneFallback path=$path, candidates=$candidates',
    );

    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      debugPrint(
        'HealthTribe AuthProvider: Trying candidate=$candidate on path=$path',
      );
      final response = await ApiService.post(
        path,
        body: bodyBuilder(candidate),
      );
      debugPrint(
        'HealthTribe AuthProvider: Path=$path candidate=$candidate response success=${response.success}, statusCode=${response.statusCode}, error=${response.error}',
      );

      if (response.success) {
        return response;
      }

      lastResponse = response;
      final canRetry =
          i < candidates.length - 1 &&
          _shouldRetryOtpWithAlternatePhone(response);
      debugPrint('HealthTribe AuthProvider: canRetry=$canRetry');
      if (!canRetry) {
        break;
      }
    }

    return lastResponse ??
        ApiResponse(success: false, error: 'Failed to process OTP request.');
  }

  ApiResponse _preferredOtpFailure(
    List<ApiResponse> responses, {
    required String fallbackMessage,
  }) {
    ApiResponse? bestResponse;
    var bestScore = -1;

    for (final response in responses) {
      final score = _otpFailurePriority(response);
      if (score <= bestScore) {
        continue;
      }

      bestScore = score;
      bestResponse = response;
    }

    final normalizedError = _friendlyOtpError(bestResponse);
    return ApiResponse(
      success: false,
      data: bestResponse?.data,
      error: normalizedError ?? fallbackMessage,
      statusCode: bestResponse?.statusCode,
    );
  }

  int _otpFailurePriority(ApiResponse response) {
    final message = (response.error ?? '').trim().toLowerCase();
    if (message.isEmpty) {
      return 0;
    }
    if (_isOtpProviderConfigurationError(message)) {
      return 5;
    }
    if (message.contains('invalid') && message.contains('otp')) {
      return 4;
    }
    if (message.contains('rate limit') || message.contains('too many')) {
      return 3;
    }
    if (message.contains('invalid phone') ||
        message.contains('invalid mobile')) {
      return 2;
    }
    return 1;
  }

  String? _friendlyOtpError(ApiResponse? response) {
    final message = (response?.error ?? '').trim();
    if (message.isEmpty) {
      return null;
    }

    final lower = message.toLowerCase();
    if (_isOtpProviderConfigurationError(lower)) {
      return 'OTP delivery is blocked by the backend SMS provider right now. Please use a verified test number or update the provider configuration.';
    }

    return message;
  }

  bool _isOtpProviderConfigurationError(String message) {
    return message.contains('error sending confirmation otp to provider') ||
        message.contains('phone number is unverified') ||
        message.contains('msg91_authkey not configured') ||
        message.contains('msg91_otp_template_id not configured') ||
        message.contains('phone auth secret not configured') ||
        message.contains(
          'trial accounts cannot send messages to unverified numbers',
        );
  }

  bool _shouldStopOtpFallback(ApiResponse response) {
    final message = (response.error ?? '').toLowerCase();
    return (response.statusCode != null && response.statusCode! >= 500) ||
        _isOtpProviderConfigurationError(message);
  }

  void _clearLocalState({bool notify = false}) {
    _isLoggedIn = false;
    _user = null;
    _profile = null;
    _roles = [];
    _profileResolutionState = ProfileResolutionState.unresolved;
    _profileResolutionError = null;
    _inFlightProfileRefresh = null;
    if (notify) {
      notifyListeners();
    }
  }

  Map<String, dynamic>? _normalizeAuthPayload(Map<String, dynamic> payload) {
    final normalized = _normalizeAuthPayloadFromNode(payload);
    if (normalized != null) {
      return normalized;
    }

    for (final value in payload.values) {
      if (value is Map) {
        final nested = _normalizeAuthPayload(_asMap(value));
        if (nested != null) {
          return nested;
        }
      } else if (value is List) {
        for (final item in value) {
          if (item is! Map) continue;
          final nested = _normalizeAuthPayload(_asMap(item));
          if (nested != null) {
            return nested;
          }
        }
      }
    }

    return null;
  }

  Map<String, dynamic>? _normalizeAuthPayloadFromNode(
    Map<String, dynamic> node,
  ) {
    final user = _asMap(node['user']);
    final profile = _asMap(node['profile']);
    final session = _asMap(node['session']);
    final profileOptions = node['profile_options'] is List
        ? node['profile_options'] as List
        : const [];

    final firstProfileOption =
        profileOptions.isNotEmpty && profileOptions.first is Map
        ? Map<String, dynamic>.from(profileOptions.first as Map)
        : <String, dynamic>{};

    final accessToken = _firstNonEmptyString([
      session['access_token'],
      session['accessToken'],
      session['token'],
      session['jwt'],
      node['access_token'],
      node['accessToken'],
      node['token'],
      node['auth_token'],
      node['jwt'],
    ]);
    if (accessToken == null) {
      return null;
    }

    final refreshToken = _firstNonEmptyString([
      session['refresh_token'],
      session['refreshToken'],
      node['refresh_token'],
      node['refreshToken'],
    ]);

    final userId = _firstNonEmptyString([
      user['id'],
      profile['id'],
      node['user_id'],
      node['userId'],
      node['id'],
    ]);
    final phone = _firstNonEmptyString([
      user['phone'],
      user['mobile'],
      user['mobile_no'],
      profile['mobile_no'],
      node['phone'],
      node['mobile'],
      node['mobile_no'],
    ]);
    final name = _firstNonEmptyString([
      firstProfileOption['full_name'],
      firstProfileOption['username'],
      firstProfileOption['user_name'],
      user['full_name'],
      user['username'],
      user['user_name'],
      profile['full_name'],
      profile['username'],
      profile['user_name'],
      node['full_name'],
      node['username'],
      node['user_name'],
      if (isGenuineUsername(profile['name'], phone: phone, userId: userId))
        profile['name'],
      if (isGenuineUsername(user['name'], phone: phone, userId: userId))
        user['name'],
      if (isGenuineUsername(node['name'], phone: phone, userId: userId))
        node['name'],
    ]);

    final normalizedUser = <String, dynamic>{
      ...user,
      if (user.isEmpty && userId != null) 'id': userId,
      if (user.isEmpty && phone != null) 'phone': phone,
    };
    if (name != null &&
        _firstNonEmptyString([
              normalizedUser['name'],
              normalizedUser['full_name'],
              normalizedUser['username'],
              normalizedUser['user_name'],
            ]) ==
            null) {
      normalizedUser['name'] = name;
      normalizedUser['full_name'] = name;
    }

    final normalizedProfile = <String, dynamic>{
      ...profile,
      if (profile.isEmpty && userId != null) 'id': userId,
      if (profile.isEmpty && phone != null) 'mobile_no': phone,
    };
    if (name != null &&
        _firstNonEmptyString([
              normalizedProfile['name'],
              normalizedProfile['full_name'],
              normalizedProfile['username'],
              normalizedProfile['user_name'],
            ]) ==
            null) {
      normalizedProfile['name'] = name;
      normalizedProfile['full_name'] = name;
    }

    return {
      'user': normalizedUser,
      'session': {
        'access_token': accessToken,
        if (refreshToken != null) 'refresh_token': refreshToken,
      },
      if (normalizedProfile.isNotEmpty) 'profile': normalizedProfile,
      if (firstProfileOption.isNotEmpty)
        'profile_options': [firstProfileOption],
      'roles': node['roles'],
    };
  }

  String? _firstNonEmptyString(List<dynamic> values) {
    for (final value in values) {
      if (value == null) continue;
      final normalized = value.toString().trim();
      if (normalized.isNotEmpty) {
        return normalized;
      }
    }
    return null;
  }

  @visibleForTesting
  Future<void> applyAuthStateForTesting(Map<String, dynamic> payload) =>
      _applyAuthState(payload);

  @visibleForTesting
  Future<ApiResponse> completeOtpLoginForTesting(ApiResponse response) =>
      _completeOtpLogin(response);
}
