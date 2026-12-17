import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// Simulated test harness isolating Klik's capture flow state machine,
/// capture identity, and independent execution paths.
class KlikCaptureHarness {
  int _currentCaptureId = 0;
  bool _isProcessingCapture = false;
  bool _isScanCancelled = false;
  File? _capturedImageFile;

  int gallerySaveCount = 0;
  int analysisSuccessCount = 0;
  int navigatedResultCount = 0;
  String? lastNavigatedCaptureId;
  String? lastErrorMessage;

  // Controlled test hooks
  Completer<bool>? galleryCompleter;
  Completer<Map<String, dynamic>>? analysisCompleter;
  bool failGallery = false;
  bool throwGallery = false;

  int get currentCaptureId => _currentCaptureId;
  bool get isProcessingCapture => _isProcessingCapture;
  bool get isScanCancelled => _isScanCancelled;
  File? get capturedImageFile => _capturedImageFile;

  /// Simulates shutter tap and independent forks for gallery save and analysis
  Future<void> onCapturePhoto({
    required File rawPhoto,
    required Future<File> Function(File) cropAndCompress,
  }) async {
    _isScanCancelled = false;
    final captureId = ++_currentCaptureId;
    _isProcessingCapture = true;
    _capturedImageFile = rawPhoto;

    // Independent Fork 1: Gallery saving starts immediately from the original photo
    unawaited(_savePhotoToGallerySafely(rawPhoto, captureId: captureId));

    // Independent Fork 2: Food Analysis pipeline
    try {
      final croppedImage = await cropAndCompress(rawPhoto);
      if (_isScanCancelled || captureId != _currentCaptureId) return;

      await _processNutritionAnalysis(croppedImage, captureId: captureId);

      if (_isScanCancelled || captureId != _currentCaptureId) return;
    } catch (e) {
      if (_isScanCancelled || captureId != _currentCaptureId) return;
      lastErrorMessage = e.toString();
      _capturedImageFile = null;
    } finally {
      if (captureId == _currentCaptureId) {
        _isProcessingCapture = false;
      }
    }
  }

  /// Simulates selecting an existing photo from the phone gallery
  Future<void> onPickFromGallery({
    required File pickedPhoto,
    required Future<File> Function(File) cropAndCompress,
  }) async {
    _isScanCancelled = false;
    final captureId = ++_currentCaptureId;
    _isProcessingCapture = true;
    _capturedImageFile = pickedPhoto;

    // Note: No gallery save initiated when picking existing photo

    try {
      final croppedImage = await cropAndCompress(pickedPhoto);
      if (_isScanCancelled || captureId != _currentCaptureId) return;

      await _processNutritionAnalysis(croppedImage, captureId: captureId);

      if (_isScanCancelled || captureId != _currentCaptureId) return;
    } catch (e) {
      if (_isScanCancelled || captureId != _currentCaptureId) return;
      lastErrorMessage = e.toString();
      _capturedImageFile = null;
    } finally {
      if (captureId == _currentCaptureId) {
        _isProcessingCapture = false;
      }
    }
  }

  /// Simulates user tapping Cancel during scan
  void cancelCaptureProcessing() {
    _currentCaptureId++;
    _isScanCancelled = true;
    _isProcessingCapture = false;
    _capturedImageFile = null;
  }

  Future<void> _savePhotoToGallerySafely(File file, {required int captureId}) async {
    try {
      if (throwGallery) {
        throw StateError('Simulated platform exception during gallery save');
      }

      final success = galleryCompleter != null
          ? await galleryCompleter!.future
          : !failGallery;

      if (success) {
        gallerySaveCount++;
      } else {
        lastErrorMessage = 'Gallery save failed';
      }
    } catch (e) {
      lastErrorMessage = 'Gallery error: $e';
    }
  }

  Future<void> _processNutritionAnalysis(File file, {required int captureId}) async {
    final result = analysisCompleter != null
        ? await analysisCompleter!.future
        : {'isFood': true, 'name': 'Salad'};

    if (_isScanCancelled || captureId != _currentCaptureId) return;

    if (result['isFood'] == true) {
      analysisSuccessCount++;
      // Navigate to result presentation immediately without waiting for gallery
      navigatedResultCount++;
      lastNavigatedCaptureId = 'capture_$captureId';
    }
  }
}

