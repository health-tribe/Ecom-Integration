import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/full_camera_screen.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';
import 'package:http/http.dart' as http;
import 'package:health_tribe_app/main.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:health_tribe_app/core/models/nutrition_model.dart';
import 'package:health_tribe_app/core/models/user_profile_extended_model.dart';
import 'package:health_tribe_app/core/services/app_permission_service.dart';
import 'package:health_tribe_app/core/services/nutrition_service.dart';
import 'package:health_tribe_app/core/database/nutrition_local_store.dart';
import 'package:health_tribe_app/core/services/image_compression_service.dart';
import 'package:health_tribe_app/core/services/perf_logger.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutrition_summary_card.dart';
import 'package:health_tribe_app/features/nutrition/presentation/widgets/nutrition_goals_editor_sheet.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/search_meals_page.dart';
import 'package:health_tribe_app/core/services/onboarding_service.dart';
import 'package:health_tribe_app/core/services/user_alias_service.dart';
import 'package:health_tribe_app/core/utils/calorie_plan_calculator.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';

void main() {
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(const NutritionApp());
}

class NutritionApp extends StatelessWidget {
  const NutritionApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Nutrition Scanner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFFF3F4F6),
        primaryColor: const Color(0xFF14AE5C),
        fontFamily: 'Roboto', // Defaulting to standard sans-serif
      ),
      home: const NutritionScannerScreen(),
    );
  }
}

// --- Models & Enums ---
enum AppView { scanner, scanning, result, diary, healthDashboard, boardPost }

enum ScanMode { food, health, board }

enum MealType { breakfast, lunch, dinner, snacks }

class FoodItem {
  final String id;
  final String name;
  final int calories;
  final int protein;
  final int carbs;
  final int fat;
  final int fiber;
  final String icon;
  final String serving;
  final String? imageUrl;

  FoodItem({
    required this.id,
    required this.name,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.fiber,
    required this.icon,
    required this.serving,
    this.imageUrl,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FoodItem && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

extension FoodItemX on FoodItem {
  NutritionFoodItem toNutritionFoodItem() {
    return NutritionFoodItem(
      id: id,
      name: name,
      calories: calories.toDouble(),
      protein: protein.toDouble(),
      carbs: carbs.toDouble(),
      fat: fat.toDouble(),
      fiber: fiber.toDouble(),
      icon: icon.isNotEmpty ? icon : '🍲',
      servingDescription: serving,
    );
  }
}

extension on MealType {
  NutritionMealType get nutritionMealType => switch (this) {
    MealType.breakfast => NutritionMealType.breakfast,
    MealType.lunch => NutritionMealType.lunch,
    MealType.dinner => NutritionMealType.dinner,
    MealType.snacks => NutritionMealType.snacks,
  };

  String get label => switch (this) {
    MealType.breakfast => 'Breakfast',
    MealType.lunch => 'Lunch',
    MealType.dinner => 'Dinner',
    MealType.snacks => 'Snacks',
  };
}

extension on NutritionMealType {
  MealType get mealType => switch (this) {
    NutritionMealType.breakfast => MealType.breakfast,
    NutritionMealType.lunch => MealType.lunch,
    NutritionMealType.dinner => MealType.dinner,
    NutritionMealType.snacks => MealType.snacks,
  };
}

class NutritionScannerScreen extends StatefulWidget {
  final AppView initialView;
  final MealType? initialMeal;
  final String? highlightFoodName;

  const NutritionScannerScreen({
    Key? key,
    this.initialView = AppView.scanner,
    this.initialMeal,
    this.highlightFoodName,
  }) : super(key: key);

  @override
  State<NutritionScannerScreen> createState() => _NutritionScannerScreenState();
}

class _NutritionScannerScreenState extends State<NutritionScannerScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver, RouteAware {
  static const int _fallbackDailyCalorieGoal = 2500;

  // State variables
  late AppView _currentView;
  bool _cameFromScanner = false;
  ScanMode _scanMode = ScanMode.food;
  double _scanProgress = 0.0;
  Timer? _scanTimer;
  final ImagePicker _imagePicker = ImagePicker();
  CameraController? _cameraController;
  bool _isScanCancelled = false;
  http.Client? _scanClient;
  bool _isRouteVisible = true;
  Future<void>? _cameraInitFuture;
  bool _isCameraReady = false;
  bool _isCameraInitializing = false;
  double _minZoomLevel = 1.0;
  double _maxZoomLevel = 1.0;
  double _currentZoomLevel = 1.0;
  double _baseZoomLevel = 1.0;
  DateTime _selectedDate = DateTime.now();

  MealType _selectedMeal = MealType.breakfast;

  Map<MealType, List<FoodItem>> _diary = {
    MealType.breakfast: [],
    MealType.lunch: [],
    MealType.dinner: [],
    MealType.snacks: [],
  };

  FoodItem _foodResult = FoodItem(
    id: '',
    name: '',
    calories: 0,
    protein: 0,
    carbs: 0,
    fat: 0,
    fiber: 0,
    icon: '🥑',
    serving: '',
  );
  String? _scanImageUrl;

  bool _isLoadingDiary = false;
  bool _isSubmittingDiary = false;
  NutritionSummary? _summary;
  NutritionGoals _goals = const NutritionGoals.empty();
  bool _goalsBackfillResolved = false;
  bool _isBackfillingGoals = false;
  int _lastObservedGoalsRevision = NutritionService.goalsRevision.value;
  int _lastObservedDiaryRevision = NutritionService.diaryRevision.value;
  String? _activeHighlightFoodName;
  ScaffoldMessengerState? _scaffoldMessenger;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NutritionService.goalsRevision.addListener(_onGoalsRevisionChanged);
    NutritionService.diaryRevision.addListener(_onDiaryRevisionChanged);
    _activeHighlightFoodName = widget.highlightFoodName;
    if (_activeHighlightFoodName != null) {
      Timer(const Duration(seconds: 5), () {
        if (mounted) {
          setState(() {
            _activeHighlightFoodName = null;
          });
        }
      });
    }
    _currentView = widget.initialView;
    if (widget.initialMeal != null) {
      _selectedMeal = widget.initialMeal!;
    }

    if (_currentView == AppView.scanner || _currentView == AppView.scanning) {
      unawaited(_initializeCamera());
    }
    unawaited(_loadNutritionData(showLoader: false));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scaffoldMessenger = ScaffoldMessenger.maybeOf(context);
    routeObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void didPush() {
    _isRouteVisible = true;
  }

  @override
  void didPop() {
    _isRouteVisible = false;
    unawaited(_disposeCameraInternal());
  }

  @override
  void didPushNext() {
    _isRouteVisible = false;
    unawaited(_disposeCameraInternal());
  }

  @override
  void didPopNext() {
    _isRouteVisible = true;
    if (_currentView == AppView.scanner || _currentView == AppView.scanning) {
      unawaited(_initializeCamera());
    }
  }

  @override
  void dispose() {
    NutritionService.goalsRevision.removeListener(_onGoalsRevisionChanged);
    NutritionService.diaryRevision.removeListener(_onDiaryRevisionChanged);
    routeObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _scanTimer?.cancel();
    _cameraController?.dispose();
    unawaited(ImageCompressionService.disposeDetector());
    _scaffoldMessenger?.clearSnackBars();
    super.dispose();
  }

  void _onGoalsRevisionChanged() {
    if (!mounted) return;
    final rev = NutritionService.goalsRevision.value;
    if (rev == _lastObservedGoalsRevision) return;
    _lastObservedGoalsRevision = rev;
    unawaited(_loadNutritionData(showLoader: false));
  }

  void _onDiaryRevisionChanged() {
    if (!mounted) return;
    final rev = NutritionService.diaryRevision.value;
    if (rev == _lastObservedDiaryRevision) return;
    _lastObservedDiaryRevision = rev;
    unawaited(_loadNutritionData(showLoader: false));
  }

  Future<void> _backfillGoalsIfNeeded() async {
    if (_isBackfillingGoals) return;
    _isBackfillingGoals = true;
    try {
      final seeded = await NutritionService.ensureGoalsSeededFromProfile();
      if (!mounted) return;
      setState(() {
        _goalsBackfillResolved = true;
        if (seeded != null && seeded.hasAnyTarget) {
          _goals = seeded;
          if (_summary != null) {
            _summary = _summary!.copyWith(goals: seeded);
          }
        }
      });
    } finally {
      _isBackfillingGoals = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (mounted &&
          _isRouteVisible &&
          (_currentView == AppView.scanner ||
              _currentView == AppView.scanning)) {
        unawaited(_initializeCamera());
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final controller = _cameraController;
      _cameraController = null;
      _isCameraReady = false;
      controller?.dispose();
    }
  }

  // --- Handlers ---

  Future<void> _initializeCamera() async {
    if (_isCameraInitializing) return;
    if (_cameraController != null && _cameraController!.value.isInitialized)
      return;
    _isCameraInitializing = true;
    try {
      if (!await AppPermissionService.requestCamera()) {
        if (!mounted) return;
        setState(() => _isCameraReady = false);
        return;
      }

      final cameras = await availableCameras();
      if (cameras.isEmpty) return;

      final selectedCamera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final oldController = _cameraController;
      _cameraController = null;
      if (oldController != null) {
        await oldController.dispose();
      }

      final controller = CameraController(
        selectedCamera,
        ResolutionPreset.high,
        enableAudio: false,
      );

      _cameraController = controller;
      _cameraInitFuture = controller.initialize();
      await _cameraInitFuture;
      await _configureCameraZoom(controller);

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() => _isCameraReady = true);
    } catch (_) {
      if (!mounted) return;
      final oldController = _cameraController;
      _cameraController = null;
      setState(() => _isCameraReady = false);
      if (oldController != null) {
        unawaited(oldController.dispose());
      }
    } finally {
      _isCameraInitializing = false;
    }
  }

  Future<void> _disposeCameraInternal() async {
    final controller = _cameraController;
    if (controller == null) return;
    _cameraController = null;
    if (mounted) {
      setState(() {
        _isCameraReady = false;
      });
    }
    await controller.dispose();
  }

  Future<void> _configureCameraZoom(CameraController controller) async {
    try {
      final minZoom = await controller.getMinZoomLevel();
      final maxZoom = await controller.getMaxZoomLevel();
      final clampedMaxZoom = maxZoom > 8.0 ? 8.0 : maxZoom;
      final resolvedMinZoom = minZoom < 1.0 ? 1.0 : minZoom;
      final resolvedZoom = _currentZoomLevel.clamp(
        resolvedMinZoom,
        clampedMaxZoom,
      );

      await controller.setZoomLevel(resolvedZoom);

      if (!mounted) return;
      setState(() {
        _minZoomLevel = resolvedMinZoom;
        _maxZoomLevel = clampedMaxZoom;
        _currentZoomLevel = resolvedZoom;
        _baseZoomLevel = resolvedZoom;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _minZoomLevel = 1.0;
        _maxZoomLevel = 1.0;
        _currentZoomLevel = 1.0;
        _baseZoomLevel = 1.0;
      });
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    if (_scanMode != ScanMode.food || _currentView != AppView.scanner) return;
    _baseZoomLevel = _currentZoomLevel;
  }

  Future<void> _handleScaleUpdate(ScaleUpdateDetails details) async {
    if (_scanMode != ScanMode.food || _currentView != AppView.scanner) return;
    if (details.pointerCount < 2) return;

    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;

    final nextZoom = (_baseZoomLevel * details.scale).clamp(
      _minZoomLevel,
      _maxZoomLevel,
    );
    if ((nextZoom - _currentZoomLevel).abs() < 0.02) return;

    try {
      await controller.setZoomLevel(nextZoom);
      if (!mounted) return;
      setState(() => _currentZoomLevel = nextZoom);
    } catch (_) {
      // Ignore zoom errors and keep camera interaction responsive.
    }
  }

  Future<void> _setZoomLevel(double value) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;

    final nextZoom = value.clamp(_minZoomLevel, _maxZoomLevel);
    try {
      await controller.setZoomLevel(nextZoom);
      if (!mounted) return;
      setState(() {
        _currentZoomLevel = nextZoom;
        _baseZoomLevel = nextZoom;
      });
    } catch (_) {
      // Ignore zoom errors and keep camera interaction responsive.
    }
  }

  Future<void> _loadNutritionData({required bool showLoader}) async {
    // 1. Instant Cache-First Load
    try {
      final localDiary = await NutritionService.getCachedDiary(_selectedDate);
      final localSummary = await NutritionService.getCachedSummary(_selectedDate);
      final localGoals = await NutritionService.getCachedGoals();

      final hasLocalData = localDiary.values.any((entries) => entries.isNotEmpty);
      if (mounted) {
        setState(() {
          _diary = _mapDiaryEntries(localDiary);
          _summary = localSummary;
          if (localGoals.hasAnyTarget) {
            _goals = localGoals;
          }
          if (showLoader && !hasLocalData) {
            _isLoadingDiary = true;
          }
        });
      }
    } catch (_) {
      if (showLoader && mounted) {
        setState(() => _isLoadingDiary = true);
      }
    }

    // 2. Trigger pending offline sync in background
    unawaited(NutritionService.syncPendingDiaryOperations());

    // 3. Background Network Refresh (Stale-While-Revalidate)
    try {
      final results = await Future.wait<Object?>([
        NutritionService.getDiary(_selectedDate),
        () async { try { return await NutritionService.getSummary(_selectedDate); } catch (_) { return null; } }(),
        () async { try { return await NutritionService.getGoals(); } catch (_) { return _goals; } }(),
      ]);

      final diary =
          results[0] as Map<NutritionMealType, List<NutritionDiaryEntry>>;
      final summary = results[1] as NutritionSummary?;
      final goals = results[2] as NutritionGoals? ?? _goals;

      final resolvedSummary = summary != null
          ? summary.copyWith(goals: goals.hasAnyTarget ? goals : summary.goals)
          : NutritionSummary.fromDiary(
              date: _selectedDate,
              meals: diary,
              goals: goals,
            );

      if (!mounted) return;
      setState(() {
        _diary = _mapDiaryEntries(diary);
        _summary = resolvedSummary;
        _goals = resolvedSummary.goals;
        if (_goals.hasAnyTarget) {
          _goalsBackfillResolved = true;
        }
        _isLoadingDiary = false;
      });

      if (!_goals.hasAnyTarget) {
        unawaited(_backfillGoalsIfNeeded());
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _isLoadingDiary = false);
      if (_diary.values.every((entries) => entries.isEmpty)) {
        _showMessage(error.toString());
      }
      if (!_goals.hasAnyTarget) {
        unawaited(_backfillGoalsIfNeeded());
      }
    }
  }

  Future<void> _handleScan() async {
    PerfLogger.startSession('Nutrition');

    if (_scanMode != ScanMode.food) {
      _runLocalScanFlow();
      return;
    } else {
      _foodResult = FoodItem(
        id: '',
        name: '',
        calories: 0,
        protein: 0,
        carbs: 0,
        fat: 0,
        fiber: 0,
        icon: '🥑',
        serving: '',
      );
      _scanImageUrl = null;
    }

    final image = _scanMode == ScanMode.food
        ? await _captureFoodImage()
        : await _pickFoodImage();
    if (image == null) {
      await PerfLogger.endSession(
        'Nutrition',
        status: 'FAILED',
        errorStep: 'Image Pick / Camera Capture',
        error: 'User cancelled',
      );
      return;
    }
    _isScanCancelled = false;
    _scanClient = http.Client();
    setState(() {
      _currentView = AppView.scanning;
      _scanProgress = 0;
    });

    try {
      final processedImage = await PerfLogger.track<File>(
        'Nutrition',
        'Image Compression & Crop',
        () => ImageCompressionService.compressAndResize(file: image),
      );

      if (!mounted || _isScanCancelled) return;

      final results = await Future.wait<Object?>([
        NutritionService.scanFood(processedImage, client: _scanClient),
        _simulateFoodScanProgress(),
      ]);

      if (!mounted || _isScanCancelled) return;
      final scanResult = results.first as NutritionScanResult;

      if (!mounted || _isScanCancelled) return;
      if (!scanResult.isFood) {
        setState(() => _currentView = AppView.scanner);
        _showMessage(
          scanResult.message ??
              'This does not appear to be a food image. Please try another photo.',
        );
        await PerfLogger.endSession(
          'Nutrition',
          status: 'FAILED',
          errorStep: 'scanFood API',
          error: scanResult.message ?? 'Not food',
        );
        return;
      }

      setState(() => _scanProgress = 100);
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted || _isScanCancelled) return;

      final renderSw = Stopwatch()..start();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        renderSw.stop();
        PerfLogger.log(
          'Nutrition',
          'Result Screen',
          renderSw.elapsedMilliseconds,
        );
        PerfLogger.pauseSession('Nutrition');
      });

      setState(() {
        _foodResult = _foodItemFromScanResult(scanResult);
        _scanImageUrl = scanResult.imageUrl;
        _currentView = AppView.result;
      });
    } catch (error) {
      if (!mounted || _isScanCancelled) return;
      await PerfLogger.endSession(
        'Nutrition',
        status: 'FAILED',
        errorStep: 'scanFood API',
        error: error.toString(),
      );
      setState(() => _currentView = AppView.scanner);
      _showMessage(error.toString());
    }
  }

