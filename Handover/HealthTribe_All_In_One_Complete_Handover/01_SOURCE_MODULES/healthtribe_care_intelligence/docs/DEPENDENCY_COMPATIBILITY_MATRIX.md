# Dependency Compatibility Matrix

## 1. Host Locked Constraints (`Health-Tribe-App-integration/pubspec.lock` & `ios/Podfile.lock`)

| Dependency | Host Constraint / Lock | Native Constraint | Impact on Care Intelligence |
|---|---|---|---|
| Dart SDK | `^3.9.2` (installed `3.12.2`) | — | Package must target `>=3.9.2 <4.0.0` |
| Flutter SDK | `3.44.6` | — | Compatible with Flutter `>=3.24.0` |
| `google_mlkit_commons` | `0.8.1` (transitive lock) | `MLKitVision (~> 7.0)` / `MLKitCommon (~> 11.0)` | **Hard ceiling `<0.9.0`** unless host upgrades all 3 existing ML Kit plugins |
| `google_mlkit_pose_detection` | `0.12.1` | `GoogleMLKit/PoseDetection (~> 6.0.0)` | Requires `google_mlkit_commons: ^0.8.1` |
| `google_mlkit_object_detection` | `0.13.1` | `GoogleMLKit/ObjectDetection (~> 6.0.0)` | Requires `google_mlkit_commons: ^0.8.1` |
| `google_mlkit_image_labeling` | `0.12.1` (`^0.12.0`) | `GoogleMLKit/ImageLabeling (~> 6.0.0)` | Requires `google_mlkit_commons: ^0.8.1` |
| `flutter_riverpod` | `2.6.1` | — | Any optional Riverpod glue must stay on `^2.6.1` or remain framework-agnostic |
| `image` | `4.8.0` (`^4.3.0`) | Pure Dart | Reusable for pure-Dart image quality checks & bounding crops |
| `crypto` | `3.0.7` (`^3.0.3`) | Pure Dart | Reusable for SHA-256 input/duplicate detection |
| `path` | `1.9.1` | Pure Dart | Safe path normalization |

## 2. Candidate ML Kit Package Evaluation (Verified from pub.dev tarballs)

| Package | Latest on pub.dev | Selected Compatible Constraint | `google_mlkit_commons` | Android Native Artifact | iOS CocoaPods Spec | Verdict |
|---|---|---|---|---|---|---|
| `google_mlkit_text_recognition` | `1.0.3` (`commons ^1.0.3` — **CONFLICT**) | **`^0.13.1`** (`>=0.13.1 <0.14.0`) | `^0.8.1` | `com.google.mlkit:text-recognition:16.0.1` + `compileOnly text-recognition-devanagari:16.0.1` | `GoogleMLKit/TextRecognition (~> 6.0.0)` | **COMPATIBLE** (host must add Devanagari artifact/pod for Hindi OCR) |
| `google_mlkit_barcode_scanning` | `1.0.3` (`commons ^1.0.3` — **CONFLICT**) | **`^0.12.1`** (`>=0.12.1 <0.13.0`) | `^0.8.1` | `com.google.mlkit:barcode-scanning:17.3.0` | `GoogleMLKit/BarcodeScanning (~> 6.0.0)` | **COMPATIBLE** |
| `google_mlkit_language_id` | `1.0.3` | **`^0.11.1`** (`>=0.11.0 <0.12.0`) | None in `pubspec.yaml`; podspec references `google_mlkit_commons` | `com.google.mlkit:language-id:17.0.6` | `GoogleMLKit/LanguageID (~> 6.0.0)` | **COMPATIBLE** (`0.12.0+` jumps to `~> 7.0.0` Podspec — **AVOID**) |
| `google_mlkit_entity_extraction` | `1.0.3` | `0.13.1` (evaluated, **NOT INCLUDED**) | `^0.8.1` | `com.google.mlkit:entity-extraction:16.0.0-beta5` | `GoogleMLKit/EntityExtraction (~> 6.0.0)` | **EXCLUDED** (beta SDK, ~15–30 MB per-language remote model download, weak fit for Health Tribe IDs/Indian formats) |
| `google_ml_kit` (umbrella) | `0.21.0` | **NOT USED** | Pulls all unused ML Kit plugins | Large APK bloat | Large IPA bloat | **EXCLUDED** per requirement |

## 3. PDF Extraction Compatibility Notes

- Google ML Kit Text Recognition (`InputImage`) accepts bitmap/image files or byte buffers (`NV21`, `YV12`, `YUV_420_888`, `BGRA8888`) — it **does not** accept PDF files directly.
- Adding a heavy native PDFium renderer (`pdf_render`, `printing`, `pdfx`) is not present in `Health-Tribe-App-integration/pubspec.lock`.
- **V1.0 Design Decision:** Implement an injected `DocumentTextExtractor` interface plus a zero-dependency pure-Dart bounded text-PDF parser (`PdfTextInspector`) that distinguishes:
  1. Text-based PDFs (extracts uncompressed ASCII/UTF-16 literal text streams & `TJ`/`Tj` text operators within bounded file size <= 10 MiB and page count <= 10),
  2. Compressed (`FlateDecode`) or scanned/image-only PDFs (gracefully returns `PARTIAL_RESULT` / `UNSUPPORTED_INPUT` with advisory guidance unless a host-injected `PdfPageRenderer` converts pages to bounded PNG bitmaps for ML Kit OCR).

## 4. Required Host Configuration Deltas (Proposed Only — Not Applied)

1. **`Health-Tribe-App-integration/pubspec.yaml`:**
   - Add `healthtribe_care_intelligence: { path: packages/healthtribe_care_intelligence }` (or sibling path).
   - No conflicting upgrades to `google_mlkit_pose_detection`, `google_mlkit_object_detection`, or `google_mlkit_image_labeling` required.
2. **`Health-Tribe-App-integration/android/app/build.gradle.kts`:**
   - Add `implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")` to enable on-device Devanagari OCR alongside Latin.
3. **`Health-Tribe-App-integration/android/app/proguard-rules.pro`:**
   - Add keep rules for `com.google.mlkit.**` and `com.google.android.gms.internal.mlkit_**` for minified release builds (`isMinifyEnabled = true`).
4. **`Health-Tribe-App-integration/ios/Podfile`:**
   - Add `pod 'GoogleMLKit/TextRecognitionDevanagari', '~> 6.0.0'` inside `target 'Runner'` to compile `#if __has_include(<MLKitTextRecognitionDevanagari/MLKitTextRecognitionDevanagari.h>)` in `GoogleMlKitTextRecognitionPlugin.m`.
