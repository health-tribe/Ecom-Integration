import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

import '../../barcode/barcode_analyzer.dart';
import '../../contracts/adapter_contracts.dart';
import '../../models/analysis_status.dart';
import '../../models/barcode_models.dart';
import '../../models/confidence.dart';

/// Lazy, platform-guarded adapter for `google_mlkit_barcode_scanning` (`^0.12.1`).
class MlKitBarcodeScannerAdapter implements BarcodeScannerAdapter {
  MlKitBarcodeScannerAdapter({
    this.formats = const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upca,
      BarcodeFormat.upce,
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.qrCode,
      BarcodeFormat.dataMatrix,
      BarcodeFormat.itf,
      BarcodeFormat.pdf417,
      BarcodeFormat.aztec,
    ],
  });

  final List<BarcodeFormat> formats;
  BarcodeScanner? _scanner;
  bool _unavailable = false;

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  Future<bool> isAvailable() async => _isMobilePlatform && !_unavailable;

  BarcodeScanner _getOrCreate() =>
      _scanner ??= BarcodeScanner(formats: formats);

  @override
  Future<BarcodeAnalysisResult> scanImagePath(
    String imagePath, {
    CareCancellationToken? cancellationToken,
  }) async {
    if (!_isMobilePlatform || _unavailable) {
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.modelUnavailable,
        barcodes: [],
        errorMessage:
            'ML Kit Barcode Scanning is supported only on Android/iOS.',
      );
    }
    if (cancellationToken?.isCancelled == true) {
      return const BarcodeAnalysisResult(
        status: AnalysisStatus.cancelled,
        barcodes: [],
      );
    }

    try {
      final inputImage = InputImage.fromFilePath(imagePath);
      final rawBarcodes = await _getOrCreate().processImage(inputImage);
      if (cancellationToken?.isCancelled == true) {
        return const BarcodeAnalysisResult(
          status: AnalysisStatus.cancelled,
          barcodes: [],
        );
      }

      final evaluated = <CandidateBarcode>[];
      for (final b in rawBarcodes) {
        final raw = b.rawValue ?? b.displayValue ?? '';
        if (raw.trim().isEmpty) continue;
        evaluated.add(
          BarcodeSafetyValidator.evaluate(
            rawValue: raw,
            format: _mapFormat(b.format),
            boundingBox: BoundingBox(
              left: b.boundingBox.left,
              top: b.boundingBox.top,
              right: b.boundingBox.right,
              bottom: b.boundingBox.bottom,
            ),
            // ML Kit Barcode Scanning does not emit a numeric confidence score.
            nativeConfidence: null,
          ),
        );
      }

      return BarcodeAnalysisResult(
        status: evaluated.isEmpty
            ? AnalysisStatus.lowConfidence
            : AnalysisStatus.success,
        barcodes: evaluated,
      );
    } on MissingPluginException catch (e) {
      _unavailable = true;
      return BarcodeAnalysisResult(
        status: AnalysisStatus.modelUnavailable,
        barcodes: const [],
        errorMessage: e.message,
      );
    } on PlatformException catch (e) {
      return BarcodeAnalysisResult(
        status: AnalysisStatus.error,
        barcodes: const [],
        errorMessage: e.message ?? e.code,
      );
    } catch (e) {
      return BarcodeAnalysisResult(
        status: AnalysisStatus.error,
        barcodes: const [],
        errorMessage: e.toString(),
      );
    }
  }

  static CareBarcodeFormat _mapFormat(BarcodeFormat f) {
    return switch (f) {
      BarcodeFormat.ean13 => CareBarcodeFormat.ean13,
      BarcodeFormat.ean8 => CareBarcodeFormat.ean8,
      BarcodeFormat.upca => CareBarcodeFormat.upcA,
      BarcodeFormat.upce => CareBarcodeFormat.upcE,
      BarcodeFormat.code128 => CareBarcodeFormat.code128,
      BarcodeFormat.code39 => CareBarcodeFormat.code39,
      BarcodeFormat.qrCode => CareBarcodeFormat.qrCode,
      BarcodeFormat.dataMatrix => CareBarcodeFormat.dataMatrix,
      BarcodeFormat.itf => CareBarcodeFormat.itf,
      BarcodeFormat.pdf417 => CareBarcodeFormat.pdf417,
      BarcodeFormat.aztec => CareBarcodeFormat.aztec,
      _ => CareBarcodeFormat.other,
    };
  }

  @override
  Future<void> dispose() async {
    final instance = _scanner;
    _scanner = null;
    if (instance != null) {
      try {
        await instance.close();
      } catch (_) {}
    }
  }
}
