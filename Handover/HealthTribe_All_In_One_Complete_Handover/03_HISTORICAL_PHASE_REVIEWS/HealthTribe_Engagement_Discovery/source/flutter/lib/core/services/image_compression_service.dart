import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import 'package:flutter_native_image_v2/flutter_native_image_v2.dart';

class ImageCompressionService {
  ImageCompressionService._();

  static ObjectDetector? _objectDetector;
  static int lastMlKitElapsedMs = 0;
  static List<String> lastDetectedLabels = [];
  static int lastDetectedObjectsCount = 0;
  static bool lastMlKitFoodFound = false;

  /// Lazy singleton getter for the ObjectDetector to avoid reloading the model on every capture.
  static ObjectDetector _getOrCreateDetector() {
    if (_objectDetector != null) return _objectDetector!;
    final options = ObjectDetectorOptions(
      mode: DetectionMode.single,
      classifyObjects: true,
      multipleObjects: true,
    );
    _objectDetector = ObjectDetector(options: options);
    return _objectDetector!;
  }

  /// Closes the static detector if it was created, freeing native resources.
  static Future<void> disposeDetector() async {
    final detector = _objectDetector;
    _objectDetector = null;
    await detector?.close();
  }

  /// Natively decodes and resizes the image bytes using Flutter's built-in C++ engine.
  /// Used as a fallback for standard Skia/Impeller-based scaling.
  static Future<File> _nativeResizeAndSave(
    File originalFile,
    int maxDim,
  ) async {
    final bytes = await originalFile.readAsBytes();

    // Natively decode the header first to obtain original dimensions
    final codecForSize = await ui.instantiateImageCodec(bytes);
    final frameForSize = await codecForSize.getNextFrame();
    final imageForSize = frameForSize.image;
    final width = imageForSize.width;
    final height = imageForSize.height;
    imageForSize.dispose();
    codecForSize.dispose();

    // If the image is already smaller than the max dimension, keep it as is
    if (width <= maxDim && height <= maxDim) {
      return originalFile;
    }

    int targetWidth;
    int targetHeight;
    if (width > height) {
      targetWidth = maxDim;
      targetHeight = (height * (maxDim / width)).round();
    } else {
      targetHeight = maxDim;
      targetWidth = (width * (maxDim / height)).round();
    }

    // Natively scale using the engine codec
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final frame = await codec.getNextFrame();
    final scaledImage = frame.image;
    codec.dispose();

    final byteData = await scaledImage.toByteData(
      format: ui.ImageByteFormat.png,
    );
    scaledImage.dispose();

    if (byteData == null) return originalFile;
    final resizedBytes = byteData.buffer.asUint8List();

    final tempDir = await getTemporaryDirectory();
    final tempPath = path.join(
      tempDir.path,
      'native_resized_${DateTime.now().millisecondsSinceEpoch}_${path.basename(originalFile.path)}.png',
    );
    final resizedFile = File(tempPath);
    await resizedFile.writeAsBytes(resizedBytes);
    return resizedFile;
  }

  /// Safely deletes a file if it exists, ensuring we do not delete the original input file.
  static void _safeDelete(File? file, {File? originalFile}) {
    try {
      if (file != null && file.existsSync()) {
        if (originalFile != null && file.path == originalFile.path) {
          return;
        }
        file.deleteSync();
      }
    } catch (_) {}
  }

  /// Compresses and resizes an image file if it exceeds the target dimensions.
  static Future<File> compressAndResize({
    required File file,
    int maxDimension = 1280,
    int quality = 75,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final originalSize = await file.length();
      final properties = await FlutterNativeImage.getImageProperties(file.path);
      final width = properties.width ?? 0;
      final height = properties.height ?? 0;

      int targetWidth = width;
      int targetHeight = height;
      if (width > maxDimension || height > maxDimension) {
        if (width > height) {
          targetWidth = maxDimension;
          targetHeight = (height * (maxDimension / width)).round();
        } else {
          targetHeight = maxDimension;
          targetWidth = (width * (maxDimension / height)).round();
        }
      }

      final compressedFile = await FlutterNativeImage.compressImage(
        file.path,
        quality: quality,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );

      final compressedSize = await compressedFile.length();

      if (compressedSize >= originalSize) {
        _safeDelete(compressedFile, originalFile: file);
        debugPrint(
          'ImageCompressionService [PERF]: Compression bypassed (no size reduction). Kept original size: $originalSize bytes',
        );
        return file;
      }

      final reduction = ((originalSize - compressedSize) / originalSize * 100)
          .toStringAsFixed(1);
      debugPrint(
        'ImageCompressionService [PERF]: compressAndResize took ${stopwatch.elapsedMilliseconds} ms | Size: $originalSize -> $compressedSize bytes ($reduction% reduction)',
      );
      return compressedFile;
    } catch (e) {
      debugPrint(
        'ImageCompressionService: Native failed: $e. Falling back to Skia.',
      );
      return _compressAndResizeFallback(
        file: file,
        maxDimension: maxDimension,
        quality: quality,
      );
    }
  }

