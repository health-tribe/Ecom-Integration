import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:health_tribe_app/main.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:http/http.dart' as http;

import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/camera_service.dart';
import 'package:health_tribe_app/core/services/health_document_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/services/image_compression_service.dart';
import 'package:health_tribe_app/core/services/klik/klik_session_guard.dart';
import 'package:health_tribe_app/core/services/perf_logger.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/nutritionpage.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/widgets/vital_log_sheet.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/widgets/camera_preview_widget.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/widgets/scanner_overlay.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/widgets/bottom_controls.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/health_dashboard_screen.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/voice_logging_sheet.dart';
import 'nutrition_capture_result_screen.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/cody_screen.dart';

class FullCameraScreen extends StatefulWidget {
  final bool initToHealth;
  final bool startVoice;
  final NutritionMealType? initialMealType;
  final bool returnOnMealLogged;
  final String? activeChallengeId;
  final void Function(NutritionMealReceipt receipt)? onMealSaved;
  const FullCameraScreen({
    super.key,
    this.initToHealth = false,
    this.startVoice = false,
    this.initialMealType,
    this.returnOnMealLogged = false,
    this.activeChallengeId,
    this.onMealSaved,
  });

  @override
  State<FullCameraScreen> createState() => _FullCameraScreenState();
}

class _FullCameraScreenState extends State<FullCameraScreen>
    with WidgetsBindingObserver, RouteAware {
  final ImagePicker _imagePicker = ImagePicker();
  CameraController? _cameraController;
  ModalRoute<dynamic>? _subscribedRoute;
  bool _permissionGranted = false;
  bool _initializing = false;
  bool _capturing = false;
  bool _isProcessingCapture = false;
  bool _isScanCancelled = false;
  int _currentCaptureId = 0;
  http.Client? _scanClient;
  final bool _usingBackCamera = true;
  String? _errorMessage;
  late CaptureMode _captureMode;
  double _horizontalDragDistance = 0;
  double _verticalDragDistance = 0;
  bool _isFullScreen = false;
  bool _cameraShouldBeActive = false;
  bool _isRouteVisible = true;
  File? _capturedImageFile;
  bool _showShutterFlash = false;
  bool _isDisposed = false;

  @override
  void initState() {
    super.initState();
    _captureMode = widget.initToHealth
        ? CaptureMode.health
        : CaptureMode.nutrition;
    WidgetsBinding.instance.addObserver(this);

    if (widget.startVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _startVoiceLogging();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final modalRoute = ModalRoute.of(context);
    if (modalRoute != null && modalRoute != _subscribedRoute) {
      if (_subscribedRoute != null) {
        routeObserver.unsubscribe(this);
      }
      _subscribedRoute = modalRoute;
      routeObserver.subscribe(this, modalRoute);
    }

    final currentIndex = getActiveBottomNavIndex(context);
    final isActiveTab = currentIndex == null || currentIndex == 0;

    if (isActiveTab) {
      if (_cameraController == null &&
          _isRouteVisible &&
          !widget.startVoice &&
          _errorMessage == null) {
        _initCamera();
      }
    } else {
      if (_cameraController != null) {
        _disposeCamera();
      }
    }
  }

  @override
  void didPush() {
    _isRouteVisible = true;
    final currentIndex = getActiveBottomNavIndex(context);
    final isActiveTab = currentIndex == null || currentIndex == 0;
    if (isActiveTab &&
        !widget.startVoice &&
        _cameraController == null &&
        _errorMessage == null) {
      _initCamera();
    }
  }

  @override
  void didPop() {
    _isRouteVisible = false;
    _disposeCamera();
  }

  @override
  void didPushNext() {
    _isRouteVisible = false;
    _disposeCamera();
  }

  @override
  void didPopNext() {
    _isRouteVisible = true;
    final currentIndex = getActiveBottomNavIndex(context);
    final isActiveTab = currentIndex == null || currentIndex == 0;
    if (isActiveTab && _errorMessage == null) {
      _initCamera();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    if (_subscribedRoute != null) {
      routeObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _disposeCamera(fromDispose: true);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_isRouteVisible) {
        final currentIndex = getActiveBottomNavIndex(context);
        final isActiveTab = currentIndex == null || currentIndex == 0;
        if (isActiveTab &&
            !_isProcessingCapture &&
            !_capturing &&
            _errorMessage == null &&
            (_cameraController == null ||
                !_cameraController!.value.isInitialized)) {
          _initCamera();
        }
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _disposeCamera();
    }
  }

  Future<void> _disposeCamera({bool fromDispose = false}) async {
    _cameraShouldBeActive = false;
    final controller = _cameraController;
    _cameraController = null;
    if (!fromDispose && !_isDisposed && mounted) {
      setState(() {});
    }
    if (controller != null) {
      if (!fromDispose && !_isDisposed) {
        // Yield to let Flutter finalize element tree rebuilds before disposing native controller
        await WidgetsBinding.instance.endOfFrame;
      }
      try {
        await controller.dispose();
      } catch (e) {
        debugPrint('Error disposing camera: $e');
      }
    }
  }

  Future<void> _initCamera() async {
    if (_isDisposed || !mounted || _initializing) return;
    if (_cameraController != null && _cameraController!.value.isInitialized) {
      return; // Safety guard: skip duplicate concurrent calls
    }
    _cameraShouldBeActive = true;

    if (!_isDisposed && mounted) {
      setState(() {
        _initializing = true;
        _errorMessage = null;
      });
    }

    PerfLogger.startSession('Full Camera Init');

    try {
      // Use CameraService to check and request permissions
      final granted = await PerfLogger.track<bool>(
        'Full Camera Init',
        'Camera Permission Request',
        () => CameraService.requestCameraPermission(),
      );

      if (_isDisposed || !mounted) return;
      if (!_cameraShouldBeActive) {
        if (!_isDisposed && mounted) {
          setState(() => _initializing = false);
        }
        return;
      }

      if (!granted) {
        if (!_isDisposed && mounted) {
          setState(() {
            _permissionGranted = false;
            _initializing = false;
            _errorMessage = 'Camera permission is required to continue.';
          });
        }
        await PerfLogger.endSession(
          'Full Camera Init',
          status: 'FAILED',
          errorStep: 'Camera Permission Request',
          error: 'Camera permission denied',
        );
        return;
      }

      _permissionGranted = true;

      // Select camera using CameraService (fetches and caches description)
      CameraDescription? selectedCamera;
      try {
        selectedCamera = _usingBackCamera
            ? await CameraService.getBackCamera()
            : await CameraService.getFrontCamera();
      } catch (e) {
        debugPrint('Error getting cameras: $e');
      }

      if (_isDisposed || !mounted) return;
      if (!_cameraShouldBeActive) {
        if (!_isDisposed && mounted) {
          setState(() => _initializing = false);
        }
        return;
      }

      if (selectedCamera == null) {
        if (!_isDisposed && mounted) {
          setState(() {
            _initializing = false;
            _errorMessage =
                'No camera sensor available on this device or simulator.\nYou can pick a photo from your gallery instead.';
          });
        }
        await PerfLogger.endSession(
          'Full Camera Init',
          status: 'FAILED',
          errorStep: 'Available Cameras Fetch',
          error: 'No cameras found',
        );
        return;
      }

      final oldController = _cameraController;
      _cameraController = null;
      if (oldController != null) {
        try {
          await oldController.dispose();
        } catch (e) {
          debugPrint('Error disposing old camera controller: $e');
        }
      }

      if (_isDisposed || !mounted || !_cameraShouldBeActive) {
        if (!_isDisposed && mounted) {
          setState(() => _initializing = false);
        }
        return;
      }

      // Configure controller with ResolutionPreset.medium (optimized resolution preset)
      final controller = CameraService.createOptimalController(selectedCamera);

      await PerfLogger.track<void>(
        'Full Camera Init',
        'CameraController Initialize',
        () => controller.initialize(),
      );

      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {
        // Some devices/camera drivers may not support setting flash mode.
      }
      try {
        await controller.setZoomLevel(1.0);
      } catch (_) {
        // Some devices may not support programmatically setting zoom.
      }

      if (_isDisposed || !mounted || !_cameraShouldBeActive) {
        await controller.dispose();
        if (!_isDisposed && mounted) {
          setState(() => _initializing = false);
        }
        await PerfLogger.endSession(
          'Full Camera Init',
          status: 'FAILED',
          errorStep: 'CameraController Initialize',
          error: 'Widget unmounted or camera cancelled during initialization',
        );
        return;
      }

      _cameraController = controller;
      if (!_isDisposed && mounted) {
        setState(() {
          _initializing = false;
        });
      }
      await PerfLogger.endSession('Full Camera Init', status: 'SUCCESS');
    } catch (error) {
      if (_isDisposed || !mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage = 'Unable to open camera.\n$error';
      });
      await PerfLogger.endSession(
        'Full Camera Init',
        status: 'FAILED',
        errorStep: 'Camera Initialization Flow',
        error: error.toString(),
      );
    } finally {
      if (!_isDisposed && mounted && _initializing) {
        setState(() => _initializing = false);
      }
    }
  }

  Future<void> _capturePhoto() async {
    final controller = _cameraController;
    if (_capturing ||
        _isProcessingCapture ||
        controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture) {
      return;
    }

    final sessionName = _captureMode == CaptureMode.health
        ? 'Health'
        : 'Nutrition';
    PerfLogger.startSession(sessionName);

    setState(() {
      _capturing = true;
      _errorMessage = null; // Clear any previous errors immediately
      _capturedImageFile = null;
      _showShutterFlash = true;
    });

    // Fade shutter flash out after a small delay
    Future.delayed(const Duration(milliseconds: 50), () {
      if (mounted) {
        setState(() {
          _showShutterFlash = false;
        });
      }
    });
    XFile? picture;
    try {
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {
        // Best-effort: ignore devices that do not support changing flash mode.
      }

      picture = await PerfLogger.track<XFile>(
        sessionName,
        'Camera Take Picture',
        () => controller.takePicture(),
      );

      if (mounted) {
        final path = picture.path;
        setState(() {
          _capturedImageFile = File(path);
        });
      }

      // Immediately dispose camera after capturing the image file, since we don't
      // need camera sensor resources during ML-processing, network uploads or dialogs
      await _disposeCamera();
    } on CameraException catch (error, stackTrace) {
      debugPrint('Camera capture failed: ${error.code} ${error.description}');
      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Camera capture failed: ${error.description ?? error.code}',
          ),
        ),
      );
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Camera Take Picture',
        error: error.description ?? error.code,
      );
      setState(() {
        _capturedImageFile = null;
      });
      await _initCamera(); // Re-initialize camera so they can retry
      return;
    } catch (error) {
      debugPrint('Unexpected camera capture error: $error');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Camera capture failed: ${_normalizeError(error)}'),
        ),
      );
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Camera Take Picture',
        error: error.toString(),
      );
      setState(() {
        _capturedImageFile = null;
      });
      await _initCamera(); // Re-initialize camera so they can retry
      return;
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
      }
    }

    if (!mounted) {
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Camera Take Picture',
        error: 'Widget unmounted',
      );
      return;
    }

    _isScanCancelled = false;
    _scanClient = http.Client();
    final captureId = ++_currentCaptureId;
    final sessionSnapshot = KlikSessionGuard.capture();
    setState(() => _isProcessingCapture = true);
    final rawImageFile = File(picture.path);

    // Leave challenge photos in their account-scoped storage.
    if (_captureMode == CaptureMode.nutrition &&
        widget.onMealSaved == null) {
      unawaited(
        _saveNutritionCaptureToGallery(
          rawImageFile,
          captureId: captureId,
        ),
      );
    }

    try {
      final originalSize = await rawImageFile.length();
      final swCompress = Stopwatch()..start();

      final File imageFile;
      if (_captureMode == CaptureMode.health) {
        imageFile = await ImageCompressionService.compressAndResize(
          file: rawImageFile,
        );
      } else {
        imageFile = await ImageCompressionService.detectAndCropFood(
          file: rawImageFile,
        );
      }

      if (_isScanCancelled || !mounted || captureId != _currentCaptureId) return;

      swCompress.stop();
      final compressedSize = await imageFile.length();
      final reduction = ((originalSize - compressedSize) / originalSize * 100)
          .toStringAsFixed(1);

      if (_captureMode == CaptureMode.health) {
        PerfLogger.addStep(
          sessionName,
          'Image Compression & Crop',
          swCompress.elapsedMilliseconds,
          meta: {
            'original_size_bytes': originalSize,
            'compressed_size_bytes': compressedSize,
            'reduction_percent': reduction,
          },
        );
      } else {
        final mlKitMs = ImageCompressionService.lastMlKitElapsedMs;
        final totalMs = swCompress.elapsedMilliseconds;
        final cropAndCompressMs = (totalMs - mlKitMs).clamp(0, totalMs);

        PerfLogger.addStep(
          sessionName,
          'ML Kit Object Detection',
          mlKitMs,
          meta: {
            'objects_detected_count':
                ImageCompressionService.lastDetectedObjectsCount,
            'detected_labels': ImageCompressionService.lastDetectedLabels,
            'food_found': ImageCompressionService.lastMlKitFoodFound,
          },
        );

        PerfLogger.addStep(
          sessionName,
          'Image Crop & Compression',
          cropAndCompressMs,
          meta: {
            'original_size_bytes': originalSize,
            'compressed_size_bytes': compressedSize,
            'reduction_percent': reduction,
          },
        );
      }

      if (_isScanCancelled ||
          !mounted ||
          captureId != _currentCaptureId ||
          !KlikSessionGuard.isStillValid(sessionSnapshot)) {
        return;
      }

      if (_captureMode == CaptureMode.health) {
        await _processHealthCapture(imageFile);
      } else {
        await _processNutritionCapture(
          imageFile,
          originalImageFile: rawImageFile,
          client: _scanClient,
          captureId: captureId,
          sessionSnapshot: sessionSnapshot,
        );
      }

      if (_isScanCancelled || !mounted || captureId != _currentCaptureId) return;
      await PerfLogger.endSession(sessionName, status: 'SUCCESS');
    } catch (error, stackTrace) {
      if (_isScanCancelled || captureId != _currentCaptureId) return;
      debugPrint('Post-capture processing failed: $error');

      // Re-initialize the camera if processing fails
      setState(() {
        _capturedImageFile = null;
      });
      await _initCamera();

      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return;
      final prefix = _captureMode == CaptureMode.health
          ? 'Health upload failed'
          : 'Nutrition scan failed';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$prefix: ${_normalizeError(error)}')),
      );
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Post-Capture Processing',
        error: error.toString(),
      );
    } finally {
      if (mounted && captureId == _currentCaptureId) {
        setState(() => _isProcessingCapture = false);
      }
    }
  }

  Future<void> _pickFromGallery() async {
    if (_capturing || _isProcessingCapture) return;

    final sessionName = _captureMode == CaptureMode.health
        ? 'Health'
        : 'Nutrition';
    PerfLogger.startSession(sessionName);

    // Dispose camera before showing permission checks or system gallery picker
    await _disposeCamera();

    final permissionGranted = await PerfLogger.track<bool>(
      sessionName,
      'Gallery Permission Request',
      () => AppPermissionService.requestGalleryImages(),
    );
    if (!permissionGranted) {
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Gallery Permission Request',
        error: 'Gallery permission denied',
      );
      await _initCamera();
      return;
    }

    final picked = await PerfLogger.track<XFile?>(
      sessionName,
      'Image Pick',
      () =>
          _imagePicker.pickImage(source: ImageSource.gallery, imageQuality: 95),
    );
    if (picked == null || !mounted) {
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Image Pick',
        error: picked == null ? 'User cancelled' : 'Widget unmounted',
      );
      if (mounted) {
        await _initCamera();
      }
      return;
    }

    _isScanCancelled = false;
    _scanClient = http.Client();
    final captureId = ++_currentCaptureId;
    final sessionSnapshot = KlikSessionGuard.capture();
    setState(() {
      _capturedImageFile = File(picked.path);
      _isProcessingCapture = true;
    });
    final rawImageFile = File(picked.path);
    try {
      final originalSize = await rawImageFile.length();
      final swCompress = Stopwatch()..start();

      final File imageFile;
      if (_captureMode == CaptureMode.health) {
        imageFile = await ImageCompressionService.compressAndResize(
          file: rawImageFile,
        );
      } else {
        imageFile = await ImageCompressionService.detectAndCropFood(
          file: rawImageFile,
        );
      }

      if (_isScanCancelled || !mounted || captureId != _currentCaptureId) return;

      swCompress.stop();
      final compressedSize = await imageFile.length();
      final reduction = ((originalSize - compressedSize) / originalSize * 100)
          .toStringAsFixed(1);

      if (_captureMode == CaptureMode.health) {
        PerfLogger.addStep(
          sessionName,
          'Image Compression & Crop',
          swCompress.elapsedMilliseconds,
          meta: {
            'original_size_bytes': originalSize,
            'compressed_size_bytes': compressedSize,
            'reduction_percent': reduction,
          },
        );
      } else {
        final mlKitMs = ImageCompressionService.lastMlKitElapsedMs;
        final totalMs = swCompress.elapsedMilliseconds;
        final cropAndCompressMs = (totalMs - mlKitMs).clamp(0, totalMs);

        PerfLogger.addStep(
          sessionName,
          'ML Kit Object Detection',
          mlKitMs,
          meta: {
            'objects_detected_count':
                ImageCompressionService.lastDetectedObjectsCount,
            'detected_labels': ImageCompressionService.lastDetectedLabels,
            'food_found': ImageCompressionService.lastMlKitFoodFound,
          },
        );

        PerfLogger.addStep(
          sessionName,
          'Image Crop & Compression',
          cropAndCompressMs,
          meta: {
            'original_size_bytes': originalSize,
            'compressed_size_bytes': compressedSize,
            'reduction_percent': reduction,
          },
        );
      }

      if (_isScanCancelled ||
          !mounted ||
          captureId != _currentCaptureId ||
          !KlikSessionGuard.isStillValid(sessionSnapshot)) {
        return;
      }

      if (_captureMode == CaptureMode.health) {
        await _processHealthCapture(imageFile);
      } else {
        await _processNutritionCapture(
          imageFile,
          originalImageFile: rawImageFile,
          client: _scanClient,
          captureId: captureId,
          sessionSnapshot: sessionSnapshot,
        );
      }

      if (_isScanCancelled || !mounted || captureId != _currentCaptureId) return;
      await PerfLogger.endSession(sessionName, status: 'SUCCESS');
    } catch (error, stackTrace) {
      if (_isScanCancelled || captureId != _currentCaptureId) return;
      debugPrint('Gallery processing failed: $error');

      // Re-initialize camera if processing fails
      await _initCamera();

      debugPrintStack(stackTrace: stackTrace);
      if (!mounted) return;
      final prefix = _captureMode == CaptureMode.health
          ? 'Health upload failed'
          : 'Nutrition scan failed';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$prefix: ${_normalizeError(error)}')),
      );
      await PerfLogger.endSession(
        sessionName,
        status: 'FAILED',
        errorStep: 'Gallery Processing',
        error: error.toString(),
      );
    } finally {
      if (mounted && captureId == _currentCaptureId) {
        setState(() => _isProcessingCapture = false);
      }
    }
  }

  Future<void> _processHealthCapture(File imageFile) async {
    final uploadResult = await PerfLogger.track<HealthDocumentUploadResult>(
      'Health',
      'Health Document Upload API',
      () => HealthDocumentService.uploadDocumentFile(
        file: imageFile,
        title: 'Health Capture ${DateTime.now().millisecondsSinceEpoch}',
        fileType: 'image',
      ),
    );
    if (!mounted) return;

    setState(() {
      _capturedImageFile = null;
    });

    // Notify listeners and trigger vitals update once OCR finishes
    HealthDocumentService.ocrUpdateNotifier.value++;
    Future.delayed(const Duration(seconds: 4), () {
      HealthDocumentService.ocrUpdateNotifier.value++;
    });
    Future.delayed(const Duration(seconds: 8), () {
      HealthDocumentService.ocrUpdateNotifier.value++;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          uploadResult.parseTriggered
              ? 'Health report uploaded. Parsing started.'
              : 'Health report uploaded successfully.',
        ),
        action: SnackBarAction(
          label: 'View',
          onPressed: () async {
            // Dispose camera before navigating to health dashboard
            await _disposeCamera();
            if (!mounted) return;
            await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HealthDashboardScreen()),
            );
            if (!mounted) return;
            // Removed duplicate manual _initCamera() call (RouteAware didPopNext handles it)
          },
        ),
      ),
    );

    // Re-initialize camera since we uploaded and stayed on the screen
    await _initCamera();
  }

  Future<void> _processNutritionCapture(
    File imageFile, {
    File? originalImageFile,
    http.Client? client,
    int? captureId,
    KlikSessionSnapshot? sessionSnapshot,
  }) async {
    final scanResult = await NutritionService.scanFood(
      imageFile,
      client: client,
    );
    if (!mounted ||
        _isScanCancelled ||
        (captureId != null && captureId != _currentCaptureId) ||
        (sessionSnapshot != null &&
            !KlikSessionGuard.isStillValid(sessionSnapshot))) {
      return;
    }

    if (!scanResult.isFood) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            scanResult.message ?? 'No food detected. Try a clearer photo.',
          ),
        ),
      );

      setState(() {
        _capturedImageFile = null;
      });
      // Re-initialize camera since it was disposed during capture
      await _initCamera();
      return;
    }

    final displayFood = _foodItemFromScanResult(scanResult);
    final inferenceMetadata = NutritionService.lastInferenceMetadata;

    if (_isProcessingCapture) {
      setState(() => _isProcessingCapture = false);
    }

    // Camera is already disposed at this point, but verify to be safe
    await _disposeCamera();
    if (!mounted ||
        _isScanCancelled ||
        (captureId != null && captureId != _currentCaptureId)) {
      return;
    }

    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => NutritionCaptureResultScreen(
          imageFile: originalImageFile ?? imageFile,
          displayFood: displayFood,
          scanResult: scanResult,
          sessionId: inferenceMetadata?.sessionId,
          inferenceId: inferenceMetadata?.inferenceId,
          eventId: inferenceMetadata?.eventId,
          initialMealType: widget.initialMealType,
          returnOnMealLogged: widget.returnOnMealLogged,
          activeChallengeId: widget.activeChallengeId,
          onMealSaved: widget.onMealSaved,
        ),
      ),
    );

    if (!mounted ||
        (captureId != null && captureId != _currentCaptureId)) {
      return;
    }

    setState(() {
      _capturedImageFile = null;
    });

    _handlePostLogResult(result, fallbackFoodName: displayFood.name);
  }

  /// Routes back to the originating page/tab after a meal is logged, or opens
  /// the nutrition diary when explicitly requested.
  void _handlePostLogResult(String? result, {String fallbackFoodName = ''}) {
    if (!mounted || result == null) return;

    if (widget.returnOnMealLogged &&
        (result.startsWith('meal_logged') ||
            result.startsWith('go_to_diary') ||
            result.startsWith('return_to_caller'))) {
      Navigator.of(context).pop(true);
      return;
    }

    if (result.startsWith('return_to_caller')) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
        return;
      }
      if (returnToPreviousTabFromCamera(context)) {
        return;
      }
    }

    if (result.startsWith('go_to_diary') ||
        result.startsWith('return_to_caller')) {
      final foodName =
          result.contains(':') ? result.split(':')[1] : fallbackFoodName;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => NutritionScannerScreen(
            initialView: AppView.diary,
            highlightFoodName: foodName.isNotEmpty ? foodName : null,
          ),
        ),
      );
    }
  }

  void _cancelCaptureProcessing() {
    _currentCaptureId++;
    _isScanCancelled = true;
    try {
      _scanClient?.close();
    } catch (_) {}
    _scanClient = null;

    if (!mounted) return;
    setState(() {
      _isProcessingCapture = false;
      _capturing = false;
      _capturedImageFile = null;
    });

    _initCamera();
  }

  Future<void> _saveNutritionCaptureToGallery(
    File originalPhotoFile, {
    int? captureId,
  }) async {
    try {
      if (!kIsWeb && Platform.isIOS) {
        final status = await Permission.photosAddOnly.request();
        if (!status.isGranted && !status.isLimited) {
          debugPrint('Gallery save skipped: photosAddOnly permission denied');
          if (mounted && (captureId == null || captureId == _currentCaptureId)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Photo captured, but gallery permission was denied.',
                ),
                duration: Duration(seconds: 2),
              ),
            );
          }
          return;
        }
      }

      final saveResult = await PerfLogger.track<dynamic>(
        'Nutrition',
        'Save to Gallery API',
        () => ImageGallerySaverPlus.saveFile(
          originalPhotoFile.path,
          name: 'food_${DateTime.now().millisecondsSinceEpoch}',
          isReturnPathOfIOS: true,
        ),
      );

      if (!_isGallerySaveSuccess(saveResult)) {
        debugPrint('Saving captured photo to gallery failed: $saveResult');
        if (mounted && (captureId == null || captureId == _currentCaptureId)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Photo captured, but saving to gallery failed.'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (error, stackTrace) {
      debugPrint('Saving captured photo to gallery failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted && (captureId == null || captureId == _currentCaptureId)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Photo captured, but could not save to gallery: ${_normalizeError(error)}',
            ),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  bool _isGallerySaveSuccess(dynamic result) {
    if (result is Map) {
      final value = result['isSuccess'] ?? result['success'];
      if (value is bool) return value;
      if (value is int) return value == 1;
      if (value is String) {
        return value.toLowerCase() == 'true' || value == '1';
      }
    }
    return false;
  }

  String _capitalize(String s) {
    if (s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }

  ScannedFoodDisplay _foodItemFromScanResult(NutritionScanResult result) {
    final displayItem = result.total ?? result.items.first;

    String displayName;
    if (result.items.length == 1) {
      displayName = _capitalize(result.items.first.name.trim());
    } else if (result.items.isNotEmpty) {
      final names = result.items
          .map((item) => _capitalize(item.name.trim()))
          .where((name) => name.isNotEmpty)
          .take(3)
          .toList();
      if (names.length > 1) {
        final last = names.removeLast();
        displayName = '${names.join(", ")} & $last';
      } else if (names.isNotEmpty) {
        displayName = names.first;
      } else {
        displayName = 'Scanned Meal';
      }
    } else {
      displayName = 'Scanned Meal';
    }

    final serving = result.items.length == 1
        ? '1 serving'
        : '${result.items.length} items detected';
    final icon =
        result.items.length == 1 && result.items.first.icon.trim().isNotEmpty
        ? result.items.first.icon
        : '\u{1F37D}\uFE0F';

    return ScannedFoodDisplay(
      name: displayName,
      serving: serving,
      icon: icon,
      calories: displayItem.calories.round(),
      protein: displayItem.protein.round(),
      carbs: displayItem.carbs.round(),
      fat: displayItem.fat.round(),
      fiber: displayItem.fiber.round(),
    );
  }

  String _normalizeError(Object error) {
    return error.toString().replaceFirst('Exception: ', '').trim();
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (_capturing || _isProcessingCapture || _initializing) return;
    _horizontalDragDistance += details.primaryDelta ?? 0;
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (_capturing || _isProcessingCapture || _initializing) {
      _horizontalDragDistance = 0;
      return;
    }

    const minSwipeDistance = 40.0;
    final swipeVelocity = details.primaryVelocity ?? 0;
    final isRightToLeftSwipe =
        _horizontalDragDistance <= -minSwipeDistance || swipeVelocity < -450;

    _horizontalDragDistance = 0;
    if (!isRightToLeftSwipe || _isDisposed || !mounted) return;

    _handleBackNavigation();
  }

  void _handleBackNavigation() {
    if (_isDisposed || !mounted) return;
    if (widget.onMealSaved != null) {
      Navigator.of(context).maybePop();
      return;
    }
    if (returnToPreviousTabFromCamera(context)) {
      return;
    }
    if (getActiveBottomNavIndex(context) != null) {
      navigateToBottomNavTab(
        context,
        currentIndex: 0,
        targetIndex: VisibleTabIndex.klik,
      );
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_capturing || _isProcessingCapture || _initializing) return;
    _verticalDragDistance += details.primaryDelta ?? 0;
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (_capturing || _isProcessingCapture || _initializing) {
      _verticalDragDistance = 0;
      return;
    }

    const threshold = 40.0;
    final swipeVelocity = details.primaryVelocity ?? 0;

    if (_verticalDragDistance > threshold || swipeVelocity > 400) {
      _toggleFullScreen(true);
    } else if (_verticalDragDistance < -threshold || swipeVelocity < -400) {
      _toggleFullScreen(false);
    }
    _verticalDragDistance = 0;
  }

  void _toggleFullScreen(bool value) {
    if (_isFullScreen == value) return;
    setState(() {
      _isFullScreen = value;
    });
  }

  void _handleManualEntry() async {
    if (widget.onMealSaved != null) {
      _showSnack('Take or choose a meal photo for this challenge.');
      return;
    }
    if (_captureMode == CaptureMode.nutrition) {
      await _disposeCamera();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SearchMealsPage(
            initialMealType: widget.initialMealType,
          ),
        ),
      );
      if (!mounted) return;
      // Removed duplicate manual _initCamera() call (RouteAware didPopNext handles it)
    } else {
      await _disposeCamera();
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (context) => VitalLogSheet(
          onSaved: () {
            Navigator.of(context).pop();
            _showSnack('Vital logged successfully.');
          },
        ),
      );
      if (!mounted) return;
      // Removed duplicate manual _initCamera() call (RouteAware didPopNext handles it)
    }
  }

  Future<void> _startVoiceLogging() async {
    if (!mounted) return;
    if (widget.onMealSaved != null) {
      _showSnack('Take or choose a meal photo for this challenge.');
      return;
    }

    await _disposeCamera();
    if (!mounted) return;

    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => _captureMode == CaptureMode.health
            ? const CodyScreen(startVoice: true)
            : VoiceLoggingSheet(
                captureMode: _captureMode,
                defaultMealType: widget.initialMealType,
              ),
      ),
    );

    if (!mounted) return;

    if (result == 'go_to_health') {
      await _disposeCamera();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const HealthDashboardScreen()),
      );
      return;
    }

    _handlePostLogResult(result);
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _cameraController;
    final mediaQuery = MediaQuery.of(context);
    final screenHeight = mediaQuery.size.height;
    final screenWidth = mediaQuery.size.width;

    final cardTop = 80.0;
    final cardBottom = 200.0;
    final cardLeft = 20.0;
    final cardRight = 20.0;

    final busy = _capturing || _isProcessingCapture;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (_isFullScreen
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark)
          .copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: const Color(0xFF1E2430),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: _handleHorizontalDragUpdate,
        onHorizontalDragEnd: _handleHorizontalDragEnd,
        onHorizontalDragCancel: () => _horizontalDragDistance = 0,
        onVerticalDragUpdate: _handleVerticalDragUpdate,
        onVerticalDragEnd: _handleVerticalDragEnd,
        onVerticalDragCancel: () => _verticalDragDistance = 0,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Live Camera Preview or Captured Image (Cross-faded using AnimatedSwitcher)
            Positioned.fill(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                switchInCurve: Curves.easeIn,
                switchOutCurve: Curves.easeOut,
                child: _capturedImageFile != null
                    ? Image.file(
                        _capturedImageFile!,
                        key: ValueKey(_capturedImageFile!.path),
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                      )
                    : CameraPreviewWidget(
                        key: const ValueKey('live_preview'),
                        controller: controller,
                        screenWidth: screenWidth,
                        screenHeight: screenHeight,
                      ),
              ),
            ),

            // 2. Translucent background overlay (cutout or subtle dim, transitioned smoothly)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 250),
                  child: !_isFullScreen
                      ? CustomPaint(
                          key: const ValueKey('cutout_frame'),
                          painter: _ScannerOverlayPainter(
                            cutoutRect: Rect.fromLTRB(
                              cardLeft,
                              cardTop,
                              screenWidth - cardRight,
                              screenHeight - cardBottom,
                            ),
                            borderRadius: 24.0,
                          ),
                        )
                      : Container(
                          key: const ValueKey('subtle_dim'),
                          color: Colors.black.withValues(alpha: 0.15),
                        ),
                ),
              ),
            ),

            // 3. App Title & Mode Selector (fixed top overlay)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    _buildTopBar(),
                    const SizedBox(height: 26),
                    _buildModeSelector(),
                  ],
                ),
              ),
            ),

            // 4. Scanning Reticle Overlay (smoothly faded out on full screen or when busy)
            Positioned(
              top: cardTop,
              bottom: cardBottom,
              left: cardLeft,
              right: cardRight,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: (!_isFullScreen && !busy) ? 1.0 : 0.0,
                curve: Curves.easeInOut,
                child: IgnorePointer(
                  ignoring: _isFullScreen || busy,
                  child: ScannerOverlay(captureMode: _captureMode),
                ),
              ),
            ),

            // 5. Bottom controls panel
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 160.0,
              child: BottomControls(
                busy: busy,
                isFullScreen: _isFullScreen,
                onMicTap: _startVoiceLogging,
                onCaptureTap: _capturePhoto,
                onManualEntryTap: _handleManualEntry,
              ),
            ),

            // Camera Shutter Flash Effect
            Positioned.fill(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: _showShutterFlash ? 0.8 : 0.0,
                curve: Curves.easeOut,
                child: IgnorePointer(child: Container(color: Colors.white)),
              ),
            ),

            // Startup Initializing Loader
            if (_initializing)
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),

            // Post-Capture Processing Loader (smooth fade in / out)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !_isProcessingCapture,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 250),
                  opacity: _isProcessingCapture ? 1.0 : 0.0,
                  curve: Curves.easeInOut,
                  child: Container(
                    color: Colors.black.withValues(alpha: 0.55),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(color: Colors.white),
                          const SizedBox(height: 14),
                          Text(
                            _captureMode == CaptureMode.health
                                ? 'Uploading health report...'
                                : 'Analyzing nutrition...',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 18),
                          OutlinedButton.icon(
                            onPressed: _cancelCaptureProcessing,
                            icon: const Icon(
                              Icons.close,
                              size: 16,
                              color: Colors.white70,
                            ),
                            label: const Text(
                              'Cancel',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(
                                color: Colors.white38,
                                width: 1.2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Camera Error Messages & Simulator / No-Camera Fallback UI
            if (_errorMessage != null &&
                !_initializing &&
                !_isProcessingCapture &&
                !_capturing)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 22,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF161A22).withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          blurRadius: 20,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.camera_alt_outlined,
                              color: Colors.white70,
                              size: 28,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (!_permissionGranted) ...[
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1CB162),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: _initCamera,
                            icon: const Icon(Icons.security, size: 18),
                            label: const Text(
                              'Allow Camera Access',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ] else ...[
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1CB162),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 11,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _pickFromGallery,
                                icon: const Icon(
                                  Icons.photo_library_outlined,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Pick from Gallery',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.3),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 11,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                onPressed: _handleManualEntry,
                                icon: const Icon(
                                  Icons.edit_note_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Manual Entry',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    );
  }

  Widget _buildTopBar() {
    return SizedBox(
      height: 40,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 8,
            child: IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: Colors.white,
                size: 22,
              ),
              onPressed: _handleBackNavigation,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/images/Camera_Shutter.png',
                width: 24,
                height: 24,
                color: Colors.white,
                colorBlendMode: BlendMode.srcIn,
              ),
              const SizedBox(width: 8),
              const Text(
                'KLIK',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModeSelector() {
    return Center(
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: _isFullScreen
              ? Colors.white.withValues(alpha: 0.18)
              : Colors.white,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ModeChip(
              selected: _captureMode == CaptureMode.nutrition,
              label: 'Food',
              onTap: () {
                if (_capturing || _isProcessingCapture) return;
                setState(() => _captureMode = CaptureMode.nutrition);
              },
              isFullScreen: _isFullScreen,
            ),
            _ModeChip(
              selected: _captureMode == CaptureMode.health,
              label: 'Health',
              onTap: () {
                if (_capturing || _isProcessingCapture) return;
                if (widget.onMealSaved != null) {
                  _showSnack('Use Food mode to log your challenge meal.');
                  return;
                }
                setState(() => _captureMode = CaptureMode.health);
              },
              isFullScreen: _isFullScreen,
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final bool isFullScreen;

  const _ModeChip({
    required this.selected,
    required this.label,
    required this.onTap,
    required this.isFullScreen,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 86,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? (isFullScreen ? Colors.white : const Color(0xFFE8F8EE))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: selected
                ? const Color(0xFF00AA5B)
                : (isFullScreen ? Colors.white70 : const Color(0xFF7A8B99)),
          ),
        ),
      ),
    );
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  final Rect cutoutRect;
  final double borderRadius;

  _ScannerOverlayPainter({
    required this.cutoutRect,
    required this.borderRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final backgroundPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..style = PaintingStyle.fill;

    final outerPath = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final innerPath = Path()
      ..addRRect(
        RRect.fromRectAndRadius(cutoutRect, Radius.circular(borderRadius)),
      );

    final path = Path.combine(PathOperation.difference, outerPath, innerPath);
    canvas.drawPath(path, backgroundPaint);
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) {
    return oldDelegate.cutoutRect != cutoutRect ||
        oldDelegate.borderRadius != borderRadius;
  }
}
