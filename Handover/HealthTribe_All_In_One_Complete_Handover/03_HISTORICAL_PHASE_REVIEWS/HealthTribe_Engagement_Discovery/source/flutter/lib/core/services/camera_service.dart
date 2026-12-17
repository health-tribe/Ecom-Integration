import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'app_permission_service.dart';

class CameraService {
  static List<CameraDescription>? _cachedCameras;

  /// Clears the cached cameras list so it can be re-fetched.
  static void clearCameraCache() {
    _cachedCameras = null;
  }

  /// Retrieves available cameras. Caches the result to avoid querying the device repeatedly.
  static Future<List<CameraDescription>> getAvailableCameras() async {
    if (_cachedCameras != null && _cachedCameras!.isNotEmpty) {
      return _cachedCameras!;
    }
    try {
      final cameras = await availableCameras();
      if (cameras.isNotEmpty) {
        _cachedCameras = cameras;
      }
      return cameras;
    } catch (e) {
      debugPrint('Error getting available cameras: $e');
      return [];
    }
  }

  /// Gets the default back camera description.
  static Future<CameraDescription?> getBackCamera() async {
    final cameras = await getAvailableCameras();
    if (cameras.isEmpty) return null;
    return cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
  }

  /// Gets the default front camera description.
  static Future<CameraDescription?> getFrontCamera() async {
    final cameras = await getAvailableCameras();
    if (cameras.isEmpty) return null;
    return cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.front,
      orElse: () => cameras.first,
    );
  }

  /// Requests camera permission, checking if already granted first.
  static Future<bool> requestCameraPermission() async {
    return await AppPermissionService.requestCamera();
  }

  /// Creates a configured CameraController with ResolutionPreset.high to provide a natural, 16:9 uncropped field of view on mobile screens.
  static CameraController createOptimalController(CameraDescription camera) {
    return CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: (!kIsWeb && Platform.isAndroid)
          ? ImageFormatGroup.jpeg
          : ImageFormatGroup.bgra8888,
    );
  }

  /// Checks if any camera hardware is available on this device/simulator.
  static Future<bool> isCameraHardwareAvailable() async {
    final cameras = await getAvailableCameras();
    return cameras.isNotEmpty;
  }
}