  /// Fallback pure Dart + Skia compress and resize logic.
  static Future<File> _compressAndResizeFallback({
    required File file,
    int maxDimension = 1280,
    int quality = 75,
  }) async {
    final stopwatch = Stopwatch()..start();
    File? resizedFile;
    try {
      final originalSize = await file.length();

      resizedFile = await _nativeResizeAndSave(file, maxDimension);

      final bytes = await resizedFile.readAsBytes();

      final tempDir = await getTemporaryDirectory();
      final tempPath = path.join(
        tempDir.path,
        'compressed_${DateTime.now().millisecondsSinceEpoch}_${path.basename(file.path)}.jpg',
      );

      // Offload decoding, EXIF orientation baking, and JPG encoding to background isolate
      await compute(
        _compressAndResizeFallbackIsolate,
        _FallbackCompressParams(
          imageBytes: bytes,
          maxDimension: maxDimension,
          quality: quality,
          outputPath: tempPath,
        ),
      );

      final compressedFile = File(tempPath);
      final compressedSize = await compressedFile.length();

      if (compressedSize >= originalSize) {
        _safeDelete(compressedFile, originalFile: file);
        _safeDelete(resizedFile, originalFile: file);
        debugPrint(
          'ImageCompressionService [PERF]: Fallback compression bypassed (no size reduction). Kept original size: $originalSize bytes',
        );
        return file;
      }

      _safeDelete(resizedFile, originalFile: file);
      final reduction = ((originalSize - compressedSize) / originalSize * 100)
          .toStringAsFixed(1);
      debugPrint(
        'ImageCompressionService [PERF]: _compressAndResizeFallback took ${stopwatch.elapsedMilliseconds} ms | Size: $originalSize -> $compressedSize bytes ($reduction% reduction)',
      );
      return compressedFile;
    } catch (e) {
      _safeDelete(resizedFile, originalFile: file);
      return file;
    }
  }