  void _cancelScanning() {
    _isScanCancelled = true;
    _scanTimer?.cancel();
    try {
      _scanClient?.close();
    } catch (_) {}
    _scanClient = null;

    if (!mounted) return;
    setState(() {
      _currentView = AppView.scanner;
      _scanProgress = 0;
    });
  }

  Future<void> _handleAddToDiary() async {
    await _submitDiaryItem(
      item: NutritionFoodItem(
        name: _foodResult.name,
        calories: _foodResult.calories.toDouble(),
        protein: _foodResult.protein.toDouble(),
        carbs: _foodResult.carbs.toDouble(),
        fat: _foodResult.fat.toDouble(),
        fiber: _foodResult.fiber.toDouble(),
        icon: _foodResult.icon,
        servingDescription: _foodResult.serving,
      ),
      source: 'ai_scan',
      imageUrl: _scanImageUrl,
      onSuccess: () async {
        setState(() {
          _scanImageUrl = null;
          _currentView = AppView.diary;
        });
      },
    );
    return;

    setState(() {
      _diary[_selectedMeal]!.add(_foodResult);
      _currentView = AppView.diary;
    });
  }

  Future<void> _submitDiaryItem({
    required NutritionFoodItem item,
    required String source,
    required VoidCallback onSuccess,
    String? imageUrl,
  }) async {
    if (_isSubmittingDiary) return;

    setState(() => _isSubmittingDiary = true);
    try {
      await NutritionService.addDiaryEntry(
        date: _selectedDate,
        mealType: _selectedMeal.nutritionMealType,
        foodItem: item,
        source: source,
        imageUrl: imageUrl,
      );
      await PerfLogger.track<void>('Nutrition', 'Diary Refresh', () async {
        await _loadNutritionData(showLoader: false);
      });
      await PerfLogger.endSession('Nutrition', status: 'SUCCESS');
      if (!mounted) return;
      onSuccess();
    } catch (error) {
      await PerfLogger.endSession(
        'Nutrition',
        status: 'FAILED',
        errorStep: 'Add Diary API',
        error: error.toString(),
      );
      if (!mounted) return;
      _showMessage(error.toString());
    } finally {
      if (mounted) {
        setState(() => _isSubmittingDiary = false);
      }
    }
  }

  Future<void> _simulateFoodScanProgress() async {
    _scanTimer?.cancel();
    const steps = <double>[12, 24, 38, 54, 69, 83, 95];

    for (final value in steps) {
      await Future.delayed(const Duration(milliseconds: 150));
      if (!mounted || _currentView != AppView.scanning) return;
      setState(() => _scanProgress = value);
    }
  }

  void _runLocalScanFlow() {
    setState(() {
      _currentView = AppView.scanning;
      _scanProgress = 0;
    });

    _scanTimer = Timer.periodic(const Duration(milliseconds: 150), (timer) {
      setState(() {
        _scanProgress += 10;
        if (_scanProgress >= 100) {
          timer.cancel();
          Future.delayed(const Duration(milliseconds: 300), () {
            if (!mounted) return;
            setState(() {
              if (_scanMode == ScanMode.health) {
                _currentView = AppView.healthDashboard;
              } else if (_scanMode == ScanMode.board) {
                _currentView = AppView.boardPost;
              } else {
                _currentView = AppView.result;
              }
            });
          });
        }
      });
    });
  }

