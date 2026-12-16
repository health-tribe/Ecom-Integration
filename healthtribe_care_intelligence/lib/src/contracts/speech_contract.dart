import '../models/analysis_status.dart';
import '../models/confidence.dart';

/// Future speech-to-text interface reserved for host `speech_to_text` integration
/// (e.g. voice meal logging, Klik voice capture, or Customer Care dictation).
///
/// V1.1 intentionally provides ONLY this contract and does not bundle or run
/// a speech recognition engine.
class SpeechTranscriptCandidate {
  const SpeechTranscriptCandidate({
    required this.transcript,
    required this.localeTag,
    required this.isFinal,
    this.nativeConfidence,
  });

  final String transcript;
  final String localeTag;
  final bool isFinal;
  final double? nativeConfidence;
}

class SpeechRecognitionSessionResult {
  const SpeechRecognitionSessionResult({
    required this.status,
    required this.candidates,
    this.errorMessage,
  });

  final AnalysisStatus status;
  final List<SpeechTranscriptCandidate> candidates;
  final String? errorMessage;
}

abstract interface class SpeechToTextAdapter {
  Future<bool> isAvailable();

  Future<SpeechRecognitionSessionResult> transcribeOnce({
    required CareSessionScope scope,
    String? localeHint,
    Duration maxDuration = const Duration(seconds: 30),
    CareCancellationToken? cancellationToken,
  });

  Future<void> stop();
  Future<void> cancel();
  Future<void> dispose();
}
