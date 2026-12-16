import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:google_mlkit_language_id/google_mlkit_language_id.dart';

import '../../contracts/adapter_contracts.dart';
import '../../models/analysis_status.dart';
import '../../models/confidence.dart';

/// Lazy, platform-guarded adapter for `google_mlkit_language_id` (`^0.11.1`).
class MlKitLanguageIdAdapter implements LanguageIdentifierAdapter {
  MlKitLanguageIdAdapter({this.confidenceThreshold = 0.45});

  final double confidenceThreshold;
  LanguageIdentifier? _identifier;
  bool _unavailable = false;

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<bool> isAvailable() async => _isMobilePlatform && !_unavailable;

  LanguageIdentifier _getOrCreate() {
    return _identifier ??= LanguageIdentifier(
      confidenceThreshold: confidenceThreshold,
    );
  }

  @override
  Future<LanguageAdapterOutput> identifyPossibleLanguages(
    String text, {
    CareCancellationToken? cancellationToken,
  }) async {
    if (!_isMobilePlatform || _unavailable) {
      return const LanguageAdapterOutput(
        status: AnalysisStatus.modelUnavailable,
        predictions: [],
        errorMessage: 'ML Kit Language ID is supported only on Android/iOS.',
      );
    }
    if (cancellationToken?.isCancelled == true) {
      return const LanguageAdapterOutput(
        status: AnalysisStatus.cancelled,
        predictions: [],
      );
    }

    try {
      final results = await _getOrCreate().identifyPossibleLanguages(text);
      if (cancellationToken?.isCancelled == true) {
        return const LanguageAdapterOutput(
          status: AnalysisStatus.cancelled,
          predictions: [],
        );
      }
      final preds = results
          .map(
            (r) => NativeLanguagePrediction(
              bcp47Tag: r.languageTag,
              confidence: r.confidence,
            ),
          )
          .toList(growable: false);
      return LanguageAdapterOutput(
        status: preds.isEmpty
            ? AnalysisStatus.lowConfidence
            : AnalysisStatus.success,
        predictions: preds,
      );
    } on MissingPluginException catch (e) {
      _unavailable = true;
      return LanguageAdapterOutput(
        status: AnalysisStatus.modelUnavailable,
        predictions: const [],
        errorMessage: e.message,
      );
    } on PlatformException catch (e) {
      return LanguageAdapterOutput(
        status: AnalysisStatus.error,
        predictions: const [],
        errorMessage: e.message ?? e.code,
      );
    } catch (e) {
      return LanguageAdapterOutput(
        status: AnalysisStatus.error,
        predictions: const [],
        errorMessage: e.toString(),
      );
    }
  }

  @override
  Future<void> dispose() async {
    final instance = _identifier;
    _identifier = null;
    if (instance != null) {
      try {
        await instance.close();
      } catch (_) {}
    }
  }
}
