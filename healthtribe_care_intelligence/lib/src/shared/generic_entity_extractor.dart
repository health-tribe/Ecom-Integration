import '../entities/entity_extractor.dart';
import '../models/analysis_status.dart';
import '../models/confidence.dart';
import '../models/entity_models.dart';

/// Feature-agnostic generic entity extraction interface reusable across
/// Health Tribe modules (Nutrition, Klik, voice tracking, commerce, workouts,
/// health documents, and Customer Care).
abstract interface class GenericEntityExtractor {
  List<CandidateEntity> extractGenericEntities(String text);
}

/// Pure-Dart generic extraction for dates, monetary amounts (integer minor
/// units), and standard error/SKU tokens without Care-specific ticket logic.
class StandardGenericEntityExtractor implements GenericEntityExtractor {
  const StandardGenericEntityExtractor();

  @override
  List<CandidateEntity> extractGenericEntities(String text) {
    final all = const DomainEntityExtractor().extract(text: text).entities;
    return all
        .where(
          (e) =>
              e.entityType == CareEntityType.transactionAmount ||
              e.entityType == CareEntityType.currency ||
              e.entityType == CareEntityType.transactionDate ||
              e.entityType == CareEntityType.manufacturingDate ||
              e.entityType == CareEntityType.expiryDate ||
              e.entityType == CareEntityType.bestBeforeInfo ||
              e.entityType == CareEntityType.appErrorCode ||
              e.entityType == CareEntityType.sku,
        )
        .toList(growable: false);
  }

  /// Helper exposing deterministic confidence separation for downstream features.
  static ConfidenceBreakdown deterministicConfidence(
    double score,
    String note,
  ) => ConfidenceBreakdown(
    nativeModelConfidence: null,
    deterministicScore: score,
    provenanceNote: note,
  );

  static bool isUsableStatus(AnalysisStatus status) => status.isUsable;
}
