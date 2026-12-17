import 'dart:convert';
import 'dart:io';

import '../contracts/adapter_contracts.dart';
import '../models/analysis_status.dart';
import '../models/confidence.dart';

/// Bounded, pure-Dart PDF text inspector.
///
/// ML Kit does NOT accept PDF files directly. This inspector safely checks
/// PDF headers, page count, and extracts readable text from uncompressed or
/// FlateDecode text streams within strict size/page limits, distinguishing
/// text-based PDFs from scanned image-only PDFs.
class PdfTextInspector implements PdfTextExtractorAdapter {
  const PdfTextInspector({
    this.maxBytes = 10485760,
    this.maxDecompressedStreamBytes = 1048576,
  });

  final int maxBytes;
  final int maxDecompressedStreamBytes;

  @override
  Future<PdfExtractionResult> extractText(
    List<int> pdfBytes, {
    required int maxPages,
    CareCancellationToken? cancellationToken,
  }) async {
    if (cancellationToken?.isCancelled == true) {
      return const PdfExtractionResult(
        status: AnalysisStatus.cancelled,
        isScannedPdf: false,
        pageCount: 0,
        extractedText: '',
      );
    }

    if (pdfBytes.length < 8 || pdfBytes.length > maxBytes) {
      return PdfExtractionResult(
        status: AnalysisStatus.unsupportedInput,
        isScannedPdf: false,
        pageCount: 0,
        extractedText: '',
        errorMessage: pdfBytes.length > maxBytes
            ? 'PDF exceeds maximum allowed size of ${maxBytes ~/ (1024 * 1024)} MiB.'
            : 'Invalid or empty PDF payload.',
      );
    }

    final header = latin1.decode(pdfBytes.take(8).toList(), allowInvalid: true);
    if (!header.startsWith('%PDF-')) {
      return const PdfExtractionResult(
        status: AnalysisStatus.unsupportedInput,
        isScannedPdf: false,
        pageCount: 0,
        extractedText: '',
        errorMessage: 'Input does not have a valid %PDF- signature.',
      );
    }

    final rawLatin = latin1.decode(pdfBytes, allowInvalid: true);
    final pageCount = RegExp(
      r'/Type\s*/Page\b(?!s)',
    ).allMatches(rawLatin).length;
    final effectivePages = pageCount == 0 ? 1 : pageCount;

    if (effectivePages > maxPages) {
      return PdfExtractionResult(
        status: AnalysisStatus.unsupportedInput,
        isScannedPdf: false,
        pageCount: effectivePages,
        extractedText: '',
        errorMessage:
            'PDF page count ($effectivePages) exceeds limit ($maxPages).',
      );
    }

    final textFragments = <String>[];

    // 1. Extract literal text operators from direct PDF content streams.
    _collectPdfTextOperators(rawLatin, textFragments);

    // 2. Extract and safely inflate FlateDecode streams within memory bounds.
    final streamMatches = RegExp(
      r'<<(.*?)>>\s*stream\r?\n',
      dotAll: true,
    ).allMatches(rawLatin);

    for (final m in streamMatches) {
      if (cancellationToken?.isCancelled == true) {
        return PdfExtractionResult(
          status: AnalysisStatus.cancelled,
          isScannedPdf: false,
          pageCount: effectivePages,
          extractedText: '',
        );
      }
      final dict = m.group(1) ?? '';
      if (!dict.contains('/FlateDecode')) continue;
      final start = m.end;
      final endIdx = rawLatin.indexOf('endstream', start);
      if (endIdx <= start) continue;
      var end = endIdx;
      while (end > start &&
          (rawLatin.codeUnitAt(end - 1) == 10 ||
              rawLatin.codeUnitAt(end - 1) == 13)) {
        end--;
      }
      if (end - start > maxBytes) continue;
      final compressedSlice = pdfBytes.sublist(start, end);
      try {
        final inflated = zlib.decode(compressedSlice);
        if (inflated.length <= maxDecompressedStreamBytes) {
          final decoded = latin1.decode(inflated, allowInvalid: true);
          _collectPdfTextOperators(decoded, textFragments);
        }
      } catch (_) {
        // Ignore corrupt/non-zlib streams gracefully.
      }
    }

    final extracted = textFragments
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final hasImageXObjects =
        rawLatin.contains('/Subtype /Image') ||
        rawLatin.contains('/Subtype/Image');

    if (extracted.isEmpty) {
      return PdfExtractionResult(
        status: AnalysisStatus.partialResult,
        isScannedPdf: hasImageXObjects || true,
        pageCount: effectivePages,
        extractedText: '',
        errorMessage:
            'PDF appears to be scanned or contains no readable text stream.',
      );
    }

    return PdfExtractionResult(
      status: AnalysisStatus.success,
      isScannedPdf: false,
      pageCount: effectivePages,
      extractedText: extracted,
    );
  }

  static void _collectPdfTextOperators(String source, List<String> out) {
    // Match `(text) Tj` and `[(text1) -12 (text2)] TJ`.
    final tjSingle = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj');
    for (final m in tjSingle.allMatches(source)) {
      final clean = _unescapePdfLiteral(m.group(1)!);
      if (clean.isNotEmpty) out.add(clean);
    }

    final tjArray = RegExp(r'\[([^\]]+)\]\s*TJ');
    for (final m in tjArray.allMatches(source)) {
      final inner = m.group(1)!;
      final parts = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)').allMatches(inner);
      final buf = StringBuffer();
      for (final p in parts) {
        buf.write(_unescapePdfLiteral(p.group(1)!));
      }
      final joined = buf.toString().trim();
      if (joined.isNotEmpty) out.add(joined);
    }
  }

  static String _unescapePdfLiteral(String s) {
    return s
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', ' ')
        .replaceAll(r'\t', ' ')
        .replaceAll(r'\(', '(')
        .replaceAll(r'\)', ')')
        .replaceAll(r'\\', '\\')
        .trim();
  }
}
