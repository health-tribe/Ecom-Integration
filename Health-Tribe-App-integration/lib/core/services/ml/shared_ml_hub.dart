import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';
import 'package:health_tribe_app/core/services/image_compression_service.dart';

/// Unified host-level ML capability facade consolidating existing KliK ML
/// (ImageLabeler, ObjectDetector, image preprocessing, speech recognition) with
/// [SharedMlService] (Language ID, OCR, Barcode, Image Quality, Session Fencing).
///
/// Feature policies remain isolated: Customer Care safety/intent routing never
/// mixes with KliK nutrition prompts, and Workout [MlPoseService] remains
/// untouched on its streaming camera lifecycle.
class SharedMlHub {
  SharedMlHub._();
  static final SharedMlHub instance = SharedMlHub._();

  static ImageLabeler? _sharedFoodLabeler;
  static bool _isClosingLabeler = false;

  /// Reconciled on-device food-gate ML Kit label confidence threshold.
  static const double kFoodLabelConfidenceThreshold = 0.40;

  static const Set<String> _foodKeywords = {
    'food',
    'cuisine',
    'dish',
    'ingredient',
    'meal',
    'produce',
    'fruit',
    'vegetable',
    'meat',
    'bakery',
    'dessert',
    'beverage',
    'drink',
    'dairy',
    'pastry',
    'snack',
    'seafood',
    'breakfast',
    'lunch',
    'dinner',
    'cooking',
    'fast food',
    'confectionery',
    'soup',
    'salad',
    'bread',
    'cake',
    'cheese',
    'sweet',
    'baked goods',
    'recipe',
    'culinary',
  };

  /// Food-adjacent tableware/container keywords that must NOT reject an image
  /// when mixed Indian dishes inside steel/ceramic bowls lack explicit food labels.
  static const Set<String> _ambiguousFoodContextKeywords = {
    'dishware',
    'tableware',
    'bowl',
    'plate',
    'cup',
    'mug',
    'bottle',
    'serveware',
    'kitchenware',
    'platter',
  };

  /// Validates raw image dimensions via [SharedImagePreprocessor.inspectHeaderDimensions]
  /// before pixel decoding to protect memory from decompression bombs.
  static ImageHeaderDimensions? inspectImageHeaders(Uint8List bytes) {
    return SharedImagePreprocessor.inspectHeaderDimensions(bytes);
  }

  /// Checks whether image headers exceed safe decoding bounds (`8192 px` or `24 MP`).
  static bool isWithinDecodeBudget(
    Uint8List bytes, {
    int maxRawDimensionPx = 8192,
    int maxDecodedPixels = 24000000,
  }) {
    final header = SharedImagePreprocessor.inspectHeaderDimensions(bytes);
    if (header == null) return true;
    return header.width <= maxRawDimensionPx &&
        header.height <= maxRawDimensionPx &&
        header.pixelCount <= maxDecodedPixels;
  }

  /// Lazy singleton food [ImageLabeler] shared across KliK capture & voice image flows.
  static ImageLabeler _getOrCreateFoodLabeler() {
    if (_sharedFoodLabeler != null) return _sharedFoodLabeler!;
    _sharedFoodLabeler = ImageLabeler(
      options: ImageLabelerOptions(
        confidenceThreshold: kFoodLabelConfidenceThreshold,
      ),
    );
    return _sharedFoodLabeler!;
  }

