/// Independently controllable feature flags for on-device Care Intelligence.
///
/// [masterEnabled] defaults to `false` for host production integration so
/// capabilities can be rolled out gradually and rolled back independently.
class CareIntelligenceFeatureFlags {
  const CareIntelligenceFeatureFlags({
    this.masterEnabled = false,
    this.languageIdentificationEnabled = true,
    this.intentSuggestionsEnabled = true,
    this.ocrEnabled = true,
    this.entityExtractionEnabled = true,
    this.barcodeRecognitionEnabled = true,
    this.imageQualityAssistanceEnabled = true,
    this.contextValidationEnabled = true,
    this.presentationSuggestionsEnabled = true,
    this.preferMlKitLanguageId = true,
    this.enableDevanagariOcr = true,
  });

  /// Production-safe default: all intelligence disabled until opted in.
  static const CareIntelligenceFeatureFlags productionDisabled =
      CareIntelligenceFeatureFlags(masterEnabled: false);

  /// Fully enabled configuration for opt-in / staging / test verification.
  static const CareIntelligenceFeatureFlags allEnabled =
      CareIntelligenceFeatureFlags(masterEnabled: true);

  final bool masterEnabled;
  final bool languageIdentificationEnabled;
  final bool intentSuggestionsEnabled;
  final bool ocrEnabled;
  final bool entityExtractionEnabled;
  final bool barcodeRecognitionEnabled;
  final bool imageQualityAssistanceEnabled;
  final bool contextValidationEnabled;
  final bool presentationSuggestionsEnabled;
  final bool preferMlKitLanguageId;
  final bool enableDevanagariOcr;

  bool get effectiveLanguageId =>
      masterEnabled && languageIdentificationEnabled;
  bool get effectiveIntentSuggestions =>
      masterEnabled && intentSuggestionsEnabled;
  bool get effectiveOcr => masterEnabled && ocrEnabled;
  bool get effectiveEntityExtraction =>
      masterEnabled && entityExtractionEnabled;
  bool get effectiveBarcodeRecognition =>
      masterEnabled && barcodeRecognitionEnabled;
  bool get effectiveImageQuality =>
      masterEnabled && imageQualityAssistanceEnabled;
  bool get effectiveContextValidation =>
      masterEnabled && contextValidationEnabled;
  bool get effectivePresentationSuggestions =>
      masterEnabled && presentationSuggestionsEnabled;
}

/// Independent enablement flags for app-root [SharedMlService] consumers
/// (Nutrition, Klik, Workouts, Health Documents, Speech-to-Text, and Care).
///
/// Kept intentionally decoupled from [CareIntelligenceFeatureFlags.masterEnabled]
/// so disabling Customer Care AI never blocks other shared ML consumers.
class SharedRuntimeFlags {
  const SharedRuntimeFlags({
    this.sharedServicesEnabled = true,
    this.languageIdEnabled = true,
    this.ocrEnabled = true,
    this.barcodeRecognitionEnabled = true,
    this.speechToTextEnabled = true,
  });

  static const SharedRuntimeFlags allEnabled = SharedRuntimeFlags();
  static const SharedRuntimeFlags disabled = SharedRuntimeFlags(
    sharedServicesEnabled: false,
  );

  final bool sharedServicesEnabled;
  final bool languageIdEnabled;
  final bool ocrEnabled;
  final bool barcodeRecognitionEnabled;
  final bool speechToTextEnabled;

  bool get effectiveLanguageId => sharedServicesEnabled && languageIdEnabled;
  bool get effectiveOcr => sharedServicesEnabled && ocrEnabled;
  bool get effectiveBarcodeRecognition =>
      sharedServicesEnabled && barcodeRecognitionEnabled;
  bool get effectiveSpeechToText =>
      sharedServicesEnabled && speechToTextEnabled;
}

class CareIntelligenceLimits {
  const CareIntelligenceLimits({
    this.maxTextLength = 4000,
    this.maxImageBytes = 26214400, // 25 MiB matching host CareEvidenceFile
    this.maxImageDimensionPx = 2048,
    this.maxRawImageDimensionPx = 8192,
    this.maxDecodedPixels = 24000000, // 24 MP decompression-bomb budget
    this.maxPdfBytes = 10485760, // 10 MiB for on-device PDF inspection
    this.maxPdfPages = 10,
    this.maxConcurrentJobs = 2,
    this.maxQueuedJobs = 8,
    this.duplicateCacheCapacity = 32,
    this.recognitionCacheTtl = const Duration(minutes: 5),
    this.retainOcrTextInCache = false,
    this.languageTimeout = const Duration(milliseconds: 1500),
    this.ocrTimeout = const Duration(milliseconds: 8000),
    this.barcodeTimeout = const Duration(milliseconds: 4000),
    this.contextValidationTimeout = const Duration(milliseconds: 5000),
    this.overallTimeout = const Duration(milliseconds: 12000),
    this.tempArtifactTtl = const Duration(minutes: 10),
  });

  final int maxTextLength;
  final int maxImageBytes;
  final int maxImageDimensionPx;
  final int maxRawImageDimensionPx;
  final int maxDecodedPixels;
  final int maxPdfBytes;
  final int maxPdfPages;
  final int maxConcurrentJobs;
  final int maxQueuedJobs;
  final int duplicateCacheCapacity;
  final Duration recognitionCacheTtl;
  final bool retainOcrTextInCache;
  final Duration languageTimeout;
  final Duration ocrTimeout;
  final Duration barcodeTimeout;
  final Duration contextValidationTimeout;
  final Duration overallTimeout;
  final Duration tempArtifactTtl;
}

class CareIntelligenceConfig {
  const CareIntelligenceConfig({
    this.flags = CareIntelligenceFeatureFlags.productionDisabled,
    this.limits = const CareIntelligenceLimits(),
    this.minimumImageWidthPx = 480,
    this.minimumImageHeightPx = 360,
    this.blurLaplacianThreshold = 85.0,
    this.darkMeanLuminanceThreshold = 45.0,
    this.glarePixelLuminanceThreshold = 248,
    this.glareMaxFractionThreshold = 0.22,
  });

  final CareIntelligenceFeatureFlags flags;
  final CareIntelligenceLimits limits;
  final int minimumImageWidthPx;
  final int minimumImageHeightPx;
  final double blurLaplacianThreshold;
  final double darkMeanLuminanceThreshold;
  final int glarePixelLuminanceThreshold;
  final double glareMaxFractionThreshold;
}