  /// Detects food/plate using ML Kit, crops natively with padding, and optimizes payload.
  /// Uses an optimized working image (~1024px) for blazing-fast detection, cropping, and compression.
  static Future<File> detectAndCropFood({
    required File file,
    double paddingPercent = 0.25,
    int maxDimension = 800,
    int quality = 70,
  }) async {
    final stopwatch = Stopwatch()..start();
    File? workingFile;
    File? croppedFile;
    bool isWorkingFileTemp = false;

    try {
      // 1. Check original dimensions of the photo
      final origProperties = await FlutterNativeImage.getImageProperties(
        file.path,
      );
      final int origWidth = origProperties.width ?? 0;
      final int origHeight = origProperties.height ?? 0;

      // 2. If the photo is high-resolution (> 1024px), create a fast working image.
      // Operating on ~1024px makes ML Kit detection and native cropping up to 10x faster
      // and avoids decoding massive 12-48MP uncompressed bitmaps into memory.
      if (origWidth > 1024 || origHeight > 1024 || origWidth == 0) {
        int targetW = origWidth;
        int targetH = origHeight;
        if (origWidth >= origHeight && origWidth > 0) {
          targetW = 1024;
          targetH = ((origHeight * 1024) / origWidth).round();
        } else if (origHeight > 0) {
          targetH = 1024;
          targetW = ((origWidth * 1024) / origHeight).round();
        } else {
          targetW = 1024;
          targetH = 1024;
        }

        workingFile = await FlutterNativeImage.compressImage(
          file.path,
          quality: 85,
          targetWidth: targetW,
          targetHeight: targetH,
        );
        isWorkingFileTemp = true;
      } else {
        workingFile = file;
        isWorkingFileTemp = false;
      }

      // 3. Run ML Kit Object Detection directly on the working image
      final detector = _getOrCreateDetector();
      final inputImage = InputImage.fromFilePath(workingFile.path);

      final mlKitStopwatch = Stopwatch()..start();
      final List<DetectedObject> detectedObjects = await detector.processImage(
        inputImage,
      );
      mlKitStopwatch.stop();
      lastMlKitElapsedMs = mlKitStopwatch.elapsedMilliseconds;
      lastDetectedObjectsCount = detectedObjects.length;
      lastDetectedLabels = detectedObjects
          .expand(
            (obj) => obj.labels.map(
              (l) => '${l.text} (${(l.confidence * 100).toStringAsFixed(0)}%)',
            ),
          )
          .toList();

      // Only consider objects specifically classified as food with sufficient confidence
      final foodObjects = detectedObjects.where((obj) {
        return obj.labels.any((label) {
          final text = label.text.toLowerCase();
          return (text.contains('food') ||
                  text.contains('dish') ||
                  text.contains('meal') ||
                  text.contains('fruit') ||
                  text.contains('vegetable') ||
                  text.contains('bread') ||
                  text.contains('meat') ||
                  text.contains('dairy') ||
                  text.contains('pastry')) &&
              label.confidence >= 0.50;
        });
      }).toList();

      lastMlKitFoodFound = foodObjects.isNotEmpty;

      // Read working image properties for exact coordinate alignment
      final workingProps = isWorkingFileTemp
          ? await FlutterNativeImage.getImageProperties(workingFile.path)
          : origProperties;
      final int workWidth = workingProps.width ?? 1024;
      final int workHeight = workingProps.height ?? 1024;

      // 4. If no confident food object detected, optimize working image to target maxDimension and return
      if (foodObjects.isEmpty) {
        final compressed = await compressAndResize(
          file: workingFile,
          maxDimension: maxDimension,
          quality: quality,
        );
        if (isWorkingFileTemp && workingFile.path != compressed.path) {
          _safeDelete(workingFile, originalFile: file);
        }
        debugPrint(
          'ImageCompressionService [PERF]: detectAndCropFood (No Food Object Confirmed) took ${stopwatch.elapsedMilliseconds} ms - using full image',
        );
        return compressed;
      }

      double minX = workWidth.toDouble();
      double minY = workHeight.toDouble();
      double maxX = 0.0;
      double maxY = 0.0;

      // Aggregating food bounding boxes (already in workingFile coordinate space)
      for (final obj in foodObjects) {
        final rect = obj.boundingBox;
        minX = minX < rect.left ? minX : rect.left;
        minY = minY < rect.top ? minY : rect.top;
        maxX = maxX > rect.right ? maxX : rect.right;
        maxY = maxY > rect.bottom ? maxY : rect.bottom;
      }

      double boxWidth = maxX - minX;
      double boxHeight = maxY - minY;

      // If bounding box is too small (< 15% of frame) or invalid, keep full image
      final double frameArea = (workWidth * workHeight).toDouble();
      final double boxArea = boxWidth * boxHeight;
      if (boxWidth <= 0 || boxHeight <= 0 || (boxArea / frameArea) < 0.15) {
        final compressed = await compressAndResize(
          file: workingFile,
          maxDimension: maxDimension,
          quality: quality,
        );
        if (isWorkingFileTemp && workingFile.path != compressed.path) {
          _safeDelete(workingFile, originalFile: file);
        }
        return compressed;
      }

      // Apply proportional padding buffers in working image coordinate space
      double padX = boxWidth * paddingPercent;
      double padY = boxHeight * paddingPercent;

      int cropX = (minX - padX).clamp(0, workWidth - 1).round();
      int cropY = (minY - padY).clamp(0, workHeight - 1).round();
      int cropWidth = ((maxX + padX) - cropX)
          .clamp(1, workWidth - cropX)
          .round();
      int cropHeight = ((maxY + padY) - cropY)
          .clamp(1, workHeight - cropY)
          .round();

      // 5. Crop the working image natively (instantaneous on ~1024px image)
      croppedFile = await FlutterNativeImage.cropImage(
        workingFile.path,
        cropX,
        cropY,
        cropWidth,
        cropHeight,
      );

      // 6. Compress the cropped image to target dimension & quality in a single pass
      final optimizedFinalPayload = await FlutterNativeImage.compressImage(
        croppedFile.path,
        quality: quality,
        targetWidth: maxDimension,
        targetHeight: maxDimension,
      );

      if (isWorkingFileTemp) {
        _safeDelete(workingFile, originalFile: file);
      }
      _safeDelete(croppedFile, originalFile: file);

      debugPrint(
        'ImageCompressionService [PERF]: detectAndCropFood (Success) took ${stopwatch.elapsedMilliseconds} ms',
      );
      return optimizedFinalPayload;
    } catch (e) {
      debugPrint(
        'ImageCompressionService Error: Native pipeline failed: $e. Falling back to Skia.',
      );
      if (isWorkingFileTemp && workingFile != null) {
        _safeDelete(workingFile, originalFile: file);
      }
      _safeDelete(croppedFile, originalFile: file);

      return _detectAndCropFoodFallback(
        file: file,
        paddingPercent: paddingPercent,
        maxDimension: maxDimension,
        quality: quality,
      );
    }
  }