void main() {
  group('Klik Camera Capture Flow - Independent Gallery & Analysis', () {
    test('Successful analysis navigates immediately while gallery save is delayed', () async {
      final harness = KlikCaptureHarness();
      harness.galleryCompleter = Completer<bool>(); // Gallery save stays pending
      final testPhoto = File('test_raw_meal.jpg');

      final captureFuture = harness.onCapturePhoto(
        rawPhoto: testPhoto,
        cropAndCompress: (f) async => File('test_cropped_meal.jpg'),
      );

      await captureFuture;

      // Analysis completed and navigated to result screen immediately
      expect(harness.analysisSuccessCount, equals(1));
      expect(harness.navigatedResultCount, equals(1));
      expect(harness.isProcessingCapture, isFalse);

      // Gallery save is STILL in-flight in the background
      expect(harness.gallerySaveCount, equals(0));

      // Now complete the slow gallery save
      harness.galleryCompleter!.complete(true);
      await Future<void>.delayed(Duration.zero);

      expect(harness.gallerySaveCount, equals(1));
    });

    test('Gallery save failure does NOT block or cancel analysis navigation', () async {
      final harness = KlikCaptureHarness();
      harness.failGallery = true; // Gallery returns failure
      final testPhoto = File('test_raw_meal.jpg');

      await harness.onCapturePhoto(
        rawPhoto: testPhoto,
        cropAndCompress: (f) async => File('test_cropped_meal.jpg'),
      );

      // Analysis succeeded and presented results regardless of gallery failure
      expect(harness.analysisSuccessCount, equals(1));
      expect(harness.navigatedResultCount, equals(1));
      expect(harness.gallerySaveCount, equals(0));
      expect(harness.lastErrorMessage, equals('Gallery save failed'));
    });

    test('Gallery platform exception is isolated and does not crash analysis', () async {
      final harness = KlikCaptureHarness();
      harness.throwGallery = true; // Gallery throws asynchronous platform exception
      final testPhoto = File('test_raw_meal.jpg');

      await harness.onCapturePhoto(
        rawPhoto: testPhoto,
        cropAndCompress: (f) async => File('test_cropped_meal.jpg'),
      );

      expect(harness.analysisSuccessCount, equals(1));
      expect(harness.navigatedResultCount, equals(1));
      expect(harness.lastErrorMessage, contains('Simulated platform exception'));
    });

    test('Picking existing gallery image does NOT initiate a duplicate gallery save', () async {
      final harness = KlikCaptureHarness();
      final existingPhoto = File('existing_gallery_meal.jpg');

      await harness.onPickFromGallery(
        pickedPhoto: existingPhoto,
        cropAndCompress: (f) async => File('test_cropped_meal.jpg'),
      );

      expect(harness.analysisSuccessCount, equals(1));
      expect(harness.navigatedResultCount, equals(1));
      expect(harness.gallerySaveCount, equals(0)); // Zero gallery saves
    });

    test('Cancelling capture 1 and starting capture 2 isolates stale callbacks', () async {
      final harness = KlikCaptureHarness();
      final photo1 = File('meal_1.jpg');
      final photo2 = File('meal_2.jpg');

      final slowAnalysis1 = Completer<Map<String, dynamic>>();
      harness.analysisCompleter = slowAnalysis1;

      // Start Capture 1
      final capture1Future = harness.onCapturePhoto(
        rawPhoto: photo1,
        cropAndCompress: (f) async => File('cropped_1.jpg'),
      );

      expect(harness.currentCaptureId, equals(1));
      expect(harness.isProcessingCapture, isTrue);

      // User explicitly cancels Capture 1
      harness.cancelCaptureProcessing();
      expect(harness.currentCaptureId, equals(2));
      expect(harness.isProcessingCapture, isFalse);

      // User immediately starts Capture 2
      harness.analysisCompleter = null; // Instant analysis for capture 2
      final capture2Future = harness.onCapturePhoto(
        rawPhoto: photo2,
        cropAndCompress: (f) async => File('cropped_2.jpg'),
      );

      expect(harness.currentCaptureId, equals(3));
      await capture2Future;

      expect(harness.navigatedResultCount, equals(1));
      expect(harness.lastNavigatedCaptureId, equals('capture_3'));

      // Now Capture 1 resolves very late
      slowAnalysis1.complete({'isFood': true, 'name': 'Old Meal 1'});
      await capture1Future;

      // Stale Capture 1 must NOT have navigated or incremented navigation
      expect(harness.navigatedResultCount, equals(1));
      expect(harness.lastNavigatedCaptureId, equals('capture_3'));
      expect(harness.isProcessingCapture, isFalse);
    });

    test('Cancelling analysis does NOT cancel an already started gallery save', () async {
      final harness = KlikCaptureHarness();
      final galleryCompleter = Completer<bool>();
      harness.galleryCompleter = galleryCompleter;
      final slowAnalysis = Completer<Map<String, dynamic>>();
      harness.analysisCompleter = slowAnalysis;

      final testPhoto = File('meal_to_cancel.jpg');
      final captureFuture = harness.onCapturePhoto(
        rawPhoto: testPhoto,
        cropAndCompress: (f) async => File('cropped_meal.jpg'),
      );

      expect(harness.isProcessingCapture, isTrue);

      // User cancels analysis
      harness.cancelCaptureProcessing();
      expect(harness.isScanCancelled, isTrue);
      expect(harness.isProcessingCapture, isFalse);

      // Complete the background gallery save
      galleryCompleter.complete(true);
      await Future<void>.delayed(Duration.zero);

      // Gallery save succeeded despite analysis cancellation!
      expect(harness.gallerySaveCount, equals(1));

      // Analysis yields no navigation
      slowAnalysis.complete({'isFood': true, 'name': 'Cancelled'});
      await captureFuture;
      expect(harness.navigatedResultCount, equals(0));
    });
  });
}