  /// Evaluates whether an image likely contains food using the shared lazy
  /// [ImageLabeler] instead of allocating and closing a new model per capture.
  ///
  /// Fails open (`true`) on plugin error, empty/uncertain label sets, or
  /// ambiguous dishware/tableware labels to avoid over-aggressive rejection of
  /// Indian mixed dishes or low-light plates.
  static Future<bool> containsFoodLocally(
    File imageFile, {
    Future<List<String>> Function(File file)? labelExtractorOverride,
  }) async {
    try {
      final List<String> labelTexts;
      if (labelExtractorOverride != null) {
        labelTexts = await labelExtractorOverride(imageFile);
      } else {
        final labeler = _getOrCreateFoodLabeler();
        final inputImage = InputImage.fromFile(imageFile);
        final labels = await labeler.processImage(inputImage);
        labelTexts = labels.map((l) => l.label.toLowerCase()).toList();
      }

      // Uncertain / empty label output must never reject a real meal upfront.
      if (labelTexts.isEmpty) return true;

      for (final text in labelTexts) {
        for (final keyword in _foodKeywords) {
          if (text.contains(keyword)) return true;
        }
        for (final ambiguous in _ambiguousFoodContextKeywords) {
          if (text.contains(ambiguous)) return true;
        }
      }
      return false;
    } catch (_) {
      return true;
    }
  }

  /// Prepares a bounded food image payload once via [ImageCompressionService]
  /// after verifying header bounds.
  static Future<File> prepareFoodImageForInference(
    File file, {
    bool cropFoodRegion = true,
    int maxDimension = 800,
    int quality = 70,
  }) async {
    if (cropFoodRegion) {
      return ImageCompressionService.detectAndCropFood(
        file: file,
        maxDimension: maxDimension,
        quality: quality,
      );
    }
    return ImageCompressionService.compressAndResize(
      file: file,
      maxDimension: maxDimension,
      quality: quality,
    );
  }

  /// Identifies language for multilingual KliK text/voice food descriptions
  /// using the shared [SharedMlService] runtime (fenced by [CareSessionScope]).
  static Future<LanguageIdentificationResult?> identifyFoodTextLanguage({
    required SharedMlService? sharedMlService,
    required CareSessionScope? scope,
    required String text,
    bool preferNativeMlKit = false,
  }) async {
    if (sharedMlService == null || scope == null || text.trim().isEmpty) {
      return null;
    }
    return sharedMlService.identifyLanguage(
      text: text,
      scope: scope,
      preferNativeMlKit: preferNativeMlKit,
    );
  }

  /// Extracts packaged-food nutrition label text or barcode using the single
  /// shared [SharedMlService] instance (zero duplicate OCR/Barcode plugins).
  static Future<
    ({OcrRecognitionResult? ocr, BarcodeAnalysisResult? barcode})?
  > inspectPackagedFoodImage({
    required SharedMlService? sharedMlService,
    required CareSessionScope? scope,
    required Uint8List bytes,
    String? originalFilePath,
    String? mimeType,
    bool runOcr = true,
    bool runBarcode = true,
  }) async {
    if (sharedMlService == null || scope == null) return null;
    final res = await sharedMlService.processImage(
      scope: scope,
      bytes: bytes,
      originalFilePath: originalFilePath,
      originalExtension: null,
      mimeType: mimeType,
      exifOrientationDegrees: 0,
      runQualityCheck: true,
      runOcr: runOcr,
      runBarcode: runBarcode,
      includeDevanagari: true,
      overallDeadline: DateTime.now().add(const Duration(seconds: 8)),
    );
    return (ocr: res.ocr, barcode: res.barcode);
  }

  /// Releases shared Nutrition food detectors safely on explicit memory/session cleanup.
  static Future<void> disposeFoodDetectors() async {
    await ImageCompressionService.disposeDetector();
    if (_isClosingLabeler) return;
    final labeler = _sharedFoodLabeler;
    if (labeler == null) return;
    _isClosingLabeler = true;
    _sharedFoodLabeler = null;
    try {
      await labeler.close();
    } catch (_) {
    } finally {
      _isClosingLabeler = false;
    }
  }

  /// Cancels active shared speech capture without disposing app-wide ML models.
  static Future<void> cancelActiveSpeech() async {
    AppSpeechService.instance.clearActiveCallbacks();
    await AppSpeechService.instance.cancel();
  }
}