  /// Fallback pure Dart detect and crop logic using Background Isolates.
  static Future<File> _detectAndCropFoodFallback({
    required File file,
    double paddingPercent = 0.30,
    int maxDimension = 1024,
    int quality = 75,
  }) async {
    final stopwatch = Stopwatch()..start();
    File? tempResizedFile;
    try {
      tempResizedFile = await _nativeResizeAndSave(file, 512);

      final detector = _getOrCreateDetector();
      final inputImage = InputImage.fromFilePath(tempResizedFile.path);
      final List<DetectedObject> detectedObjects = await detector.processImage(
        inputImage,
      );

      final foodObjects = detectedObjects.where((obj) {
        return obj.labels.any((label) {
          final text = label.text.toLowerCase();
          return (text.contains('food') ||
                  text.contains('dish') ||
                  text.contains('meal') ||
                  text.contains('fruit') ||
                  text.contains('vegetable') ||
                  text.contains('bread') ||
                  text.contains('meat') ||
                  text.contains('dairy') ||
                  text.contains('pastry')) &&
              label.confidence >= 0.50;
        });
      }).toList();

      if (foodObjects.isEmpty) {
        _safeDelete(tempResizedFile, originalFile: file);
        return await _compressAndResizeFallback(
          file: file,
          maxDimension: maxDimension,
          quality: quality,
        );
      }

      final bytes = await tempResizedFile.readAsBytes();

      final tempDir = await getTemporaryDirectory();
      final tempPath = path.join(
        tempDir.path,
        'cropped_${DateTime.now().millisecondsSinceEpoch}_${path.basename(file.path)}.jpg',
      );

      // Extract the rects so we can pass them across the isolate boundary cleanly
      final rects = foodObjects.map((obj) => obj.boundingBox).toList();

      // Offload decoding, EXIF orientation baking, cropping, and JPG encoding to background isolate
      await compute(
        _cropAndCompressFallbackIsolate,
        _FallbackCropParams(
          imageBytes: bytes,
          boundingBoxes: rects,
          paddingPercent: paddingPercent,
          maxDimension: maxDimension,
          quality: quality,
          outputPath: tempPath,
        ),
      );

      final compressedFile = File(tempPath);
      _safeDelete(tempResizedFile, originalFile: file);
      debugPrint(
        'ImageCompressionService [PERF]: _detectAndCropFoodFallback took ${stopwatch.elapsedMilliseconds} ms',
      );
      return compressedFile;
    } catch (e) {
      _safeDelete(tempResizedFile, originalFile: file);
      return file;
    }
  }
}

class _FallbackCropParams {
  final Uint8List imageBytes;
  final List<ui.Rect> boundingBoxes;
  final double paddingPercent;
  final int maxDimension;
  final int quality;
  final String outputPath;

  _FallbackCropParams({
    required this.imageBytes,
    required this.boundingBoxes,
    required this.paddingPercent,
    required this.maxDimension,
    required this.quality,
    required this.outputPath,
  });
}

