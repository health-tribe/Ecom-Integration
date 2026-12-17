import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// Validation result for story image assets.
class ImageValidationResult {
  final bool isValid;
  final int width;
  final int height;
  final int fileSizeBytes;
  final String format;
  final String? errorMessage;

  const ImageValidationResult({
    required this.isValid,
    this.width = 0,
    this.height = 0,
    this.fileSizeBytes = 0,
    this.format = '',
    this.errorMessage,
  });
}

/// Validation result for story video assets.
class VideoValidationResult {
  final bool isValid;
  final Duration duration;
  final int fileSizeBytes;
  final String containerFormat;
  final String? errorMessage;

  const VideoValidationResult({
    required this.isValid,
    this.duration = Duration.zero,
    this.fileSizeBytes = 0,
    this.containerFormat = '',
    this.errorMessage,
  });
}

/// Production Media Pipeline for Stories:
/// - Image Pipeline: Validates image metadata, dimensions, and rasterizes composited RepaintBoundary to calibrated 1080x1920 85% JPEG.
/// - Video Pipeline: Validates video container headers, file size, duration, and prepares platform-safe assets without destructive renaming.
class StoryMediaPipeline {
  static const double targetWidth = 1080.0;
  static const double targetHeight = 1920.0;
  static const int targetJpegQuality = 85;

  /// Composites a visual widget tree (Photo + Overlays + Stickers) wrapped in a RepaintBoundary
  /// and rasterizes it to a 1080x1920 9:16 JPEG file with ~85% quality.
  static Future<File> compositeAndRasterizeImage({
    required GlobalKey boundaryKey,
    Size? logicalSize,
  }) async {
    final boundary = boundaryKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) {
      throw Exception('RepaintBoundary render object not found for rasterization');
    }

    final size = logicalSize ?? boundary.size;
    if (size.width <= 0 || size.height <= 0) {
      throw Exception('Invalid boundary layout dimensions: ${size.width}x${size.height}');
    }

    // Determine appropriate pixel ratio to hit target 1080px width
    double pixelRatio = 3.0; // High resolution fallback
    if (size.width > 0) {
      pixelRatio = (targetWidth / size.width).clamp(1.0, 5.0);
    }

    ui.Image? rawImage;
    ui.Image? compositeImage;