  Future<File?> _pickFoodImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Take Photo'),
                onTap: () => Navigator.of(context).pop(ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose From Gallery'),
                onTap: () => Navigator.of(context).pop(ImageSource.gallery),
              ),
            ],
          ),
        );
      },
    );

    if (source == null) return null;
    final permissionGranted = await PerfLogger.track<bool>(
      'Nutrition',
      'Permission Check',
      () async {
        if (source == ImageSource.camera) {
          return await AppPermissionService.requestCamera();
        } else {
          return await AppPermissionService.requestGalleryImages();
        }
      },
    );
    if (!permissionGranted) return null;

    final picked = await PerfLogger.track<XFile?>(
      'Nutrition',
      'Image Pick / Camera Capture',
      () async {
        return await _imagePicker.pickImage(source: source, imageQuality: 92);
      },
    );
    if (picked == null) return null;
    return File(picked.path);
  }

  Future<File?> _captureFoodImage() async {
    final controller = _cameraController;
    if (controller != null && !controller.value.isInitialized) {
      try {
        await _cameraInitFuture;
      } catch (_) {
        // Fall back to the existing picker flow below.
      }
    }

    if (controller == null || !controller.value.isInitialized) {
      return _pickFoodImage();
    }

    try {
      final image = await PerfLogger.track<XFile>(
        'Nutrition',
        'Image Pick / Camera Capture',
        () async {
          return await controller.takePicture();
        },
      );
      return File(image.path);
    } catch (error) {
      _showMessage('Could not capture photo. Please try again.');
      return null;
    }
  }

  Map<MealType, List<FoodItem>> _mapDiaryEntries(
    Map<NutritionMealType, List<NutritionDiaryEntry>> diary,
  ) {
    final mapped = <MealType, List<FoodItem>>{
      for (final meal in MealType.values) meal: <FoodItem>[],
    };

    for (final entry in diary.entries) {
      final seenIds = <String>{};
      final items = <FoodItem>[];
      for (final item in entry.value) {
        if (item.id.isNotEmpty && !seenIds.add(item.id)) {
          continue;
        }
        items.add(
          _foodItemFromNutrition(
            item.item,
            id: item.id,
            fallbackServing: item.item.servingDescription ?? '1 serving',
            imageUrl: item.imageUrl,
          ),
        );
      }
      mapped[entry.key.mealType] = items;
    }

    return mapped;
  }

  FoodItem _foodItemFromNutrition(
    NutritionFoodItem item, {
    String? id,
    String? fallbackServing,
    String? imageUrl,
  }) {
    return FoodItem(
      id: id ?? item.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
      name: item.name,
      calories: item.calories.round(),
      protein: item.protein.round(),
      carbs: item.carbs.round(),
      fat: item.fat.round(),
      fiber: item.fiber.round(),
      icon: item.icon.trim().isNotEmpty ? item.icon : '\u{1F37D}\uFE0F',
      serving: item.servingDescription ?? fallbackServing ?? '1 serving',
      imageUrl: imageUrl,
    );
  }

  FoodItem _foodItemFromScanResult(NutritionScanResult result) {
    final displayItem = result.total ?? result.items.first;
    final displayName = result.items.length == 1
        ? result.items.first.name
        : 'Scanned Meal';
    final serving =
        displayItem.servingDescription ??
        (result.items.length == 1
            ? '1 serving'
            : '${result.items.length} items detected');

    return FoodItem(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: displayName,
      calories: displayItem.calories.round(),
      protein: displayItem.protein.round(),
      carbs: displayItem.carbs.round(),
      fat: displayItem.fat.round(),
      fiber: displayItem.fiber.round(),
      icon:
          result.items.length == 1 && result.items.first.icon.trim().isNotEmpty
          ? result.items.first.icon
          : '\u{1F37D}\uFE0F',
      serving: serving,
      imageUrl: result.imageUrl,
    );
  }

  double _extractServingGrams(String? servingDescription) {
    final match = RegExp(
      r'(\d+(?:\.\d+)?)\s*g',
      caseSensitive: false,
    ).firstMatch(servingDescription ?? '');
    return double.tryParse(match?.group(1) ?? '') ?? 0;
  }

  String _formatEditableNumber(double value) {
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 0.01) {
      return rounded.toInt().toString();
    }
    return value.toStringAsFixed(1);
  }

  void _showMessage(String message) {
    final cleanMessage = message.replaceFirst('Exception: ', '').trim();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cleanMessage.isEmpty ? 'Something went wrong.' : cleanMessage,
        ),
      ),
    );
  }

  NutritionGoals get _effectiveGoals =>
      _summary?.goals.hasAnyTarget == true ? _summary!.goals : _goals;

  Future<void> _showGoalsSheet() async {
    NutritionGoals? recommendedGoals;
    try {
      Map<String, dynamic>? onboardingData;
      try {
        final onboardingRes = await OnboardingService.getOnboarding();
        if (onboardingRes.success) {
          onboardingData = onboardingRes.data;
        }
      } catch (_) {}

      UserProfileExtended? profile;
      try {
        profile = await UserAliasService.getProfile();
      } catch (_) {}
      recommendedGoals = CaloriePlanCalculator.tryCalculateFromSources(
        onboardingData: onboardingData,
        profile: profile,
      )?.toNutritionGoals();
    } catch (_) {}

    if (!mounted) return;
    final saved = await NutritionGoalsEditorSheet.show(
      context,
      initialGoals: _effectiveGoals,
      recommendedGoals: recommendedGoals,
      onSaved: (updated) async {
        if (!mounted) return;
        setState(() {
          _goals = updated;
          _goalsBackfillResolved = true;
          if (_summary != null) {
            _summary = _summary!.copyWith(goals: updated);
          }
        });
        await _loadNutritionData(showLoader: false);
      },
    );
    if (saved != null && mounted) {
      _showMessage('Nutrition goals updated.');
    }
  }

  // --- UI Builders ---

  @override
  Widget build(BuildContext context) {
    final isScannerView =
        _currentView == AppView.scanner || _currentView == AppView.scanning;

    if (isScannerView) {
      if (!_isCameraReady &&
          _cameraController == null &&
          !_isCameraInitializing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_initializeCamera());
        });
      }
    } else {
      if (_cameraController != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_disposeCameraInternal());
        });
      }
    }

    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          try {
            ScaffoldMessenger.of(context).clearSnackBars();
          } catch (_) {}
        }
      },
      child: Scaffold(
        body: isScannerView
            ? Container(color: Colors.white, child: _buildCurrentView())
            : SafeArea(
                child: Container(
                  color: const Color(0xFFF9F9F9),
                  child: _buildCurrentView(),
                ),
              ),
      ),
    );
  }

  Widget _buildCurrentView() {
    switch (_currentView) {
      case AppView.scanner:
      case AppView.scanning:
        return _buildScanner();
      case AppView.result:
        return _buildResult();
      case AppView.diary:
        return _buildDiary();
      case AppView.healthDashboard:
        return _buildHealthDashboard();
      case AppView.boardPost:
        return _buildBoardPost();
    }
  }

  // --- 1. Scanner View ---
  Widget _buildScanner() {
    return Stack(
      children: [
        Positioned.fill(child: _buildScannerCameraArea()),
        SafeArea(
          child: Column(
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: () {
                        setState(() {
                          _cameFromScanner = true;
                          _currentView = AppView.diary;
                        });
                        unawaited(_loadNutritionData(showLoader: true));
                      },
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.grey[100],
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.menu_book_rounded,
                          size: 22,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                    const Text(
                      'Scanner',
                      style: TextStyle(
                        fontSize: 20,
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 42),
                  ],
                ),
              ),

              Expanded(
                child: _currentView == AppView.scanner
                    ? Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 32),
                          child: Text(
                            _scanMode == ScanMode.food
                                ? 'Position food in frame'
                                : _scanMode == ScanMode.health
                                ? 'Position medical report in frame'
                                : 'Position yourself in frame for progress pic',
                            style: TextStyle(
                              color: Colors.white.withOpacity(0.7),
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Bottom Controls
              Padding(
                padding: const EdgeInsets.only(bottom: 40, left: 24, right: 24),
                child: Column(
                  children: [
                    // Mode Selector
                    Container(
                      margin: const EdgeInsets.only(bottom: 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.grey[100],
                        borderRadius: BorderRadius.circular(30),
                        border: Border.all(color: Colors.grey[200]!),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildModeBtn(
                            'Food',
                            ScanMode.food,
                            const Color(0xFF14AE5C),
                          ),
                          const SizedBox(width: 8),
                          _buildModeBtn(
                            'Health',
                            ScanMode.health,
                            const Color(0xFF5C6DFF),
                          ),
                        ],
                      ),
                    ),

                    // Shutter
                    GestureDetector(
                      onTap: _currentView == AppView.scanning
                          ? null
                          : () {
                              unawaited(_handleScan());
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.grey[300]!,
                            width: 4,
                          ),
                        ),
                        padding: const EdgeInsets.all(4),
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.1),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.camera_alt,
                            size: 30,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),

                    if (_scanMode == ScanMode.food)
                      OutlinedButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const SearchMealsPage(),
                            ),
                          ).then((_) async {
                            await _loadNutritionData(showLoader: false);
                          });
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.black,
                          backgroundColor: Colors.green,
                          side: BorderSide(color: Colors.green[300]!),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(25),
                          ),
                        ),
                        child: const Text(
                          'Enter Details Manually',
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildScannerCameraArea() {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Container(
          width: double.infinity,
          height: double.infinity,
          color: const Color(0xFF1A1C20),
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onScaleStart: _handleScaleStart,
                  onScaleUpdate: _handleScaleUpdate,
                  child: _buildCameraPreviewLayer(constraints),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.grey[700]!.withOpacity(0.2),
                        Colors.grey[900]!.withOpacity(0.35),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 24,
                left: 24,
                child: _buildCorner(isTop: true, isLeft: true),
              ),
              Positioned(
                top: 24,
                right: 24,
                child: _buildCorner(isTop: true, isLeft: false),
              ),
              Positioned(
                bottom: 24,
                left: 24,
                child: _buildCorner(isTop: false, isLeft: true),
              ),
              Positioned(
                bottom: 24,
                right: 24,
                child: _buildCorner(isTop: false, isLeft: false),
              ),
              if (_scanMode == ScanMode.food &&
                  _currentView == AppView.scanner &&
                  _maxZoomLevel > _minZoomLevel)
                Positioned(
                  left: 24,
                  right: 24,
                  bottom: 168,
                  child: _buildZoomControl(),
                ),
              if (_currentView == AppView.scanning)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 150),
                  top: (_scanProgress / 100) * constraints.maxHeight,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFF14AE5C),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF14AE5C),
                          blurRadius: 15,
                        ),
                      ],
                    ),
                  ),
                ),
              if (_currentView == AppView.scanning)
                Container(
                  color: Colors.white.withOpacity(0.8),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.search,
                          size: 36,
                          color: Color(0xFF14AE5C),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _scanMode == ScanMode.health
                              ? 'Extracting Data...'
                              : _scanMode == ScanMode.board
                              ? 'Capturing...'
                              : 'Analyzing...',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 18,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_scanProgress.toInt()}%',
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: _cancelScanning,
                          icon: const Icon(Icons.close, size: 16, color: Colors.black87),
                          label: const Text(
                            'Cancel',
                            style: TextStyle(
                              color: Colors.black87,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: Colors.grey[400]!),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildZoomControl() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.42),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withOpacity(0.16)),
      ),
      child: Row(
        children: [
          Text(
            '${_currentZoomLevel.toStringAsFixed(1)}x',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: const Color(0xFF14AE5C),
                inactiveTrackColor: Colors.white.withOpacity(0.28),
                thumbColor: Colors.white,
                overlayColor: const Color(0xFF14AE5C).withOpacity(0.16),
              ),
              child: Slider(
                value: _currentZoomLevel.clamp(_minZoomLevel, _maxZoomLevel),
                min: _minZoomLevel,
                max: _maxZoomLevel,
                onChanged: (value) {
                  unawaited(_setZoomLevel(value));
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraPreviewLayer(BoxConstraints constraints) {
    final controller = _cameraController;
    final canShowCamera =
        _isCameraReady && controller != null && controller.value.isInitialized;

    if (!canShowCamera) {
      return Center(
        child: Icon(
          _scanMode == ScanMode.health
              ? Icons.science
              : _scanMode == ScanMode.board
              ? Icons.person
              : Icons.image,
          size: 64,
          color: Colors.white.withOpacity(0.2),
        ),
      );
    }

    final previewAspect = 1 / controller.value.aspectRatio;
    final containerAspect = constraints.maxWidth / constraints.maxHeight;
    double w, h;
    if (containerAspect > previewAspect) {
      w = constraints.maxWidth;
      h = constraints.maxWidth / previewAspect;
    } else {
      h = constraints.maxHeight;
      w = constraints.maxHeight * previewAspect;
    }

    return ClipRect(
      child: Center(
        child: SizedBox(
          width: w,
          height: h,
          child: CameraPreview(controller),
        ),
      ),
    );
  }

  Widget _buildCorner({required bool isTop, required bool isLeft}) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        border: Border(
          top: isTop
              ? const BorderSide(color: Colors.white, width: 4)
              : BorderSide.none,
          bottom: !isTop
              ? const BorderSide(color: Colors.white, width: 4)
              : BorderSide.none,
          left: isLeft
              ? const BorderSide(color: Colors.white, width: 4)
              : BorderSide.none,
          right: !isLeft
              ? const BorderSide(color: Colors.white, width: 4)
              : BorderSide.none,
        ),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(isTop && isLeft ? 24 : 0),
          topRight: Radius.circular(isTop && !isLeft ? 24 : 0),
          bottomLeft: Radius.circular(!isTop && isLeft ? 24 : 0),
          bottomRight: Radius.circular(!isTop && !isLeft ? 24 : 0),
        ),
      ),
    );
  }

  Widget _buildModeBtn(String title, ScanMode mode, Color activeColor) {
    bool isActive = _scanMode == mode;
    return GestureDetector(
      onTap: () => setState(() => _scanMode = mode),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        color: Colors.transparent,
        child: Text(
          title,
          style: TextStyle(
            color: isActive ? activeColor : Colors.grey[500],
            fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
            fontSize: 14,
          ),
        ),
      ),
    );
  }

  void _showEditScannedResultSheet() {
    final nameController = TextEditingController(text: _foodResult.name);

    double initialQty = 1.0;
    String initialUnit = 'serving';
    final cleanServing = _foodResult.serving.trim();
    final regExp = RegExp(r'^([\d\.]+)\s*(.*)$');
    final match = regExp.firstMatch(cleanServing);
    if (match != null) {
      initialQty = double.tryParse(match.group(1) ?? '') ?? 1.0;
      final unit = match.group(2)?.trim() ?? 'serving';
      initialUnit = unit.isEmpty ? 'serving' : unit;
    }

    final qtyController = TextEditingController(
      text: initialQty == initialQty.toInt() ? initialQty.toInt().toString() : initialQty.toString(),
    );

    String selectedUnit = ['serving', 'grams', 'ml', 'cup', 'oz'].contains(initialUnit)
        ? initialUnit
        : 'serving';

    final calController = TextEditingController(text: _foodResult.calories.toString());
    final proController = TextEditingController(text: _foodResult.protein.toString());
    final carbController = TextEditingController(text: _foodResult.carbs.toString());
    final fatController = TextEditingController(text: _foodResult.fat.toString());
    final fibController = TextEditingController(text: _foodResult.fiber.toString());

    bool isFetchingNutrition = false;
    List<NutritionFoodItem> foodSuggestions = [];
    Timer? debounceTimer;
    String? autoFillStatus;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            Future<void> autoFillForFood(NutritionFoodItem food) async {
              nameController.text = food.name;
              calController.text = food.calories.round().toString();
              proController.text = food.protein.round().toString();
              carbController.text = food.carbs.round().toString();
              fatController.text = food.fat.round().toString();
              fibController.text = food.fiber.round().toString();
              if (food.servingDescription != null && food.servingDescription!.trim().isNotEmpty) {
                final m = regExp.firstMatch(food.servingDescription!.trim());
                if (m != null) {
                  final q = double.tryParse(m.group(1) ?? '') ?? 1.0;
                  final u = m.group(2)?.trim() ?? 'serving';
                  qtyController.text = q == q.toInt() ? q.toInt().toString() : q.toString();
                  if (['serving', 'grams', 'ml', 'cup', 'oz'].contains(u)) {
                    selectedUnit = u;
                  }
                }
              }
              setSheetState(() {
                foodSuggestions = [];
                autoFillStatus = 'Auto-filled values for ${food.name}!';
              });
            }

            Future<void> fetchNutritionForName(String query) async {
              final clean = query.trim();
              if (clean.isEmpty) return;
              setSheetState(() {
                isFetchingNutrition = true;
                autoFillStatus = null;
              });
              try {
                final results = await NutritionService.searchFood(clean);
                if (results.isNotEmpty) {
                  await autoFillForFood(results.first);
                } else {
                  final parsedResult = await NutritionService.parseVoiceText(clean);
                  if (parsedResult.items.isNotEmpty) {
                    await autoFillForFood(parsedResult.items.first);
                  } else {
                    setSheetState(() {
                      autoFillStatus = 'No nutrition data found for "$clean". Enter values manually.';
                    });
                  }
                }
              } catch (_) {
                setSheetState(() {
                  autoFillStatus = 'Failed to fetch values. You can enter them manually.';
                });
              } finally {
                setSheetState(() => isFetchingNutrition = false);
              }
            }

            return Container(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: Colors.grey[300],
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Edit Scanned Food',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 20, color: Colors.grey),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameController,
                      decoration: InputDecoration(
                        labelText: 'Food Name',
                        hintText: 'e.g. Chicken Rice',
                        suffixIcon: isFetchingNutrition
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : IconButton(
                                icon: const Icon(Icons.auto_awesome, color: Color(0xFF14AE5C), size: 20),
                                tooltip: 'Auto-fill nutrition values for name',
                                onPressed: () => fetchNutritionForName(nameController.text),
                              ),
                        border: const OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(12)),
                        ),
                      ),
                      onChanged: (val) {
                        debounceTimer?.cancel();
                        if (val.trim().length >= 3) {
                          debounceTimer = Timer(const Duration(milliseconds: 350), () async {
                            try {
                              final suggestions = await NutritionService.searchFood(val.trim());
                              setSheetState(() {
                                foodSuggestions = suggestions.take(4).toList();
                              });
                            } catch (_) {}
                          });
                        } else {
                          setSheetState(() {
                            foodSuggestions = [];
                          });
                        }
                      },
                    ),
                    if (foodSuggestions.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: foodSuggestions.map((sug) {
                          return ActionChip(
                            label: Text(
                              '${sug.name} (${sug.calories.round()} kcal)',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
                            ),
                            avatar: const Icon(Icons.bolt, size: 14, color: Color(0xFF14AE5C)),
                            backgroundColor: const Color(0xFFE8F5E9),
                            onPressed: () => autoFillForFood(sug),
                          );
                        }).toList(),
                      ),
                    ],
                    if (autoFillStatus != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: autoFillStatus!.startsWith('Auto-filled')
                              ? const Color(0xFFE8F5E9)
                              : Colors.orange[50],
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          autoFillStatus!,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: autoFillStatus!.startsWith('Auto-filled')
                                ? const Color(0xFF14AE5C)
                                : Colors.orange[900],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton.icon(
                          onPressed: isFetchingNutrition
                              ? null
                              : () => fetchNutritionForName(nameController.text),
                          icon: const Icon(Icons.refresh, size: 15),
                          label: const Text(
                            'Auto-calculate values',
                            style: TextStyle(fontSize: 12),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF14AE5C),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Quantity',
                              hintText: '1.0',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(12)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: ['serving', 'grams', 'ml', 'cup', 'oz'].contains(selectedUnit) ? selectedUnit : 'serving',
                            decoration: const InputDecoration(
                              labelText: 'Unit',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(12)),
                              ),
                            ),
                            items: const [
                              DropdownMenuItem(value: 'serving', child: Text('serving')),
                              DropdownMenuItem(value: 'grams', child: Text('grams')),
                              DropdownMenuItem(value: 'ml', child: Text('ml')),
                              DropdownMenuItem(value: 'cup', child: Text('cup')),
                              DropdownMenuItem(value: 'oz', child: Text('oz')),
                            ],
                            onChanged: (val) {
                              if (val != null) {
                                setSheetState(() {
                                  selectedUnit = val;
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Nutrition Info (Optional)',
                        style: TextStyle(fontWeight: FontWeight.bold, color: Colors.black54, fontSize: 13),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: calController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Calories',
                              suffixText: 'kcal',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(10)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: proController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Protein',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(10)),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: carbController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Carbs',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(10)),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: fatController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Fat',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(10)),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: fibController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Fiber',
                              suffixText: 'g',
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.all(Radius.circular(10)),
                              ),
                            ),
                          ),
                        ),
                        const Expanded(child: SizedBox()),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF14AE5C),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                            onPressed: () {
                              final name = nameController.text.trim();
                              if (name.isEmpty) return;

                              final qty = double.tryParse(qtyController.text) ?? 1.0;
                              final calories = double.tryParse(calController.text) ?? 0.0;
                              final protein = double.tryParse(proController.text) ?? 0.0;
                              final carbs = double.tryParse(carbController.text) ?? 0.0;
                              final fat = double.tryParse(fatController.text) ?? 0.0;
                              final fiber = double.tryParse(fibController.text) ?? 0.0;

                              final servingDesc = '$qty $selectedUnit';

                              setState(() {
                                _foodResult = FoodItem(
                                  id: _foodResult.id,
                                  name: name,
                                  calories: calories.round(),
                                  protein: protein.round(),
                                  carbs: carbs.round(),
                                  fat: fat.round(),
                                  fiber: fiber.round(),
                                  icon: _foodResult.icon,
                                  serving: servingDesc,
                                  imageUrl: _foodResult.imageUrl,
                                );
                              });

                              Navigator.pop(context);
                            },
                            child: const Text('Save', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // --- 2. Result View ---
  Widget _buildResult() {
    double totalMacros =
        (_foodResult.protein +
                _foodResult.carbs +
                _foodResult.fat +
                _foodResult.fiber)
            .toDouble();

    return Container(
      color: const Color(0xFFF8F9FA),
      child: Column(
        children: [
          // Hero Header Image area
          SizedBox(
            height: 360,
            child: Stack(
              children: [
                CachedNetworkImage(
                  imageUrl: _scanImageUrl ??
                      'https://images.unsplash.com/photo-1541519227354-08fa5d50c44d?auto=format&fit=crop&w=800&q=80',
                  width: double.infinity,
                  height: double.infinity,
                  fit: BoxFit.cover,
                  placeholder: (context, url) => Container(
                    color: const Color(0xFFE5E7EB),
                    child: const Center(
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF14AE5C),
                      ),
                    ),
                  ),
                  errorWidget: (context, url, error) => Container(
                    color: const Color(0xFFE5E7EB),
                    child: const Icon(
                      Icons.image_not_supported_outlined,
                      color: Colors.grey,
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withOpacity(0.6),
                        Colors.transparent,
                        Colors.black.withOpacity(0.3),
                      ],
                    ),
                  ),
                ),
                // Custom App Bar overlaid
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildBlurBtn(
                        Icons.chevron_left,
                        () => setState(() => _currentView = AppView.scanner),
                      ),
                      _buildBlurBtn(Icons.bookmark_border, () {}),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Overlapping Sheet
          Expanded(
            child: Container(
              transform: Matrix4.translationValues(0, -40, 0),
              decoration: BoxDecoration(
                color: const Color(0xFFF8F9FA),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(40),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 20,
                    offset: const Offset(0, -10),
                  ),
                ],
              ),
              child: Column(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                      child: Column(
                        children: [
                          // Title with Edit Action & Badges
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  _foodResult.name,
                                  style: const TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.black87,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: _showEditScannedResultSheet,
                                child: Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: Colors.grey[200],
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.edit,
                                    size: 18,
                                    color: Colors.black87,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Not accurate? Tap pencil to edit or auto-calculate.',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.black45,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _buildBadge(
                                Icons.local_fire_department,
                                '${_foodResult.calories} kcal',
                                const Color(0xFFF29C38),
                                const Color(0xFFFFF4E5),
                              ),
                              const SizedBox(width: 12),
                              _buildBadge(
                                Icons.scale,
                                _foodResult.serving,
                                const Color(0xFFA056F3),
                                const Color(0xFFF3E5F5),
                              ),
                            ],
                          ),
                          const SizedBox(height: 32),

                          // 4-Column Macros
                          Row(
                            children: [
                              Expanded(
                                child: _buildLinearMacroCard(
                                  'Pro',
                                  _foodResult.protein,
                                  totalMacros,
                                  const Color(0xFFF29C38),
                                  const Color(0xFFFFF4E5),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildLinearMacroCard(
                                  'Carb',
                                  _foodResult.carbs,
                                  totalMacros,
                                  const Color(0xFF14AE5C),
                                  const Color(0xFFE8F5E9),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildLinearMacroCard(
                                  'Fat',
                                  _foodResult.fat,
                                  totalMacros,
                                  const Color(0xFFA056F3),
                                  const Color(0xFFF3E5F5),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildLinearMacroCard(
                                  'Fibr',
                                  _foodResult.fiber,
                                  totalMacros,
                                  const Color(0xFF3B82F6),
                                  const Color(0xFFEBF5FF),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 32),

                          // Log Meal Box
                          Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(32),
                              border: Border.all(color: Colors.grey[200]!),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.check_circle,
                                      color: Color(0xFF14AE5C),
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                    const Text(
                                      'Log Meal To:',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                GridView.count(
                                  crossAxisCount: 2,
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  childAspectRatio: 2.8,
                                  mainAxisSpacing: 12,
                                  crossAxisSpacing: 12,
                                  children: MealType.values
                                      .map((meal) => _buildMealSelectBtn(meal))
                                      .toList(),
                                ),
                                const SizedBox(height: 20),
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    onPressed: _isSubmittingDiary
                                        ? null
                                        : () {
                                            PerfLogger.resumeSession(
                                              'Nutrition',
                                            );
                                            PerfLogger.logStart(
                                              'Nutrition',
                                              'User tapped Add To Diary',
                                            );
                                            unawaited(_handleAddToDiary());
                                          },
                                    icon: const Icon(
                                      Icons.add,
                                      color: Colors.white,
                                    ),
                                    label: Text(
                                      _isSubmittingDiary
                                          ? 'Adding...'
                                          : 'Add to Diary',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF14AE5C),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 16,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      elevation: 4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBlurBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.3),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withOpacity(0.4)),
        ),
        child: Icon(icon, color: Colors.white, size: 24),
      ),
    );
  }

  Widget _buildBadge(IconData icon, String text, Color color, Color bgColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey[100]!),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLinearMacroCard(
    String label,
    int value,
    double total,
    Color color,
    Color bgTint,
  ) {
    double percent = total > 0 ? value / total : 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
      decoration: BoxDecoration(
        color: bgTint,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.6)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 4),
              Text(
                label.toUpperCase(),
                style: TextStyle(
                  color: color,
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value.toString(),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  color: Colors.black87,
                ),
              ),
              const Text(
                'g',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 4,
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.05),
              borderRadius: BorderRadius.circular(2),
            ),
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: percent,
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMealSelectBtn(MealType meal) {
    bool isSelected = _selectedMeal == meal;
    return GestureDetector(
      onTap: () => setState(() => _selectedMeal = meal),
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF14AE5C) : Colors.grey[50],
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? Colors.transparent : Colors.grey[200]!,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: const Color(0xFF14AE5C).withOpacity(0.3),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ]
              : [],
        ),
        child: Text(
          meal.toString().split('.').last.toUpperCase(),
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.grey[500],
            fontSize: 11,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
          ),
        ),
      ),
    );
  }

  Future<void> _deleteFoodItem(FoodItem targetItem, MealType targetMeal) async {
    final originalIndex =
        _diary[targetMeal]?.indexWhere((item) => item.id == targetItem.id) ?? -1;

    setState(() {
      _diary[targetMeal]?.removeWhere((item) => item.id == targetItem.id);
      if (_summary != null) {
        _summary = _summary!.copyWith(
          totalCalories: math.max(0, _summary!.totalCalories - targetItem.calories),
          totalProtein: math.max(0, _summary!.totalProtein - targetItem.protein),
          totalCarbs: math.max(0, _summary!.totalCarbs - targetItem.carbs),
          totalFat: math.max(0, _summary!.totalFat - targetItem.fat),
          totalFiber: math.max(0, _summary!.totalFiber - targetItem.fiber),
        );
      }
    });

    // 1. Immediately delete from local SQLite cache so refreshes don't restore it
    await NutritionLocalStore.deleteDiaryEntry(targetItem.id, date: _selectedDate);

    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();

    var isUndone = false;
    Timer? dismissTimer;
    final snackBarController = ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        behavior: SnackBarBehavior.floating,
        dismissDirection: DismissDirection.down,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        margin: const EdgeInsets.only(
          bottom: 90,
          left: 18,
          right: 18,
        ),
        duration: const Duration(seconds: 3),
        content: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Lottie.asset(
                'assets/animations/delete.json',
                width: 24,
                height: 24,
                fit: BoxFit.contain,
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'Log Deleted..',
              style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Undo',
          textColor: const Color(0xFF14AE5C),
          onPressed: () async {
            dismissTimer?.cancel();
            isUndone = true;
            setState(() {
              final mealList = _diary[targetMeal];
              if (mealList != null && !mealList.any((i) => i.id == targetItem.id)) {
                if (originalIndex >= 0 && originalIndex <= mealList.length) {
                  mealList.insert(originalIndex, targetItem);
                } else {
                  mealList.add(targetItem);
                }
                if (_summary != null) {
                  _summary = _summary!.copyWith(
                    totalCalories: _summary!.totalCalories + targetItem.calories,
                    totalProtein: _summary!.totalProtein + targetItem.protein,
                    totalCarbs: _summary!.totalCarbs + targetItem.carbs,
                    totalFat: _summary!.totalFat + targetItem.fat,
                    totalFiber: _summary!.totalFiber + targetItem.fiber,
                  );
                }
              }
            });

            // Restore local cache (server entry was not deleted during the undo window)
            try {
              await NutritionLocalStore.updateDiaryEntry(
                entryId: targetItem.id,
                date: _selectedDate,
                mealType: targetMeal.nutritionMealType,
                foodItem: targetItem.toNutritionFoodItem(),
                source: 'manual',
                imageUrl: targetItem.imageUrl,
              );
            } catch (_) {}
            unawaited(_loadNutritionData(showLoader: false));
          },
        ),
      ),
    );

    dismissTimer = Timer(const Duration(milliseconds: 3100), () {
      if (!isUndone && mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      }
    });

    // 2. Dispatch background server deletion
    final closedReason = await snackBarController.closed;
    dismissTimer.cancel();
    if (!isUndone && closedReason != SnackBarClosedReason.action) {
      try {
        await NutritionService.deleteDiaryEntry(targetItem.id, date: _selectedDate);
      } catch (error) {
        if (!mounted) return;
        setState(() {
          final mealList = _diary[targetMeal];
          if (mealList != null && !mealList.any((i) => i.id == targetItem.id)) {
            if (originalIndex >= 0 && originalIndex <= mealList.length) {
              mealList.insert(originalIndex, targetItem);
            } else {
              mealList.add(targetItem);
            }
          }
        });
        _showMessage('Failed to delete: $error');
      }
      unawaited(_loadNutritionData(showLoader: false));
    }
  }

  void _showEditLogBottomSheet(FoodItem food, MealType originalMeal) {
    double amount = 1.0;
    String selectedUnit = 'serving';
    double? gramsPerServing;

    final cleanServing = food.serving.trim();

    // 1. Extract parenthetical grams if present (e.g. "1 medium (182g)", "1 cup (244g)")
    final parenMatch = RegExp(
      r'\((\d+(?:\.\d+)?)\s*g\)',
      caseSensitive: false,
    ).firstMatch(cleanServing);
    if (parenMatch != null) {
      gramsPerServing = double.tryParse(parenMatch.group(1)!);
    }

    // 2. Extract leading number and unit
    final leadNumMatch = RegExp(r'^(\d+(?:\.\d+)?)\s*(.*)$').firstMatch(cleanServing);
    String detectedUnit = 'serving';
    if (leadNumMatch != null) {
      amount = double.tryParse(leadNumMatch.group(1)!) ?? 1.0;
      final rest = (leadNumMatch.group(2) ?? '').trim().toLowerCase();
      final restWithoutParen = rest.replaceAll(RegExp(r'\(.*?\)'), '').trim();
      if (restWithoutParen.startsWith('g') || restWithoutParen == 'gram' || restWithoutParen == 'grams') {
        detectedUnit = 'grams';
      } else if (restWithoutParen.startsWith('kg')) {
        detectedUnit = 'kg';
      } else if (restWithoutParen.startsWith('serving')) {
        detectedUnit = 'serving';
      } else if (restWithoutParen.isNotEmpty) {
        var u = restWithoutParen;
        if (u.endsWith('s') && u.length > 3 && !u.endsWith('ss')) {
          u = u.substring(0, u.length - 1);
        }
        detectedUnit = u;
      }
    } else {
      if (cleanServing.toLowerCase().contains('gram') || cleanServing.toLowerCase().contains('g')) {
        detectedUnit = 'grams';
        amount = 100.0;
      } else {
        detectedUnit = 'serving';
        amount = 1.0;
      }
    }
    selectedUnit = detectedUnit;

    final double effectiveGramsPerServing = gramsPerServing ?? 100.0;

    // Determine what initial multiplier was applied to reach food.calories
    final double safeInitialAmount = amount > 0 ? amount : 1.0;
    final double initialMultiplier;
    switch (selectedUnit) {
      case 'grams':
        initialMultiplier = safeInitialAmount / effectiveGramsPerServing;
        break;
      case 'kg':
        initialMultiplier =
            (safeInitialAmount * 1000.0) / effectiveGramsPerServing;
        break;
      default:
        initialMultiplier = safeInitialAmount;
        break;
    }

    final double effectiveBase =
        initialMultiplier > 0 ? initialMultiplier : 1.0;
    final double perServingCalories = food.calories / effectiveBase;
    final double perServingProtein = food.protein / effectiveBase;
    final double perServingCarbs = food.carbs / effectiveBase;
    final double perServingFat = food.fat / effectiveBase;
    final double perServingFiber = food.fiber / effectiveBase;

    double computeMultiplier(double currentAmt, String unit) {
      if (currentAmt <= 0) return 0.0;
      switch (unit) {
        case 'grams':
          return currentAmt / effectiveGramsPerServing;
        case 'kg':
          return (currentAmt * 1000.0) / effectiveGramsPerServing;
        default:
          return currentAmt;
      }
    }

    String buildServingDesc(double currentAmt, String unit) {
      final cleanAmt = currentAmt == currentAmt.roundToDouble()
          ? currentAmt.round().toString()
          : currentAmt.toString();
      switch (unit) {
        case 'grams':
          return '${cleanAmt}g';
        case 'kg':
          return '${cleanAmt}kg';
        case 'serving':
          final suffix = currentAmt == 1.0 ? 'serving' : 'servings';
          if (gramsPerServing != null && gramsPerServing > 0) {
            final totalGrams = (currentAmt * gramsPerServing).round();
            return '$cleanAmt $suffix (${totalGrams}g)';
          }
          return '$cleanAmt $suffix';
        default:
          final suffix = currentAmt == 1.0 ? unit : '${unit}s';
          if (gramsPerServing != null && gramsPerServing > 0) {
            final totalGrams = (currentAmt * gramsPerServing).round();
            return '$cleanAmt $suffix (${totalGrams}g)';
          }
          return '$cleanAmt $suffix';
      }
    }

    final amountText = amount == amount.roundToDouble()
        ? amount.round().toString()
        : amount.toString();
    final TextEditingController amountCtrl = TextEditingController(
      text: amountText,
    );

    MealType selectedMeal = originalMeal;
    bool isSaving = false;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheetState) {
            final double currentAmount =
                double.tryParse(amountCtrl.text) ?? 0.0;
            final double multiplier =
                computeMultiplier(currentAmount, selectedUnit);

            final displayCalories = (perServingCalories * multiplier).round();
            final displayProtein = _formatEditableNumber(
              perServingProtein * multiplier,
            );
            final displayCarbs = _formatEditableNumber(
              perServingCarbs * multiplier,
            );
            final displayFat = _formatEditableNumber(
              perServingFat * multiplier,
            );
            final displayFiber = _formatEditableNumber(
              perServingFiber * multiplier,
            );

            final totalText = amountCtrl.text.isEmpty ? '0' : amountCtrl.text;

            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                20,
                16,
                MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 48,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.grey[300],
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Text(
                        food.name,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Cream Highlights box
                    Container(
                      height: 80,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          // Left block (Calories)
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Total $totalText $selectedUnit',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Color(0xFF64748B),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Text(
                                    '$displayCalories',
                                    style: const TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                  const SizedBox(width: 2),
                                  const Text(
                                    'kcal',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.normal,
                                      color: Color(0xFF1E293B),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          // Right block (4 Macros: PRO, CARB, FAT, FIBR)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildMacroBadge(
                                'PRO',
                                '${displayProtein}g',
                                const Color(0xFFFE7900),
                              ),
                              const SizedBox(width: 10),
                              _buildMacroBadge(
                                'CARB',
                                '${displayCarbs}g',
                                const Color(0xFF23B177),
                              ),
                              const SizedBox(width: 10),
                              _buildMacroBadge(
                                'FAT',
                                '${displayFat}g',
                                const Color(0xFF9B5DE5),
                              ),
                              const SizedBox(width: 10),
                              _buildMacroBadge(
                                'FIBR',
                                '${displayFiber}g',
                                const Color(0xFF2C79F9),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Amount Eaten',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 6),

                    // Custom input field with selected unit on the right
                    Container(
                      width: double.infinity,
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: const Color(0xFF1E293B),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: (val) {
                                setSheetState(() {});
                              },
                              controller: amountCtrl,
                              cursorColor: const Color(0xFF14AE5C),
                              decoration: const InputDecoration(
                                border: InputBorder.none,
                                hintText: 'Enter amount',
                                hintStyle: TextStyle(
                                  fontSize: 14,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () {
                              _showEditUnitSelectionSheet(
                                context,
                                selectedUnit,
                                (newUnit) {
                                  if (newUnit == selectedUnit) return;
                                  setSheetState(() {
                                    final oldUnit = selectedUnit;
                                    selectedUnit = newUnit;
                                    final currentNum =
                                        double.tryParse(amountCtrl.text) ?? 1.0;

                                    double convertedAmt = currentNum;
                                    if ((oldUnit != 'grams' && oldUnit != 'kg') &&
                                        newUnit == 'grams') {
                                      convertedAmt =
                                          currentNum * effectiveGramsPerServing;
                                    } else if ((oldUnit != 'grams' &&
                                            oldUnit != 'kg') &&
                                        newUnit == 'kg') {
                                      convertedAmt =
                                          (currentNum * effectiveGramsPerServing) /
                                              1000.0;
                                    } else if (oldUnit == 'grams' &&
                                        (newUnit != 'grams' && newUnit != 'kg')) {
                                      convertedAmt =
                                          currentNum / effectiveGramsPerServing;
                                    } else if (oldUnit == 'kg' &&
                                        (newUnit != 'grams' && newUnit != 'kg')) {
                                      convertedAmt =
                                          (currentNum * 1000.0) /
                                              effectiveGramsPerServing;
                                    } else if (oldUnit == 'grams' &&
                                        newUnit == 'kg') {
                                      convertedAmt = currentNum / 1000.0;
                                    } else if (oldUnit == 'kg' &&
                                        newUnit == 'grams') {
                                      convertedAmt = currentNum * 1000.0;
                                    }

                                    final cleanNew = convertedAmt ==
                                            convertedAmt.roundToDouble()
                                        ? convertedAmt.round().toString()
                                        : (convertedAmt < 10
                                            ? convertedAmt.toStringAsFixed(1)
                                            : convertedAmt.round().toString());
                                    amountCtrl.text = cleanNew;
                                    amountCtrl.selection =
                                        TextSelection.fromPosition(
                                      TextPosition(offset: cleanNew.length),
                                    );
                                  });
                                },
                                customUnit: detectedUnit != 'serving' &&
                                        detectedUnit != 'grams' &&
                                        detectedUnit != 'kg'
                                    ? detectedUnit
                                    : null,
                              );
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  selectedUnit,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: Color(0xFF64748B),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.keyboard_arrow_down,
                                  color: Color(0xFF64748B),
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Log meal to:',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // 2x2 grid for meal type selection
                    Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _buildMealGridButton(
                                MealType.breakfast,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildMealGridButton(
                                MealType.lunch,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildMealGridButton(
                                MealType.dinner,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildMealGridButton(
                                MealType.snacks,
                                selectedMeal,
                                (m) => setSheetState(() => selectedMeal = m),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    Row(
                      children: [
                        InkWell(
                          onTap: isSaving
                              ? null
                              : () async {
                                  final confirm = await showDialog<bool>(
                                    context: context,
                                    builder: (ctx) => AlertDialog(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      title: const Text(
                                        'Delete Food Log?',
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF1E293B),
                                        ),
                                      ),
                                      content: Text(
                                        'Are you sure you want to delete "${food.name}" from your diary?',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.pop(ctx, false),
                                          child: const Text(
                                            'Cancel',
                                            style: TextStyle(
                                              color: Color(0xFF64748B),
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: () => Navigator.pop(ctx, true),
                                          child: const Text(
                                            'Delete',
                                            style: TextStyle(
                                              color: Color(0xFFEF4444),
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );

                                  if (confirm == true && context.mounted) {
                                    Navigator.pop(context);
                                    unawaited(_deleteFoodItem(food, originalMeal));
                                  }
                                },
                          borderRadius: BorderRadius.circular(22),
                          child: Container(
                            height: 44,
                            width: 44,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEE2E2),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: const Center(
                              child: Icon(
                                Icons.delete_outline_rounded,
                                color: Color(0xFFEF4444),
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GestureDetector(
                            onTap: isSaving
                                ? null
                                : () async {
                                    final double currentAmt =
                                        double.tryParse(amountCtrl.text) ?? 0.0;
                                    if (currentAmt <= 0) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Please enter a valid amount',
                                          ),
                                        ),
                                      );
                                      return;
                                    }

                                    setSheetState(() {
                                      isSaving = true;
                                    });

                                    try {
                                      final servingDesc = buildServingDesc(
                                        currentAmt,
                                        selectedUnit,
                                      );

                                      final currentMultiplier =
                                          computeMultiplier(currentAmt, selectedUnit);
                                      final calculatedCals =
                                          (perServingCalories * currentMultiplier).round();
                                      final calculatedPro =
                                          perServingProtein * currentMultiplier;
                                      final calculatedCarb =
                                          perServingCarbs * currentMultiplier;
                                      final calculatedFat =
                                          perServingFat * currentMultiplier;
                                      final calculatedFib =
                                          perServingFiber * currentMultiplier;

                                      await NutritionService.updateDiaryEntry(
                                        entryId: food.id,
                                        date: _selectedDate,
                                        mealType: selectedMeal.nutritionMealType,
                                        foodItem: NutritionFoodItem(
                                          name: food.name,
                                          calories: calculatedCals.toDouble(),
                                          protein: calculatedPro,
                                          carbs: calculatedCarb,
                                          fat: calculatedFat,
                                          fiber: calculatedFib,
                                          icon: food.icon.isNotEmpty
                                              ? food.icon
                                              : '🍲',
                                          servingDescription: servingDesc,
                                        ),
                                        source: 'manual',
                                      );

                                      if (context.mounted) {
                                        Navigator.pop(context); // Close sheet
                                      }

                                      await _loadNutritionData(showLoader: false);
                                    } catch (e) {
                                      setSheetState(() {
                                        isSaving = false;
                                      });
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text('Failed to update: $e'),
                                          ),
                                        );
                                      }
                                    }
                                  },
                            child: Container(
                              height: 44,
                              decoration: BoxDecoration(
                                color: const Color(0xFF14AE5C),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: Center(
                                child: isSaving
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          color: Colors.white,
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text(
                                        'Update Food Log',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMacroBadge(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 9,
            color: Colors.grey[500],
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }

  void _showEditUnitSelectionSheet(
    BuildContext context,
    String currentUnit,
    ValueChanged<String> onSelected, {
    String? customUnit,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (dialogCtx) {
        final options = <Map<String, String>>[
          if (customUnit != null &&
              customUnit.isNotEmpty &&
              customUnit != 'serving' &&
              customUnit != 'grams' &&
              customUnit != 'kg')
            {'value': customUnit, 'label': customUnit},
          {'value': 'serving', 'label': 'serving'},
          {'value': 'grams', 'label': 'grams'},
          {'value': 'kg', 'label': 'kg'},
        ];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Select Unit',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Color(0xFF64748B)),
                      onPressed: () => Navigator.pop(dialogCtx),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ...options.map((opt) {
                  final isSelected = currentUnit == opt['value'];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: InkWell(
                      onTap: () {
                        onSelected(opt['value']!);
                        Navigator.pop(dialogCtx);
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFFF8FAFC)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              opt['label']!,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: isSelected
                                    ? FontWeight.bold
                                    : FontWeight.w500,
                                color: isSelected
                                    ? const Color(0xFF1E293B)
                                    : const Color(0xFF64748B),
                              ),
                            ),
                            if (isSelected)
                              Container(
                                width: 20,
                                height: 20,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF2C2C2C),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.check,
                                  color: Colors.white,
                                  size: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMealGridButton(
    MealType meal,
    MealType selectedMeal,
    ValueChanged<MealType> onTap,
  ) {
    final isSelected = selectedMeal == meal;
    return InkWell(
      onTap: () => onTap(meal),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF14AE5C) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: Text(
            meal.label.toUpperCase(),
            style: TextStyle(
              color: isSelected ? Colors.white : const Color(0xFF64748B),
              fontWeight: FontWeight.bold,
              fontSize: 11,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ),
    );
  }

  // --- 4. Diary View ---
  Widget _buildDiary() {
    List<FoodItem> allFoods = [
      ..._diary[MealType.breakfast]!,
      ..._diary[MealType.lunch]!,
      ..._diary[MealType.dinner]!,
      ..._diary[MealType.snacks]!,
    ];
    int dailyCals =
        _summary?.totalCalories.round() ??
        allFoods.fold(0, (sum, item) => sum + item.calories);
    int dailyPro =
        _summary?.totalProtein.round() ??
        allFoods.fold(0, (sum, item) => sum + item.protein);
    int dailyCarbs =
        _summary?.totalCarbs.round() ??
        allFoods.fold(0, (sum, item) => sum + item.carbs);
    int dailyFat =
        _summary?.totalFat.round() ??
        allFoods.fold(0, (sum, item) => sum + item.fat);
    int dailyFiber =
        _summary?.totalFiber.round() ??
        allFoods.fold(0, (sum, item) => sum + item.fiber);
    final goals = _effectiveGoals;
    final summaryCardData = NutritionSummary(
      date: _selectedDate,
      totalCalories: dailyCals.toDouble(),
      totalProtein: dailyPro.toDouble(),
      totalCarbs: dailyCarbs.toDouble(),
      totalFat: dailyFat.toDouble(),
      totalFiber: dailyFiber.toDouble(),
      goals: (goals.dailyCalories == null || goals.dailyCalories! <= 0)
          ? goals.copyWith(dailyCalories: _fallbackDailyCalorieGoal.toDouble())
          : goals,
      meals: emptyNutritionMealMap(),
    );

    Map<MealType, String> mealIcons = {
      MealType.breakfast: 'assets/images/breakfast.svg',
      MealType.lunch: 'assets/images/Lunch.svg',
      MealType.dinner: 'assets/images/dinner.svg',
      MealType.snacks: 'assets/images/Snacks.svg',
    };

    return Scaffold(
      backgroundColor: const Color(0xFFF9F9F9),
      body: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
            color: const Color(0xFFF9F9F9),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: () {
                        if (_cameFromScanner) {
                          setState(() {
                            _cameFromScanner = false;
                            _currentView = AppView.scanner;
                          });
                        } else {
                          if (Navigator.canPop(context)) {
                            Navigator.pop(context);
                          } else {
                            try {
                              navigateToBottomNavTab(
      context,
      currentIndex: VisibleTabIndex.discover,
      targetIndex: VisibleTabIndex.discover,
    );
                            } catch (_) {
                              Navigator.of(context).pop();
                            }
                          }
                        }
                      },
                      borderRadius: BorderRadius.circular(20),
                      child: const Padding(
                        padding: EdgeInsets.all(8.0),
                        child: Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: Colors.black87,
                          size: 22,
                        ),
                      ),
                    ),
                    const Text(
                      "Nutrition Log",
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.black87,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Nutrition support',
                          onPressed: () =>
                              CustomerSupportNavigator.openWithContext(
                                context,
                                surface: SupportEntrySurface.mealTracking,
                              ),
                          icon: const Icon(
                            Icons.help_outline_rounded,
                            color: Colors.black87,
                            size: 21,
                          ),
                        ),
                        InkWell(
                          onTap: () async {
                        final controller = _cameraController;
                        _cameraController = null;
                        _isCameraReady = false;
                        if (controller != null) {
                          await controller.dispose();
                        }
                        if (!mounted) return;
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const FullCameraScreen(),
                          ),
                        );
                        if (mounted &&
                            (_currentView == AppView.scanner ||
                                _currentView == AppView.scanning)) {
                          unawaited(_initializeCamera());
                        }
                      },
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                            child: Image.asset(
                              'assets/images/Camera_Shutter.png',
                              width: 32,
                              height: 32,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _selectedDate = _selectedDate.subtract(
                            const Duration(days: 1),
                          );
                        });
                        unawaited(_loadNutritionData(showLoader: true));
                      },
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Icon(
                          Icons.chevron_left_rounded,
                          color: Color(0xFF8C8472),
                          size: 20,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () async {
                        final DateTime? picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now().add(
                            const Duration(days: 365),
                          ),
                          builder: (context, child) {
                            final isDark =
                                Theme.of(context).brightness == Brightness.dark;
                            return Theme(
                              data: Theme.of(context).copyWith(
                                colorScheme: ColorScheme.light(
                                  primary: const Color(0xFF14AE5C),
                                  onPrimary: Colors.white,
                                  surface: isDark
                                      ? const Color(0xFF1E1E1E)
                                      : Colors.white,
                                  onSurface: isDark
                                      ? Colors.white
                                      : Colors.black87,
                                ),
                                dialogTheme: DialogThemeData(
                                  backgroundColor: isDark
                                      ? const Color(0xFF1E1E1E)
                                      : Colors.white,
                                ),
                                textButtonTheme: TextButtonThemeData(
                                  style: TextButton.styleFrom(
                                    foregroundColor: const Color(0xFF14AE5C),
                                  ),
                                ),
                              ),
                              child: child!,
                            );
                          },
                        );
                        if (picked != null && picked != _selectedDate) {
                          setState(() {
                            _selectedDate = picked;
                          });
                          unawaited(_loadNutritionData(showLoader: true));
                        }
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          DateFormat('MMMM d, y').format(_selectedDate),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey[700],
                          ),
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _selectedDate = _selectedDate.add(
                            const Duration(days: 1),
                          );
                        });
                        unawaited(_loadNutritionData(showLoader: true));
                      },
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF8C8472),
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Content
          Expanded(
            child: Container(
              color: const Color(0xFFF9F9F9),
              child: _isLoadingDiary
                  ? const Center(
                      child: CircularProgressIndicator(
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Color(0xFF14AE5C),
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.only(
                        left: 16,
                        right: 16,
                        top: 16,
                        bottom: 24,
                      ),
                      child: Column(
                        children: [
                          // Premium Summary Card
                          NutritionSummaryCard(
                            summary: summaryCardData,
                            isLoading: _isLoadingDiary,
                            onCaloriesTap: _showGoalsSheet,
                          ),
                          if (_goalsBackfillResolved && !goals.hasAnyTarget) ...[
                            const SizedBox(height: 12),
                            InkWell(
                              onTap: _showGoalsSheet,
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE8F5E9),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: const Color(0xFF14AE5C)
                                        .withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.track_changes_rounded,
                                      size: 20,
                                      color: Color(0xFF14AE5C),
                                    ),
                                    const SizedBox(width: 10),
                                    const Expanded(
                                      child: Text(
                                        'Set your personalized daily calorie & macro target',
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                    const Text(
                                      'Set Target',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF14AE5C),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ] else ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerRight,
                              child: InkWell(
                                onTap: _showGoalsSheet,
                                borderRadius: BorderRadius.circular(14),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: const [
                                      Icon(
                                        Icons.tune_rounded,
                                        size: 14,
                                        color: Color(0xFF14AE5C),
                                      ),
                                      SizedBox(width: 5),
                                      Text(
                                        'Adjust Daily Targets',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF14AE5C),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),

                          // Meals
                          ...MealType.values.map((meal) {
                            List<FoodItem> items = _diary[meal]!;
                            int mealCals = items.fold(
                              0,
                              (sum, f) => sum + f.calories,
                            );
                            return Container(
                              margin: const EdgeInsets.only(
                                bottom: 20,
                                left: 4.5,
                                right: 4.5,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(color: Colors.grey[100]!),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        children: [
                                          SvgPicture.asset(
                                            mealIcons[meal]!,
                                            width: 24,
                                            height: 24,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            meal.label,
                                            style: const TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFF6B7280),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (items.isNotEmpty)
                                        Text(
                                          '$mealCals kcal',
                                          style: const TextStyle(
                                            color: Color(0xFF14AE5C),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  const Divider(
                                    height: 1,
                                    color: Color(0xFFE5E7EB),
                                  ),
                                  if (items.isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    ...items.asMap().entries.map((entry) {
                                      final index = entry.key;
                                      final f = entry.value;
                                      return Dismissible(
                                        key: Key(
                                          '${f.id}_${f.name}_${f.serving}_$index',
                                        ),
                                        direction: DismissDirection.endToStart,
                                        background: Container(
                                          alignment: Alignment.centerLeft,
                                          padding: const EdgeInsets.only(
                                            left: 20,
                                          ),
                                          margin: const EdgeInsets.only(
                                            bottom: 20,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFF3B30),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              ColorFiltered(
                                                colorFilter:
                                                    const ColorFilter.mode(
                                                      Colors.white,
                                                      BlendMode.srcIn,
                                                    ),
                                                child: Lottie.asset(
                                                  'assets/animations/delete.json',
                                                  width: 24,
                                                  height: 24,
                                                  fit: BoxFit.contain,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              const Text(
                                                'Delete',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        secondaryBackground: Container(
                                          alignment: Alignment.centerRight,
                                          padding: const EdgeInsets.only(
                                            right: 20,
                                          ),
                                          margin: const EdgeInsets.only(
                                            bottom: 20,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFF3B30),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              ColorFiltered(
                                                colorFilter:
                                                    const ColorFilter.mode(
                                                      Colors.white,
                                                      BlendMode.srcIn,
                                                    ),
                                                child: Lottie.asset(
                                                  'assets/animations/delete.json',
                                                  width: 24,
                                                  height: 24,
                                                  fit: BoxFit.contain,
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              const Text(
                                                'Delete',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        onDismissed: (direction) {
                                          _deleteFoodItem(f, meal);
                                        },
                                        child: Material(
                                          color: Colors.transparent,
                                          child: InkWell(
                                            onTap: () =>
                                                _showEditLogBottomSheet(
                                                  f,
                                                  meal,
                                                ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            child: Container(
                                              margin: const EdgeInsets.only(
                                                bottom: 20,
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 8,
                                                  ),
                                              decoration: BoxDecoration(
                                                color:
                                                    _activeHighlightFoodName ==
                                                        f.name
                                                    ? const Color(0xFFE8F8EE)
                                                    : Colors.transparent,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          f.name,
                                                          style:
                                                              const TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                                fontSize: 16,
                                                                color: Color(
                                                                  0xFF111827,
                                                                ),
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        Text(
                                                          f.serving,
                                                          style:
                                                              const TextStyle(
                                                                color: Color(
                                                                  0xFF8C8472,
                                                                ),
                                                                fontSize: 13,
                                                              ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment.end,
                                                    children: [
                                                      Text(
                                                        '${f.calories} kcal',
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.normal,
                                                          fontSize: 16,
                                                          color: Color(
                                                            0xFF111827,
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Row(
                                                        children: [
                                                          Text(
                                                            '${f.protein}p',
                                                            style:
                                                                const TextStyle(
                                                                  color: Color(
                                                                    0xFFF29C38,
                                                                  ),
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                          ),
                                                          const SizedBox(
                                                            width: 8,
                                                          ),
                                                          Text(
                                                            '${f.carbs}c',
                                                            style:
                                                                const TextStyle(
                                                                  color: Color(
                                                                    0xFF14AE5C,
                                                                  ),
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                          ),
                                                          const SizedBox(
                                                            width: 8,
                                                          ),
                                                          Text(
                                                            '${f.fat}f',
                                                            style:
                                                                const TextStyle(
                                                                  color: Color(
                                                                    0xFFA056F3,
                                                                  ),
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                          ),
                                                          const SizedBox(
                                                            width: 8,
                                                          ),
                                                          Text(
                                                            '${f.fiber}f',
                                                            style:
                                                                const TextStyle(
                                                                  color: Color(
                                                                    0xFF3B82F6,
                                                                  ),
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ],
                                  const SizedBox(height: 4),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: InkWell(
                                      onTap: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) => SearchMealsPage(
                                              initialMealType:
                                                  meal.nutritionMealType,
                                            ),
                                          ),
                                        ).then((_) async {
                                          await _loadNutritionData(
                                            showLoader: false,
                                          );
                                        });
                                      },
                                      borderRadius: BorderRadius.circular(8),
                                      child: const Padding(
                                        padding: EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        child: Text(
                                          'Add Food',
                                          style: TextStyle(
                                            color: Color(0xFF14AE5C),
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  // --- 5. Health Dashboard ---
  Widget _buildHealthDashboard() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          decoration: BoxDecoration(color: Colors.grey[50]),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              InkWell(
                onTap: () => setState(() => _currentView = AppView.scanner),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.grey[200]!),
                  ),
                  child: const Icon(Icons.chevron_left, color: Colors.black87),
                ),
              ),
              const Text(
                'Health Insights',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 40),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: const Color(0xFFF8F9FA),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.grey[100]!),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'OVERALL WELLNESS',
                              style: TextStyle(
                                color: Colors.grey,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            Icon(
                              Icons.verified_user,
                              color: const Color(0xFF14AE5C),
                              size: 20,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            const Text(
                              '88',
                              style: TextStyle(
                                fontSize: 64,
                                fontWeight: FontWeight.w900,
                                color: Colors.black87,
                                letterSpacing: -2,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '/100',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.grey[300],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          "Your metabolic markers are in optimal ranges. You're doing great!",
                          style: TextStyle(
                            color: Colors.grey[600],
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  const Text(
                    'KEY MARKERS',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),

                  _buildBiomarker(
                    'Vitamin D',
                    '42',
                    'ng/mL',
                    'Optimal',
                    const Color(0xFF14AE5C),
                  ),
                  const SizedBox(height: 12),
                  _buildBiomarker(
                    'LDL Chol.',
                    '115',
                    'mg/dL',
                    'Elevated',
                    const Color(0xFFF29C38),
                  ),
                  const SizedBox(height: 12),
                  _buildBiomarker(
                    'Iron, Total',
                    '85',
                    'µg/dL',
                    'Normal',
                    Colors.grey[500]!,
                  ),
                  const SizedBox(height: 24),

                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.blue[50],
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: Colors.blue[100]!),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.auto_awesome,
                              color: Colors.blue,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'AI INSIGHT',
                              style: TextStyle(
                                color: Colors.blue[900],
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.5,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          "Consider increasing dietary fiber to naturally lower LDL cholesterol levels. Oats and legumes are great options.",
                          style: TextStyle(
                            color: Colors.blue[800],
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),

                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {},
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.grey[900],
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      child: const Text(
                        'Save Health Profile',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBiomarker(
    String name,
    String val,
    String unit,
    String status,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[100]!),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: color.withOpacity(0.4), blurRadius: 8),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status.toUpperCase(),
                    style: TextStyle(
                      color: color,
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                val,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  color: Colors.black87,
                  leadingDistribution: TextLeadingDistribution.even,
                ),
              ),
              Text(
                unit.toUpperCase(),
                style: const TextStyle(
                  color: Colors.grey,
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // --- 6. Board Post View ---
  Widget _buildBoardPost() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Colors.grey[100]!)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              InkWell(
                onTap: () => setState(() => _currentView = AppView.scanner),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.grey[100],
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.chevron_left, color: Colors.black87),
                ),
              ),
              const Text(
                'New Post',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 40),
            ],
          ),
        ),
        Expanded(
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                AspectRatio(
                  aspectRatio: 4 / 5,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.grey[100],
                      borderRadius: BorderRadius.circular(40),
                      border: Border.all(color: Colors.grey[50]!, width: 4),
                      gradient: LinearGradient(
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                        colors: [Colors.grey[200]!, Colors.grey[50]!],
                      ),
                    ),
                    child: Stack(
                      children: [
                        Center(
                          child: Icon(
                            Icons.person,
                            size: 80,
                            color: Colors.grey[300],
                          ),
                        ),
                        Positioned(
                          top: 16,
                          right: 16,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.5),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'Today',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.grey[50],
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.grey[200]!),
                  ),
                  child: const TextField(
                    maxLines: 4,
                    decoration: InputDecoration.collapsed(
                      hintText: "Share an update on your progress...",
                      hintStyle: TextStyle(color: Colors.grey),
                    ),
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () =>
                        setState(() => _currentView = AppView.scanner),
                    icon: const Icon(
                      Icons.share,
                      color: Colors.white,
                      size: 20,
                    ),
                    label: const Text(
                      'Share to Board',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF14AE5C),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                      elevation: 4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
