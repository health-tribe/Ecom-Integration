import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../configuration/intelligence_config.dart';
import '../image_quality/image_quality_analyzer.dart';
import '../models/analysis_status.dart';
import '../models/image_quality_models.dart';

class ImageHeaderDimensions {
  const ImageHeaderDimensions({
    required this.format,
    required this.width,
    required this.height,
  });

  final String format;
  final int width;
  final int height;

  int get pixelCount => width * height;
}

class PreprocessedImageOutput {
  const PreprocessedImageOutput({
    required this.quality,
    this.resizedJpegBytes,
    this.requiresTempFile = false,
  });

  final ImageQualityAssessment quality;
  final Uint8List? resizedJpegBytes;
  final bool requiresTempFile;
}

/// Shared, memory-protected image inspector and preprocessor.
///
/// 1. Validates container magic bytes & file/byte size before decoding.
/// 2. Reads image dimensions from headers BEFORE pixel allocation to reject
///    decompression bombs (`maxDecodedPixels`, `maxRawDimensionPx`).
/// 3. Decodes pixels AT MOST ONCE inside a worker isolate, producing both
///    quality metrics and bounded resized JPEG bytes when dimensions exceed
///    `maxImageDimensionPx`.
class SharedImagePreprocessor {
  const SharedImagePreprocessor();

  /// Inspects container headers without allocating pixel buffers.
  static ImageHeaderDimensions? inspectHeaderDimensions(Uint8List bytes) {
    if (bytes.length < 12) return null;

    // PNG: 89 50 4E 47 0D 0A 1A 0A + IHDR (width @ 16..19, height @ 20..23)
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      final w = _readUint32BE(bytes, 16);
      final h = _readUint32BE(bytes, 20);
      if (w > 0 && h > 0) {
        return ImageHeaderDimensions(format: 'png', width: w, height: h);
      }
      return null;
    }

    // GIF: GIF87a / GIF89a (width @ 6..7 LE, height @ 8..9 LE)
    if (bytes.length >= 10 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      final w = _readUint16LE(bytes, 6);
      final h = _readUint16LE(bytes, 8);
      if (w > 0 && h > 0) {
        return ImageHeaderDimensions(format: 'gif', width: w, height: h);
      }
      return null;
    }

