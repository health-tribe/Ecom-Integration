import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';

/// Native ML Kit integration test suite intended for Android & iOS physical
/// devices or emulators/simulators with native platform channels active.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const scope = CareSessionScope(
    accountId: 'native-device-test-1',
    sessionEpoch: 1,
    preferredLocale: 'en-IN',
  );

  testWidgets('Native ML Kit Language ID, OCR, and Barcode offline lifecycle', (
    tester,
  ) async {
    final coord = CareIntelligenceCoordinator(
      config: const CareIntelligenceConfig(
        flags: CareIntelligenceFeatureFlags.allEnabled,
      ),
      languageAdapter: MlKitLanguageIdAdapter(),
      ocrAdapter: MlKitTextRecognitionAdapter(),
      barcodeAdapter: MlKitBarcodeScannerAdapter(),
    );
    await coord.setAuthenticatedSession(scope);

    // 1. Language ID (English & Romanized Hindi)
    final en = await coord.identifyLanguage(
      'Where is my order HT10248?',
      scope: scope,
    );
    expect(en.primaryCategory, CareLanguageCategory.english);

    final hiRom = await coord.identifyLanguage(
      'Mera order kahan hai?',
      scope: scope,
    );
    expect(
      hiRom.primaryCategory,
      anyOf(CareLanguageCategory.hinglish, CareLanguageCategory.romanizedHindi),
    );

    // 2. Native OCR + Barcode on a blank/simple PNG (verifies plugin channel
    // availability, error-free invocation, and clean disposal without crashes).
    final tmpDir = await Directory.systemTemp.createTemp('ht_native_mlkit_');
    final imgFile = File('${tmpDir.path}/sample_blank.png');
    final image = img.Image(width: 640, height: 400);
    img.fill(image, color: img.ColorRgb8(245, 245, 245));
    await imgFile.writeAsBytes(Uint8List.fromList(img.encodePng(image)));

    final imgRes = await coord.analyzeImage(
      CareImageAnalysisRequest(scope: scope, filePath: imgFile.path),
    );
    expect(
      imgRes.status,
      anyOf(
        AnalysisStatus.success,
        AnalysisStatus.partialResult,
        AnalysisStatus.lowConfidence,
      ),
    );

    await tmpDir.delete(recursive: true);
    await coord.dispose();
  });
}
