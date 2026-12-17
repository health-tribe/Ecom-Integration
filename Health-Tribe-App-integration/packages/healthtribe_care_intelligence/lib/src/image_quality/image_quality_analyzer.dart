import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../configuration/intelligence_config.dart';
import '../models/analysis_status.dart';
import '../models/image_quality_models.dart';

/// Phase ML-F lightweight pure-Dart image quality analyzer.
///
/// Evaluates resolution, brightness, glare, blur/sharpness, orientation,
/// corruption, and unsupported formats. Strictly advisory; NEVER blocks
/// complaint submission or P0 safety escalation.
class ImageQualityAnalyzer {
  const ImageQualityAnalyzer({this.config = const CareIntelligenceConfig()});

  final CareIntelligenceConfig config;

  ImageQualityAssessment analyzeBytes(
    Uint8List bytes, {
    String? mimeType,
    int exifOrientationDegrees = 0,
    String? recognizedText,
  }) {
    if (bytes.isEmpty) {
      return const ImageQualityAssessment(
        status: AnalysisStatus.unsupportedInput,
        isAcceptableForOcr: false,
        issues: [ImageQualityIssue.corruptedFile],
        advisorySuggestions: [
          'The selected image appears empty. You can pick another photo or describe your issue manually.',
        ],
      );
    }

    if (bytes.length > config.limits.maxImageBytes) {
      return const ImageQualityAssessment(
        status: AnalysisStatus.unsupportedInput,
        isAcceptableForOcr: false,
        issues: [ImageQualityIssue.unsupportedFormat],
        advisorySuggestions: [
          'Image exceeds 25 MiB analysis limit. Please select a smaller image or continue manually.',
        ],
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
      return const ImageQualityAssessment(
        status: AnalysisStatus.unsupportedInput,
        isAcceptableForOcr: false,
        issues: [ImageQualityIssue.unsupportedFormat],
        advisorySuggestions: [
          'Unsupported file format for image analysis. You can still attach it or continue manually.',
        ],
      );
    }

    if (!_hasSupportedImageSignature(bytes)) {
      return const ImageQualityAssessment(
        status: AnalysisStatus.unsupportedInput,
        isAcceptableForOcr: false,
        issues: [ImageQualityIssue.corruptedFile],
        advisorySuggestions: [
          'This file does not appear to be a valid image. Try retaking or picking another file.',
        ],
      );
    }

    final decoded = img.decodeImage(bytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return const ImageQualityAssessment(
        status: AnalysisStatus.unsupportedInput,
        isAcceptableForOcr: false,
        issues: [ImageQualityIssue.corruptedFile],
        advisorySuggestions: [
          'Unable to decode image pixels. Try taking a fresh photo or continue manually.',
        ],
      );
    }

    return analyzeDecoded(
      decoded,
      exifOrientationDegrees: exifOrientationDegrees,
      recognizedText: recognizedText,
    );
  }

  /// Evaluates quality metrics on an already-decoded [img.Image] so callers
  /// never decode the same image twice.
  ImageQualityAssessment analyzeDecoded(
    img.Image decoded, {
    int exifOrientationDegrees = 0,
    String? recognizedText,
  }) {
    final issues = <ImageQualityIssue>[];
    final suggestions = <String>[];

    if (decoded.width < config.minimumImageWidthPx ||
        decoded.height < config.minimumImageHeightPx) {
      issues.add(ImageQualityIssue.lowResolution);
      suggestions.add(
        'Image resolution (${decoded.width}x${decoded.height}) is low; move closer or use a higher-resolution photo for clearer text.',
      );
    }

    if (exifOrientationDegrees != 0 && exifOrientationDegrees % 360 != 0) {
      issues.add(ImageQualityIssue.orientationIssue);
      suggestions.add(
        'Image orientation is rotated ($exifOrientationDegrees°); keeping upright helps label reading.',
      );
    }

    // Downsample to max 256px wide for deterministic, bounded O(1) pixel metrics.
    final sample = decoded.width > 256
        ? img.copyResize(decoded, width: 256)
        : decoded;

    final w = sample.width;
    final h = sample.height;
    final lum = Float64List(w * h);

    var sumLum = 0.0;
    var glareCount = 0;

    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final px = sample.getPixel(x, y);
        final yVal = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        lum[y * w + x] = yVal;
        sumLum += yVal;
        if (yVal >= config.glarePixelLuminanceThreshold) {
          glareCount++;
        }
      }
    }

