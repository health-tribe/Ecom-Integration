import 'dart:async';

import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:health_tribe_app/core/services/app_speech_service.dart';

/// Host adapter bridging the shared [AppSpeechService] (`speech_to_text`)
/// to the [SpeechToTextAdapter] contract owned by `SharedMlService`.
///
/// Reuses the single native speech recognizer without registering a second
/// speech plugin, while enforcing [CareSessionScope] and [CareCancellationToken].
class HostSpeechToTextAdapter implements SpeechToTextAdapter {
  HostSpeechToTextAdapter({AppSpeechService? speechService})
    : _speech = speechService ?? AppSpeechService.instance;

  final AppSpeechService _speech;

  @override
  Future<bool> isAvailable() async {
    if (AppSpeechService.isSimulator) return false;
    return _speech.initialize(onStatus: (_) {}, onError: (_) {});
  }

  @override
  Future<SpeechRecognitionSessionResult> transcribeOnce({
    required CareSessionScope scope,
    String? localeHint,
    Duration maxDuration = const Duration(seconds: 30),
    CareCancellationToken? cancellationToken,
  }) async {
    if (cancellationToken?.isCancelled == true) {
      return const SpeechRecognitionSessionResult(
        status: AnalysisStatus.cancelled,
        candidates: [],
        errorMessage: 'Speech capture cancelled before start.',
      );
    }

    if (AppSpeechService.isSimulator) {
      return const SpeechRecognitionSessionResult(
        status: AnalysisStatus.modelUnavailable,
        candidates: [],
        errorMessage: 'Native speech recognition is disabled on iOS simulator.',
      );
    }

    final completer = Completer<SpeechRecognitionSessionResult>();
    final locale = (localeHint != null && localeHint.trim().isNotEmpty)
        ? localeHint.trim()
        : (scope.preferredLocale?.trim().isNotEmpty == true
              ? scope.preferredLocale!.trim()
              : 'en_US');

    final ready = await _speech.initialize(
      onStatus: (status) {
        if ((status == 'done' || status == 'notListening') &&
            !completer.isCompleted) {
          completer.complete(
            const SpeechRecognitionSessionResult(
              status: AnalysisStatus.partialResult,
              candidates: [],
            ),
          );
        }
      },
      onError: (err) {
        if (!completer.isCompleted) {
          completer.complete(
            SpeechRecognitionSessionResult(
              status: AnalysisStatus.error,
              candidates: const [],
              errorMessage: err,
            ),
          );
        }
      },
    );

    if (!ready) {
      return const SpeechRecognitionSessionResult(
        status: AnalysisStatus.permissionDenied,
        candidates: [],
        errorMessage: 'Microphone permission denied or speech unavailable.',
      );
    }

    if (cancellationToken?.isCancelled == true) {
      return const SpeechRecognitionSessionResult(
        status: AnalysisStatus.cancelled,
        candidates: [],
        errorMessage: 'Speech capture cancelled.',
      );
    }

    String latestTranscript = '';
    await _speech.listen(
      localeId: locale,
      onResult: (recognizedWords, isFinal) {
        if (cancellationToken?.isCancelled == true) {
          if (!completer.isCompleted) {
            completer.complete(
              const SpeechRecognitionSessionResult(
                status: AnalysisStatus.cancelled,
                candidates: [],
              ),
            );
          }
          return;
        }
        latestTranscript = recognizedWords;
        if (isFinal && !completer.isCompleted) {
          completer.complete(
            SpeechRecognitionSessionResult(
              status: recognizedWords.trim().isEmpty
                  ? AnalysisStatus.lowConfidence
                  : AnalysisStatus.success,
              candidates: [
                if (recognizedWords.trim().isNotEmpty)
                  SpeechTranscriptCandidate(
                    transcript: recognizedWords.trim(),
                    localeTag: locale,
                    isFinal: true,
                  ),
              ],
            ),
          );
        }
      },
    );

    final timer = Timer(maxDuration, () {
      if (!completer.isCompleted) {
        unawaited(_speech.stop());
        completer.complete(
          SpeechRecognitionSessionResult(
            status: latestTranscript.trim().isNotEmpty
                ? AnalysisStatus.partialResult
                : AnalysisStatus.timeout,
            candidates: [
              if (latestTranscript.trim().isNotEmpty)
                SpeechTranscriptCandidate(
                  transcript: latestTranscript.trim(),
                  localeTag: locale,
                  isFinal: false,
                ),
            ],
          ),
        );
      }
    });

    try {
      final result = await completer.future;
      return result;
    } finally {
      timer.cancel();
    }
  }

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> cancel() => _speech.cancel();

  @override
  Future<void> dispose() async {
    _speech.clearActiveCallbacks();
    await _speech.cancel();
  }
}
