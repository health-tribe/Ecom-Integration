import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../../contracts/adapter_contracts.dart';
import '../../models/analysis_status.dart';
import '../../models/confidence.dart';
import '../../models/ocr_models.dart';

/// Lazy, script-aware adapter for `google_mlkit_text_recognition` (`^0.13.1`).
///
/// Supports Latin (`TextRecognitionScript.latin`) and Devanagari
/// (`TextRecognitionScript.devanagiri`), handling unavailable native script
/// packs gracefully without fabricating confidence values.
class MlKitTextRecognitionAdapter implements OcrAdapter {
  MlKitTextRecognitionAdapter();

  TextRecognizer? _latinRecognizer;
  TextRecognizer? _devanagariRecognizer;
  final Set<OcrScript> _unavailableScripts = {};

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<bool> isScriptAvailable(OcrScript script) async {
    if (!_isMobilePlatform) return false;
    if (script == OcrScript.mixed) {
      return !_unavailableScripts.contains(OcrScript.latin);
    }
    return !_unavailableScripts.contains(script);
  }

  TextRecognizer _recognizerFor(OcrScript script) {
    if (script == OcrScript.devanagari) {
      return _devanagariRecognizer ??= TextRecognizer(
        script: TextRecognitionScript.devanagiri,
      );
    }
    return _latinRecognizer ??= TextRecognizer(
      script: TextRecognitionScript.latin,
    );
  }

  @override
  Future<OcrRecognitionResult> recognizeImage({
    required String imagePath,
    required List<OcrScript> scripts,
    int rotationDegrees = 0,
    CareCancellationToken? cancellationToken,
  }) async {
    if (!_isMobilePlatform) {
      return OcrRecognitionResult(
        status: AnalysisStatus.modelUnavailable,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(
          provenanceNote: 'ML Kit Text Recognition requires Android or iOS',
        ),
        sourceOrientationDegrees: rotationDegrees,
        unavailableScripts: scripts,
      );
    }

    final inputImage = InputImage.fromFilePath(imagePath);
    final allLines = <OcrTextLine>[];
    final allBlocks = <OcrTextBlock>[];
    final used = <OcrScript>[];
    final unavailable = <OcrScript>[];
    final confidences = <double>[];

    for (final script in scripts) {
      if (script == OcrScript.mixed) continue;
      if (cancellationToken?.isCancelled == true) {
        return const OcrRecognitionResult(
          status: AnalysisStatus.cancelled,
          fullText: '',
          blocks: [],
          lines: [],
          scriptsUsed: [],
          documentTypeHint: DocumentTypeHint.unknown,
          source: CandidateSource.mlKitTextRecognition,
          confidence: ConfidenceBreakdown(),
        );
      }

      try {
        final recognized = await _recognizerFor(
          script,
        ).processImage(inputImage);
        used.add(script);
        for (final block in recognized.blocks) {
          final lines = <OcrTextLine>[];
          for (final line in block.lines) {
            if (line.confidence != null) {
              confidences.add(line.confidence!);
            }
            final converted = OcrTextLine(
              text: line.text,
              script: script,
              boundingBox: BoundingBox(
                left: line.boundingBox.left,
                top: line.boundingBox.top,
                right: line.boundingBox.right,
                bottom: line.boundingBox.bottom,
                rotationDegrees: rotationDegrees,
              ),
              // Preserve null on iOS where ML Kit does not report line confidence.
              nativeConfidence: line.confidence,
              recognizedLanguages: line.recognizedLanguages,
            );
            lines.add(converted);
            allLines.add(converted);
          }
          allBlocks.add(
            OcrTextBlock(
              text: block.text,
              lines: lines,
              script: script,
              boundingBox: BoundingBox(
                left: block.boundingBox.left,
                top: block.boundingBox.top,
                right: block.boundingBox.right,
                bottom: block.boundingBox.bottom,
                rotationDegrees: rotationDegrees,
              ),
            ),
          );
        }
      } on MissingPluginException {
        _unavailableScripts.add(script);
        unavailable.add(script);
      } on PlatformException catch (e) {
        final msg = (e.message ?? e.code).toLowerCase();
        if (msg.contains('devanagari') ||
            msg.contains('model') ||
            msg.contains('unavailable')) {
          _unavailableScripts.add(script);
          unavailable.add(script);
        } else {
          return OcrRecognitionResult(
            status: AnalysisStatus.error,
            fullText: '',
            blocks: const [],
            lines: const [],
            scriptsUsed: used,
            documentTypeHint: DocumentTypeHint.unknown,
            source: CandidateSource.mlKitTextRecognition,
            confidence: const ConfidenceBreakdown(),
            sourceOrientationDegrees: rotationDegrees,
            unavailableScripts: unavailable,
            errorMessage: e.message ?? e.code,
          );
        }
      }
    }

    if (used.isEmpty && unavailable.isNotEmpty) {
      return OcrRecognitionResult(
        status: AnalysisStatus.modelUnavailable,
        fullText: '',
        blocks: const [],
        lines: const [],
        scriptsUsed: const [],
        documentTypeHint: DocumentTypeHint.unknown,
        source: CandidateSource.mlKitTextRecognition,
        confidence: const ConfidenceBreakdown(),
        sourceOrientationDegrees: rotationDegrees,
        unavailableScripts: unavailable,
        errorMessage: 'Requested OCR script models are not bundled.',
      );
    }

    final meanNativeConfidence = confidences.isEmpty
        ? null
        : confidences.reduce((a, b) => a + b) / confidences.length;

    return OcrRecognitionResult(
      status: unavailable.isNotEmpty
          ? AnalysisStatus.partialResult
          : AnalysisStatus.success,
      fullText: allLines.map((l) => l.text).join('\n'),
      blocks: allBlocks,
      lines: allLines,
      scriptsUsed: used,
      documentTypeHint: DocumentTypeHint.unknown,
      source: CandidateSource.mlKitTextRecognition,
      confidence: ConfidenceBreakdown(
        nativeModelConfidence: meanNativeConfidence,
        provenanceNote: meanNativeConfidence == null
            ? 'Native SDK did not supply line confidence (expected on iOS)'
            : 'Mean Android ML Kit line confidence',
      ),
      sourceOrientationDegrees: rotationDegrees,
      unavailableScripts: unavailable,
    );
  }

  @override
  Future<void> dispose() async {
    final latin = _latinRecognizer;
    final dev = _devanagariRecognizer;
    _latinRecognizer = null;
    _devanagariRecognizer = null;
    if (latin != null) {
      try {
        await latin.close();
      } catch (_) {}
    }
    if (dev != null) {
      try {
        await dev.close();
      } catch (_) {}
    }
  }
}