Future<void> _cropAndCompressFallbackIsolate(_FallbackCropParams params) async {
  var image = img.decodeImage(params.imageBytes);
  if (image == null) throw Exception('Failed to decode image');

  image = img.bakeOrientation(image);

  if (params.boundingBoxes.isEmpty) {
    var finalImage = image;
    if (image.width > params.maxDimension ||
        image.height > params.maxDimension) {
      int targetWidth;
      int targetHeight;
      if (image.width > image.height) {
        targetWidth = params.maxDimension;
        targetHeight = (image.height * (params.maxDimension / image.width))
            .round();
      } else {
        targetHeight = params.maxDimension;
        targetWidth = (image.width * (params.maxDimension / image.height))
            .round();
      }
      finalImage = img.copyResize(
        image,
        width: targetWidth,
        height: targetHeight,
      );
    }
    final bytes = img.encodeJpg(finalImage, quality: params.quality);
    await File(params.outputPath).writeAsBytes(bytes);
    return;
  }

  double minX = image.width.toDouble();
  double minY = image.height.toDouble();
  double maxX = 0.0;
  double maxY = 0.0;

  for (final rect in params.boundingBoxes) {
    minX = minX < rect.left ? minX : rect.left;
    minY = minY < rect.top ? minY : rect.top;
    maxX = maxX > rect.right ? maxX : rect.right;
    maxY = maxY > rect.bottom ? maxY : rect.bottom;
  }

  double boxWidth = maxX - minX;
  double boxHeight = maxY - minY;

  if (boxWidth <= 0 || boxHeight <= 0) {
    var finalImage = image;
    if (image.width > params.maxDimension ||
        image.height > params.maxDimension) {
      int targetWidth;
      int targetHeight;
      if (image.width > image.height) {
        targetWidth = params.maxDimension;
        targetHeight = (image.height * (params.maxDimension / image.width))
            .round();
      } else {
        targetHeight = params.maxDimension;
        targetWidth = (image.width * (params.maxDimension / image.height))
            .round();
      }
      finalImage = img.copyResize(
        image,
        width: targetWidth,
        height: targetHeight,
      );
    }
    final bytes = img.encodeJpg(finalImage, quality: params.quality);
    await File(params.outputPath).writeAsBytes(bytes);
    return;
  }

  double padX = boxWidth * params.paddingPercent;
  double padY = boxHeight * params.paddingPercent;

  int cropX = (minX - padX).round().clamp(0, image.width - 1);
  int cropY = (minY - padY).round().clamp(0, image.height - 1);
  int cropWidth = ((maxX + padX) - cropX).round().clamp(1, image.width - cropX);
  int cropHeight = ((maxY + padY) - cropY).round().clamp(
    1,
    image.height - cropY,
  );

  final croppedImage = img.copyCrop(
    image,
    x: cropX,
    y: cropY,
    width: cropWidth,
    height: cropHeight,
  );

  var finalImage = croppedImage;
  if (croppedImage.width > params.maxDimension ||
      croppedImage.height > params.maxDimension) {
    int targetWidth;
    int targetHeight;
    if (croppedImage.width > croppedImage.height) {
      targetWidth = params.maxDimension;
      targetHeight =
          (croppedImage.height * (params.maxDimension / croppedImage.width))
              .round();
    } else {
      targetHeight = params.maxDimension;
      targetWidth =
          (croppedImage.width * (params.maxDimension / croppedImage.height))
              .round();
    }
    finalImage = img.copyResize(
      croppedImage,
      width: targetWidth,
      height: targetHeight,
    );
  }

  final bytes = img.encodeJpg(finalImage, quality: params.quality);
  await File(params.outputPath).writeAsBytes(bytes);
}

class _FallbackCompressParams {
  final Uint8List imageBytes;
  final int maxDimension;
  final int quality;
  final String outputPath;

  _FallbackCompressParams({
    required this.imageBytes,
    required this.maxDimension,
    required this.quality,
    required this.outputPath,
  });
}

Future<void> _compressAndResizeFallbackIsolate(
  _FallbackCompressParams params,
) async {
  var image = img.decodeImage(params.imageBytes);
  if (image == null) throw Exception('Failed to decode image');

  image = img.bakeOrientation(image);

  var finalImage = image;
  if (image.width > params.maxDimension || image.height > params.maxDimension) {
    int targetWidth;
    int targetHeight;
    if (image.width > image.height) {
      targetWidth = params.maxDimension;
      targetHeight = (image.height * (params.maxDimension / image.width))
          .round();
    } else {
      targetHeight = params.maxDimension;
      targetWidth = (image.width * (params.maxDimension / image.height))
          .round();
    }
    finalImage = img.copyResize(
      image,
      width: targetWidth,
      height: targetHeight,
    );
  }

  final bytes = img.encodeJpg(finalImage, quality: params.quality);
  await File(params.outputPath).writeAsBytes(bytes);
}