    final totalPixels = w * h;
    final meanLuminance = totalPixels > 0 ? sumLum / totalPixels : 0.0;
    final glareRatio = totalPixels > 0 ? glareCount / totalPixels : 0.0;

    // Discrete 4-neighbor Laplacian variance/energy as lightweight blur proxy.
    var lapSumSq = 0.0;
    var lapCount = 0;
    if (w >= 3 && h >= 3) {
      for (var y = 1; y < h - 1; y++) {
        for (var x = 1; x < w - 1; x++) {
          final center = lum[y * w + x];
          final lap =
              lum[(y - 1) * w + x] +
              lum[(y + 1) * w + x] +
              lum[y * w + (x - 1)] +
              lum[y * w + (x + 1)] -
              4.0 * center;
          lapSumSq += lap * lap;
          lapCount++;
        }
      }
    }
    final sharpnessScore = lapCount > 0 ? lapSumSq / lapCount : 0.0;

    if (meanLuminance < config.darkMeanLuminanceThreshold) {
      issues.add(ImageQualityIssue.poorIllumination);
      suggestions.add(
        'Photo appears dark; try taking it in brighter lighting without shadows.',
      );
    }

    if (glareRatio > config.glareMaxFractionThreshold) {
      issues.add(ImageQualityIssue.excessiveGlare);
      suggestions.add(
        'Strong glare detected on the surface; tilt slightly away from direct light.',
      );
    }

    // Only flag blur when image is not uniformly flat dark and sharpness is below threshold.
    if (sharpnessScore < config.blurLaplacianThreshold &&
        meanLuminance >= 15.0) {
      issues.add(ImageQualityIssue.blurry);
      suggestions.add(
        'Image may be blurry; hold steady and tap to focus on the label or receipt.',
      );
    }

    if (recognizedText != null && recognizedText.trim().length < 6) {
      issues.add(ImageQualityIssue.unreadableLabelText);
      suggestions.add(
        'Very little text could be read from the image. You can retake or enter details manually.',
      );
    }

    final acceptable = !issues.any(
      (i) =>
          i == ImageQualityIssue.corruptedFile ||
          i == ImageQualityIssue.unsupportedFormat ||
          i == ImageQualityIssue.blurry ||
          i == ImageQualityIssue.lowResolution ||
          i == ImageQualityIssue.poorIllumination,
    );

    return ImageQualityAssessment(
      status: issues.isEmpty
          ? AnalysisStatus.success
          : AnalysisStatus.partialResult,
      isAcceptableForOcr: acceptable,
      issues: issues,
      advisorySuggestions: suggestions,
      width: decoded.width,
      height: decoded.height,
      sharpnessScore: double.parse(sharpnessScore.toStringAsFixed(2)),
      meanLuminance: double.parse(meanLuminance.toStringAsFixed(2)),
      glareRatio: double.parse(glareRatio.toStringAsFixed(4)),
      exifOrientation: exifOrientationDegrees,
      blocksComplaintSubmission: false,
    );
  }

  static bool _hasSupportedImageSignature(Uint8List b) {
    if (b.length < 4) return false;
    // JPEG: FF D8 FF
    if (b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return true;
    // PNG: 89 50 4E 47
    if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
      return true;
    }
    // GIF: GIF8
    if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38) {
      return true;
    }
    // BMP: BM
    if (b[0] == 0x42 && b[1] == 0x4D) return true;
    // WEBP: RIFF....WEBP
    if (b.length >= 12 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    return false;
  }
}