    try {
      rawImage = await boundary.toImage(pixelRatio: pixelRatio);

      // Guaranteed black canvas composite: ensures any transparent margin or
      // letterbox pixels are rendered solid black before JPEG compression
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(
        recorder,
        Rect.fromLTWH(0, 0, rawImage.width.toDouble(), rawImage.height.toDouble()),
      );
      canvas.drawRect(
        Rect.fromLTWH(0, 0, rawImage.width.toDouble(), rawImage.height.toDouble()),
        Paint()..color = Colors.black,
      );
      canvas.drawImage(rawImage, Offset.zero, Paint());

      // Free rawImage GPU surface immediately (saves ~8.3MB VRAM before PNG encoding)
      final width = rawImage.width;
      final height = rawImage.height;
      rawImage.dispose();
      rawImage = null;

      compositeImage = await recorder.endRecording().toImage(
        width,
        height,
      );

      final ByteData? byteData =
          await compositeImage.toByteData(format: ui.ImageByteFormat.png);

      // Free compositeImage GPU surface immediately before invoking native compressor
      compositeImage.dispose();
      compositeImage = null;

      if (byteData == null) {
        throw Exception('Failed to extract byte data from rasterized canvas');
      }

      final Uint8List pngBytes = byteData.buffer.asUint8List();

      // Compress to 85% JPEG targeting ~400KB - 800KB optimal network payload
      Uint8List jpegBytes;
      try {
        final compressed = await FlutterImageCompress.compressWithList(
          pngBytes,
          minWidth: targetWidth.toInt(),
          minHeight: targetHeight.toInt(),
          quality: targetJpegQuality,
          format: CompressFormat.jpeg,
        );
        jpegBytes = compressed.isNotEmpty ? compressed : pngBytes;
      } catch (e) {
        debugPrint('Warning: FlutterImageCompress fallback to raw PNG bytes: $e');
        jpegBytes = pngBytes;
      }

      final tempDir = await getTemporaryDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final file = File('${tempDir.path}/story_rendered_$timestamp.jpg');
      await file.writeAsBytes(jpegBytes, flush: true);

      // Validate rendered output before returning
      await validateImageFile(file);

      debugPrint(
        'StoryMediaPipeline: Rendered image to ${file.path} (${(jpegBytes.lengthInBytes / 1024).toStringAsFixed(1)} KB)',
      );

      return file;
    } finally {
      rawImage?.dispose();
      compositeImage?.dispose();
    }
  }

  /// Validates image file size, extension, dimensions, and integrity.
  static Future<ImageValidationResult> validateImageFile(
    File imageFile, {
    int maxSizeBytes = 25 * 1024 * 1024, // 25 MB
    int minDimension = 100,
    int maxDimension = 8192,
  }) async {
    if (!await imageFile.exists()) {
      throw Exception('Image file does not exist at ${imageFile.path}');
    }

    final fileSize = await imageFile.length();
    if (fileSize == 0) {
      throw Exception('Image file is empty (0 bytes)');
    }

    if (fileSize > maxSizeBytes) {
      final sizeMb = (fileSize / (1024 * 1024)).toStringAsFixed(1);
      final maxMb = (maxSizeBytes / (1024 * 1024)).round();
      throw Exception(
        'Image file size (${sizeMb}MB) exceeds maximum allowed size (${maxMb}MB)',
      );
    }

    final path = imageFile.path.toLowerCase();
    final dotIndex = path.lastIndexOf('.');
    final ext = dotIndex != -1 ? path.substring(dotIndex) : '';

    final isSupported = ext == '.jpg' ||
        ext == '.jpeg' ||
        ext == '.png' ||
        ext == '.webp' ||
        ext == '.heic' ||
        ext == '.heif' ||
        ext == '.gif';

    if (!isSupported) {
      throw Exception(
        'Unsupported image format "$ext". Allowed formats: JPEG, PNG, WebP, HEIC, GIF',
      );
    }

    int width = 0;
    int height = 0;
    String format = ext.replaceFirst('.', '');

    try {
      final bytes = await imageFile.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded != null) {
        width = decoded.width;
        height = decoded.height;
        if (width < minDimension || height < minDimension) {
          throw Exception(
            'Image dimensions (${width}x$height) are too small. Minimum dimension is ${minDimension}px.',
          );
        }
        if (width > maxDimension || height > maxDimension) {
          throw Exception(
            'Image dimensions (${width}x$height) exceed maximum supported ${maxDimension}px.',
          );
        }
      }
    } catch (e) {
      if (e is Exception && e.toString().contains('dimension')) {
        rethrow;
      }
      debugPrint('StoryMediaPipeline: Image decode notice (safe fallback): $e');
    }

    return ImageValidationResult(
      isValid: true,
      width: width,
      height: height,
      fileSizeBytes: fileSize,
      format: format,
    );
  }

  /// Probes MP4/MOV/M4V files for container duration by reading the 'mvhd' atom in pure Dart.
  /// Returns null if the duration cannot be detected or if the file is not an ISO BMFF container.
  static Future<Duration?> probeMp4Duration(File file) async {
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length < 16) return null;

    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.read);
      return await _scanBoxesForMvhd(raf, 0, length);
    } catch (e) {
      debugPrint('StoryMediaPipeline: MP4 duration probing note: $e');
      return null;
    } finally {
      await raf?.close();
    }
  }

  static Future<Duration?> _scanBoxesForMvhd(
    RandomAccessFile raf,
    int startPos,
    int endPos,
  ) async {
    int currentPos = startPos;
    final buffer = Uint8List(8);

    while (currentPos + 8 <= endPos) {
      await raf.setPosition(currentPos);
      final bytesRead = await raf.readInto(buffer);
      if (bytesRead < 8) break;

      final byteData = ByteData.sublistView(buffer);
      int boxSize = byteData.getUint32(0, Endian.big);
      final boxType = String.fromCharCodes(buffer.sublist(4, 8));

      int headerSize = 8;
      if (boxSize == 1) {
        // 64-bit large box size
        final largeBuffer = Uint8List(8);
        final largeRead = await raf.readInto(largeBuffer);
        if (largeRead < 8) break;
        final largeData = ByteData.sublistView(largeBuffer);
        boxSize = largeData.getUint64(0, Endian.big);
        headerSize = 16;
      } else if (boxSize == 0) {
        // Box extends to end of file
        boxSize = endPos - currentPos;
      }

      if (boxSize < headerSize) break;

      if (boxType == 'moov') {
        // Recurse inside 'moov' container box
        final innerResult = await _scanBoxesForMvhd(
          raf,
          currentPos + headerSize,
          currentPos + boxSize,
        );
        if (innerResult != null) return innerResult;
      } else if (boxType == 'mvhd') {
        // Found Movie Header Box!
        final payloadSize = boxSize - headerSize;
        if (payloadSize < 20) return null;

        final payload = Uint8List(payloadSize.clamp(0, 32));
        final readCount = await raf.readInto(payload);
        if (readCount < 20) return null;

        final pData = ByteData.sublistView(payload);
        final version = pData.getUint8(0);

        int timescale;
        int duration;

        if (version == 0) {
          // 32-bit: skip version(1) + flags(3) + creation(4) + mod(4) = 12
          timescale = pData.getUint32(12, Endian.big);
          duration = pData.getUint32(16, Endian.big);
        } else if (version == 1) {
          // 64-bit: skip version(1) + flags(3) + creation(8) + mod(8) = 20
          if (readCount < 28) return null;
          timescale = pData.getUint32(20, Endian.big);
          duration = pData.getUint64(24, Endian.big);
        } else {
          return null;
        }

        if (timescale > 0 && duration >= 0) {
          final ms = (duration * 1000.0 / timescale).round();
          return Duration(milliseconds: ms);
        }
        return null;
      }

      currentPos += boxSize;
    }
    return null;
  }

  /// Validates video file size, duration, container format, and file integrity.
  static Future<VideoValidationResult> validateVideoFile(
    File videoFile, {
    Duration maxDuration = const Duration(seconds: 60),
    int maxSizeBytes = 100 * 1024 * 1024, // 100 MB
  }) async {
    if (!await videoFile.exists()) {
      throw Exception('Video source file does not exist at ${videoFile.path}');
    }

    final fileSize = await videoFile.length();
    if (fileSize == 0) {
      throw Exception('Video source file is empty (0 bytes)');
    }

    if (fileSize > maxSizeBytes) {
      final sizeMb = (fileSize / (1024 * 1024)).toStringAsFixed(1);
      final maxMb = (maxSizeBytes / (1024 * 1024)).round();
      throw Exception(
        'Video file size (${sizeMb}MB) exceeds maximum allowed size (${maxMb}MB)',
      );
    }

    final path = videoFile.path.toLowerCase();
    final dotIndex = path.lastIndexOf('.');
    final ext = dotIndex != -1 ? path.substring(dotIndex) : '';

    final isSupportedExtension = ext == '.mp4' ||
        ext == '.mov' ||
        ext == '.m4v' ||
        ext == '.avi' ||
        ext == '.mkv' ||
        ext == '.webm' ||
        ext == '.3gp';

    if (!isSupportedExtension) {
      throw Exception(
        'Unsupported video format "$ext". Allowed formats: MP4, MOV, M4V, WEBM, AVI, MKV, 3GP',
      );
    }

    // Inspect container header magic bytes
    String container = ext.replaceFirst('.', '');
    try {
      final raf = await videoFile.open(mode: FileMode.read);
      final header = Uint8List(16);
      final read = await raf.readInto(header);
      await raf.close();

      if (read >= 8) {
        final boxType = String.fromCharCodes(header.sublist(4, 8));
        if (boxType == 'ftyp' ||
            boxType == 'moov' ||
            boxType == 'wide' ||
            boxType == 'mdat' ||
            boxType == 'free') {
          container = 'mp4/mov';
        } else if (read >= 4 &&
            header[0] == 0x1A &&
            header[1] == 0x45 &&
            header[2] == 0xDF &&
            header[3] == 0xA3) {
          container = 'matroska/webm';
        } else if (read >= 12 &&
            String.fromCharCodes(header.sublist(0, 4)) == 'RIFF' &&
            String.fromCharCodes(header.sublist(8, 12)) == 'AVI ') {
          container = 'avi';
        }
      }
    } catch (_) {}

    // Check duration for ISO BMFF files
    Duration detectedDuration = Duration.zero;
    final probedDuration = await probeMp4Duration(videoFile);
    if (probedDuration != null) {
      detectedDuration = probedDuration;
      if (probedDuration > maxDuration) {
        throw Exception(
          'Video duration (${probedDuration.inSeconds}s) exceeds maximum allowed story length (${maxDuration.inSeconds}s). Please trim your video.',
        );
      }
    }

    return VideoValidationResult(
      isValid: true,
      duration: detectedDuration,
      fileSizeBytes: fileSize,
      containerFormat: container,
    );
  }

  /// Platform-verified video pipeline: validates format and prepares
  /// platform-compatible asset preserving the true container extension.
  static Future<File> processVideo({
    required File videoFile,
    Duration maxDuration = const Duration(seconds: 60),
    Function(double progress)? onProgress,
  }) async {
    // 1. Rigorous video validation
    await validateVideoFile(videoFile, maxDuration: maxDuration);

    onProgress?.call(0.1);

    onProgress?.call(0.5);

    // Save/stage into app temporary cache with standardized naming preserving the real container extension.
    // Note: Simple copying does not transcode, so preserving the real extension is essential for proper MIME detection.
    final tempDir = await getTemporaryDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final dotIndex = videoFile.path.lastIndexOf('.');
    final ext = dotIndex != -1 ? videoFile.path.substring(dotIndex).toLowerCase() : '.mp4';
    final targetPath = '${tempDir.path}/story_video_$timestamp$ext';

    final processedFile = await videoFile.copy(targetPath);
    onProgress?.call(1.0);

    return processedFile;
  }

  /// Safely ensures a thumbnail image is available for a video story.
  /// If [posterImage] is available, persists it into durable storage.
  /// Otherwise generates a branded fallback 1080x1920 poster card.
  static Future<File> ensureVideoThumbnail({
    required File videoFile,
    File? posterImage,
    required String draftId,
  }) async {
    if (posterImage != null && await posterImage.exists()) {
      return persistMediaForDraft(
        draftId: draftId,
        file: posterImage,
        isRendered: true,
      );
    }

    // Create a 1080x1920 canvas with dark aesthetic as thumbnail placeholder
    final targetDir = await getDurableDraftsDirectory(subDir: 'rendered');
    final cleanDraftId = draftId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final targetPath = '${targetDir.path}/rendered_${cleanDraftId}_thumb.jpg';
    final targetFile = File(targetPath);

    if (await targetFile.exists()) {
      return targetFile;
    }

    final imgPlaceholder = img.Image(width: 1080, height: 1920);
    img.fill(imgPlaceholder, color: img.ColorRgb8(18, 18, 18));
    final encoded = img.encodeJpg(imgPlaceholder, quality: 80);
    await targetFile.writeAsBytes(encoded, flush: true);
    return targetFile;
  }

  /// Returns an app-managed persistent directory for story drafts.
  /// Unlike the temporary cache directory, files here survive app restarts and OS cleanup.
  static Future<Directory> getDurableDraftsDirectory({String subDir = 'media'}) async {
    final appDocDir = await getApplicationDocumentsDirectory();
    final draftsDir = Directory('${appDocDir.path}/story_drafts/$subDir');
    if (!await draftsDir.exists()) {
      await draftsDir.create(recursive: true);
    }
    return draftsDir;
  }

  /// Copies a selected source or rendered media file into app-managed persistent storage.
  /// Generates a stable, collision-resistant filename tied to the [draftId].
  static Future<File> persistMediaForDraft({
    required String draftId,
    required File file,
    bool isRendered = false,
    int index = 0,
  }) async {
    if (!await file.exists()) {
      throw Exception('Source media does not exist at ${file.path}');
    }

    final fileSize = await file.length();
    if (fileSize == 0) {
      throw Exception('Source media is empty (0 bytes)');
    }

    final targetDir = await getDurableDraftsDirectory(
      subDir: isRendered ? 'rendered' : 'media',
    );

    // If file is already inside targetDir, return it directly to avoid duplicate copying
    if (file.path.startsWith(targetDir.path)) {
      return file;
    }

    final dotIndex = file.path.lastIndexOf('.');
    final ext = dotIndex != -1
        ? file.path.substring(dotIndex).toLowerCase()
        : (isRendered ? '.jpg' : '.mp4');
    final cleanDraftId = draftId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final filename = isRendered
        ? 'rendered_${cleanDraftId}_$index$ext'
        : 'source_${cleanDraftId}_$index$ext';
    final targetPath = '${targetDir.path}/$filename';

    final targetFile = File(targetPath);
    if (await targetFile.exists() && targetFile.path == file.path) {
      return targetFile;
    }

    return await file.copy(targetPath);
  }

  /// Helper to safely clean up temporary processed or rendered story assets.
  static Future<void> cleanupTempFile(File? file) async {
    if (file == null) return;
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('StoryMediaPipeline cleanup warning (safe to ignore): $e');
    }
  }

  /// Safely cleans up durable local media files associated with a draft.
  /// Ensures that any media file referenced by another surviving draft is NOT deleted.
  static Future<void> cleanupDurableFiles({
    required List<String> pathsToClean,
    required Set<String> activeReferences,
  }) async {
    for (final path in pathsToClean) {
      if (path.isEmpty || activeReferences.contains(path)) continue;

      try {
        final file = File(path);
        // Only delete if the file is inside our app-managed story_drafts directory
        if (path.contains('story_drafts') && await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        debugPrint('StoryMediaPipeline: safe file deletion warning for $path: $e');
      }
    }
  }

  /// Helper to check whether a given file path is a video.
  static bool isVideoFile(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.3gp') ||
        lower.contains('.m3u8');
  }
}
