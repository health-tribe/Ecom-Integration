import 'analysis_status.dart';

enum ImageQualityIssue {
  blurry('BLURRY'),
  lowResolution('LOW_RESOLUTION'),
  poorIllumination('POOR_ILLUMINATION'),
  excessiveGlare('EXCESSIVE_GLARE'),
  orientationIssue('ORIENTATION_ISSUE'),
  unreadableLabelText('UNREADABLE_LABEL_TEXT'),
  corruptedFile('CORRUPTED_FILE'),
  unsupportedFormat('UNSUPPORTED_FORMAT');

  const ImageQualityIssue(this.wireValue);
  final String wireValue;
}

class ImageQualityAssessment {
  const ImageQualityAssessment({
    required this.status,
    required this.isAcceptableForOcr,
    required this.issues,
    required this.advisorySuggestions,
    this.width,
    this.height,
    this.sharpnessScore,
    this.meanLuminance,
    this.glareRatio,
    this.exifOrientation,
    this.blocksComplaintSubmission = false,
  });

  final AnalysisStatus status;
  final bool isAcceptableForOcr;
  final List<ImageQualityIssue> issues;
  final List<String> advisorySuggestions;
  final int? width;
  final int? height;
  final double? sharpnessScore;
  final double? meanLuminance;
  final double? glareRatio;
  final int? exifOrientation;

  /// Quality checks are strictly advisory and NEVER block complaint submission.
  final bool blocksComplaintSubmission;

  /// Appends [ImageQualityIssue.unreadableLabelText] without re-decoding pixels.
  ImageQualityAssessment withRecognizedTextCheck(String? recognizedText) {
    if (recognizedText == null ||
        recognizedText.trim().length >= 6 ||
        issues.contains(ImageQualityIssue.unreadableLabelText)) {
      return this;
    }
    return ImageQualityAssessment(
      status: status == AnalysisStatus.success
          ? AnalysisStatus.partialResult
          : status,
      isAcceptableForOcr: isAcceptableForOcr,
      issues: [...issues, ImageQualityIssue.unreadableLabelText],
      advisorySuggestions: [
        ...advisorySuggestions,
        'Very little text could be read from the image. You can retake or enter details manually.',
      ],
      width: width,
      height: height,
      sharpnessScore: sharpnessScore,
      meanLuminance: meanLuminance,
      glareRatio: glareRatio,
      exifOrientation: exifOrientation,
      blocksComplaintSubmission: false,
    );
  }

  Map<String, dynamic> toJson() => {
    'status': status.wireValue,
    'is_acceptable_for_ocr': isAcceptableForOcr,
    'blocks_complaint_submission': blocksComplaintSubmission,
    'issues': issues.map((i) => i.wireValue).toList(growable: false),
    'advisory_suggestions': advisorySuggestions,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (sharpnessScore != null) 'sharpness_score': sharpnessScore,
    if (meanLuminance != null) 'mean_luminance': meanLuminance,
    if (glareRatio != null) 'glare_ratio': glareRatio,
    if (exifOrientation != null) 'exif_orientation': exifOrientation,
  };
}
