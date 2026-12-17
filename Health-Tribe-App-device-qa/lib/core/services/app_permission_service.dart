import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppPermissionService {
  const AppPermissionService._();

  static const String _prefStartupPermissionsPrompted = 'app_startup_permissions_prompted_v1';
  static Future<void>? _inFlightStartupRequest;

  /// Proactively requests Notification and Location permissions on app cold-start.
  /// Runs once per installation unless [force] is true, ensuring users are never spammed.
  /// Uses single-flight deduplication so concurrent callers share one operation.
  static Future<void> requestStartupPermissions({bool force = false}) {
    final existing = _inFlightStartupRequest;
    if (existing != null) return existing;

    final future = _performStartupPermissions(force: force).whenComplete(() {
      _inFlightStartupRequest = null;
    });
    _inFlightStartupRequest = future;
    return future;
  }

  static Future<void> _performStartupPermissions({bool force = false}) async {
    if (kIsWeb) return;
    if (!Platform.isAndroid && !Platform.isIOS) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!force && (prefs.getBool(_prefStartupPermissionsPrompted) ?? false)) {
        return;
      }

      // 1. Proactively request notifications on startup (Android 13+ & iOS)
      final notifStatus = await Permission.notification.status;
      if (!notifStatus.isGranted && !notifStatus.isPermanentlyDenied) {
        await Permission.notification.request();
      }

      // Small pause between dialogs so OS handles transition cleanly
      await Future.delayed(const Duration(milliseconds: 350));

      // 2. Proactively request location on startup
      final locStatus = await Permission.location.status;
      if (!locStatus.isGranted && !locStatus.isPermanentlyDenied) {
        await Permission.location.request();
      }

      await prefs.setBool(_prefStartupPermissionsPrompted, true);
    } catch (e) {
      debugPrint('[AppPermissionService] Startup permissions request error: $e');
    }
  }

  static Future<bool> requestCamera() => _request(Permission.camera);

  static Future<bool> requestGalleryImages() async {
    // Android uses the system Photo Picker through image_picker.
    // No broad photo/storage permission should be requested.
    if (!kIsWeb && Platform.isAndroid) {
      return true;
    }

    final photosStatus = await Permission.photos.status;
    if (_isAllowed(photosStatus)) return true;

    final photosRequest = await Permission.photos.request();
    if (_isAllowed(photosRequest)) return true;

    if (_needsSettings(photosRequest)) {
      await openAppSettings();
    }

    return false;
  }

  static Future<bool> requestGalleryVideos() async {
    // Android uses the system Photo Picker through image_picker.
    // No broad video/storage permission should be requested.
    if (!kIsWeb && Platform.isAndroid) {
      return true;
    }

    final videosStatus = await Permission.videos.status;
    if (_isAllowed(videosStatus)) return true;

    final videosRequest = await Permission.videos.request();
    if (_isAllowed(videosRequest)) return true;

    if (_needsSettings(videosRequest)) {
      await openAppSettings();
    }

    return false;
  }

  static Future<bool> requestMicrophone() => _request(Permission.microphone);

  static Future<bool> requestMicrophoneWithoutSettings() async {
    final currentStatus = await Permission.microphone.status;
    if (_isAllowed(currentStatus)) return true;

    final requestedStatus = await Permission.microphone.request();
    return _isAllowed(requestedStatus);
  }

  static Future<bool> requestLocation() => _request(Permission.location);

  static Future<bool> requestBluetoothScanConnect() async {
    final scanAllowed = await _request(Permission.bluetoothScan);
    if (!scanAllowed) return false;
    return _request(Permission.bluetoothConnect);
  }

  static Future<bool> _request(Permission permission) async {
    final currentStatus = await permission.status;
    if (_isAllowed(currentStatus)) return true;

    final requestedStatus = await permission.request();
    if (_isAllowed(requestedStatus)) return true;

    if (_needsSettings(requestedStatus)) {
      await openAppSettings();
    }
    return false;
  }

  static Future<void> _requestWithoutSettings(Permission permission) async {
    final currentStatus = await permission.status;
    if (_isAllowed(currentStatus) || _needsSettings(currentStatus)) return;
    await permission.request();
  }

  static bool _isAllowed(PermissionStatus status) {
    return status.isGranted || status.isLimited;
  }

  static bool _needsSettings(PermissionStatus status) {
    return status.isPermanentlyDenied || status.isRestricted;
  }
}