    // BMP: BM (width @ 18..21 LE, height @ 22..25 LE)
    if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      final w = _readUint32LE(bytes, 18);
      final h = _readUint32LE(bytes, 22).abs();
      if (w > 0 && h > 0) {
        return ImageHeaderDimensions(format: 'bmp', width: w, height: h);
      }
      return null;
    }

    // JPEG: FF D8 FF -> scan SOF markers (0xC0..0xC3, 0xC5..0xC7, 0xC9..0xCB, 0xCD..0xCF)
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      var offset = 2;
      while (offset + 9 < bytes.length) {
        if (bytes[offset] != 0xFF) {
          offset++;
          continue;
        }
        while (offset < bytes.length && bytes[offset] == 0xFF) {
          offset++;
        }
        if (offset >= bytes.length) break;
        final marker = bytes[offset];
        offset++;
        if (marker == 0xD8 || marker == 0xD9 || marker == 0x00) continue;
        if (marker >= 0xD0 && marker <= 0xD7) continue;
        if (offset + 2 > bytes.length) break;
        final segLen = _readUint16BE(bytes, offset);
        if (segLen < 2 || offset + segLen > bytes.length) break;
        final isSof =
            (marker >= 0xC0 && marker <= 0xC3) ||
            (marker >= 0xC5 && marker <= 0xC7) ||
            (marker >= 0xC9 && marker <= 0xCB) ||
            (marker >= 0xCD && marker <= 0xCF);
        if (isSof && segLen >= 7) {
          final h = _readUint16BE(bytes, offset + 3);
          final w = _readUint16BE(bytes, offset + 5);
          if (w > 0 && h > 0) {
            return ImageHeaderDimensions(format: 'jpeg', width: w, height: h);
          }
          return null;
        }
        offset += segLen;
      }
      return null;
    }

    // WebP: RIFF....WEBP + VP8X / VP8 / VP8L
    if (bytes.length >= 30 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      final chunkTag = String.fromCharCodes(bytes.sublist(12, 16));
      if (chunkTag == 'VP8X') {
        final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
        final h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
        return ImageHeaderDimensions(format: 'webp', width: w, height: h);
      }
      if (chunkTag == 'VP8 ' &&
          bytes[23] == 0x9D &&
          bytes[24] == 0x01 &&
          bytes[25] == 0x2A) {
        final w = _readUint16LE(bytes, 26) & 0x3FFF;
        final h = _readUint16LE(bytes, 28) & 0x3FFF;
        if (w > 0 && h > 0) {
          return ImageHeaderDimensions(format: 'webp', width: w, height: h);
        }
      }
      if (chunkTag == 'VP8L' && bytes[20] == 0x2F) {
        final b0 = bytes[21];
        final b1 = bytes[22];
        final b2 = bytes[23];
        final b3 = bytes[24];
        final w = 1 + (((b1 & 0x3F) << 8) | b0);
        final h = 1 + (((b3 & 0x0F) << 10) | (b2 << 2) | ((b1 & 0xC0) >> 6));
        return ImageHeaderDimensions(format: 'webp', width: w, height: h);
      }
    }

    return null;
  }

  /// Single-decode entry point running header bomb defense + isolate pixel decode.
  static Future<PreprocessedImageOutput> inspectAndPrepare({
    required Uint8List bytes,
    required CareIntelligenceConfig config,
    String? mimeType,
    int exifOrientationDegrees = 0,
    bool evaluateQuality = true,
    bool prepareBoundedResize = true,
  }) async {
    if (bytes.isEmpty) {
      return const PreprocessedImageOutput(
        quality: ImageQualityAssessment(
          status: AnalysisStatus.unsupportedInput,
          isAcceptableForOcr: false,
          issues: [ImageQualityIssue.corruptedFile],
          advisorySuggestions: [
            'The selected image appears empty. You can pick another photo or continue manually.',
          ],
        ),
      );
    }

    if (bytes.length > config.limits.maxImageBytes) {
      return const PreprocessedImageOutput(
        quality: ImageQualityAssessment(
          status: AnalysisStatus.unsupportedInput,
          isAcceptableForOcr: false,
          issues: [ImageQualityIssue.unsupportedFormat],
          advisorySuggestions: [
            'Image exceeds 25 MiB analysis limit. You can still continue manually.',
          ],
        ),
      );
    }

    if (mimeType != null &&
        mimeType.isNotEmpty &&
        !const {
          'image/jpeg',
          'image/jpg',
          'image/png',
          'image/webp',
          'image/bmp',
          'image/gif',
        }.contains(mimeType.toLowerCase())) {
      return const PreprocessedImageOutput(
        quality: ImageQualityAssessment(
          status: AnalysisStatus.unsupportedInput,
          isAcceptableForOcr: false,
          issues: [ImageQualityIssue.unsupportedFormat],
          advisorySuggestions: [
            'Unsupported image format for analysis. You can still attach it manually.',
          ],
        ),
      );
    }

    final header = inspectHeaderDimensions(bytes);
    if (header == null) {
      return const PreprocessedImageOutput(
        quality: ImageQualityAssessment(
          status: AnalysisStatus.unsupportedInput,
          isAcceptableForOcr: false,
          issues: [ImageQualityIssue.corruptedFile],
          advisorySuggestions: [
            'Unable to validate image header. Try retaking or picking another file.',
          ],
        ),
      );
    }

    if (header.width > config.limits.maxRawImageDimensionPx ||
        header.height > config.limits.maxRawImageDimensionPx ||
        header.pixelCount > config.limits.maxDecodedPixels) {
      return PreprocessedImageOutput(
        quality: ImageQualityAssessment(
          status: AnalysisStatus.unsupportedInput,
          isAcceptableForOcr: false,
          width: header.width,
          height: header.height,
          issues: const [ImageQualityIssue.unsupportedFormat],
          advisorySuggestions: [
            'Image dimensions (${header.width}x${header.height}) exceed safe on-device memory limits (${config.limits.maxDecodedPixels ~/ 1000000} MP max). You can still attach it manually.',
          ],
        ),
      );
    }

    // Single decode inside isolate to keep UI thread responsive & avoid repeated decoding.
    return Isolate.run(() {
      final decoded = img.decodeImage(bytes);
      if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
        return const PreprocessedImageOutput(
          quality: ImageQualityAssessment(
            status: AnalysisStatus.unsupportedInput,
            isAcceptableForOcr: false,
            issues: [ImageQualityIssue.corruptedFile],
            advisorySuggestions: [
              'Unable to decode image pixels. Try taking a fresh photo or continue manually.',
            ],
          ),
        );
      }

      if (decoded.width * decoded.height > config.limits.maxDecodedPixels ||
          decoded.width > config.limits.maxRawImageDimensionPx ||
          decoded.height > config.limits.maxRawImageDimensionPx) {
        return PreprocessedImageOutput(
          quality: ImageQualityAssessment(
            status: AnalysisStatus.unsupportedInput,
            isAcceptableForOcr: false,
            width: decoded.width,
            height: decoded.height,
            issues: const [ImageQualityIssue.unsupportedFormat],
            advisorySuggestions: const [
              'Decoded image exceeds safe pixel memory budget.',
            ],
          ),
        );
      }

      final quality = evaluateQuality
          ? ImageQualityAnalyzer(config: config).analyzeDecoded(
              decoded,
              exifOrientationDegrees: exifOrientationDegrees,
            )
          : ImageQualityAssessment(
              status: AnalysisStatus.success,
              isAcceptableForOcr: true,
              issues: const [],
              advisorySuggestions: const [],
              width: decoded.width,
              height: decoded.height,
              exifOrientation: exifOrientationDegrees,
            );

      Uint8List? resizedBytes;
      var needsTemp = false;
      final maxDim = config.limits.maxImageDimensionPx;
      if (prepareBoundedResize &&
          (decoded.width > maxDim || decoded.height > maxDim)) {
        final oriented = img.bakeOrientation(decoded);
        final resized = oriented.width >= oriented.height
            ? img.copyResize(oriented, width: maxDim)
            : img.copyResize(oriented, height: maxDim);
        resizedBytes = Uint8List.fromList(img.encodeJpg(resized, quality: 88));
        needsTemp = true;
      }

      return PreprocessedImageOutput(
        quality: quality,
        resizedJpegBytes: resizedBytes,
        requiresTempFile: needsTemp,
      );
    });
  }

  static int _readUint16BE(Uint8List b, int o) => (b[o] << 8) | b[o + 1];
  static int _readUint16LE(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _readUint32BE(Uint8List b, int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  static int _readUint32LE(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
}
