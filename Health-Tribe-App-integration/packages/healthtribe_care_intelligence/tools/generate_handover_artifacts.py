#!/usr/bin/env python3
"""
Generates deterministic CSV registries for HealthTribe_Care_Intelligence_V1.2 handover:
- MLKIT_CAPABILITY_MATRIX.csv
- INTENT_AND_ENTITY_REGISTRY.csv
- SCENARIO_TRACEABILITY.csv
- DEPENDENCY_CLOSURE_MATRIX.csv
"""
import csv
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
HANDOVER = ROOT.parent / "Handover" / "HealthTribe_Care_Intelligence_V1.2"
HANDOVER.mkdir(parents=True, exist_ok=True)


def write_mlkit_capability_matrix():
    rows = [
        ["Capability", "Package / Module", "Version", "Android Support", "iOS Support", "Offline After First Use", "Confidence Reported", "Current Verification Status", "Notes"],
        ["Shared ML Runtime", "SharedMlService + AuthoritativeSessionManager", "1.1.0", "Pure Dart + Android ML Kit adapters", "Pure Dart + iOS ML Kit adapters", "Yes (for pure-Dart + bundled models)", "Separates native vs deterministic", "Implemented & Hardened-Test Verified", "Owns single lazy runtime, true in-flight native slot pool, deferred temp cleanup, recognition-only TTL cache"],
        ["Image Preprocessing Guard", "SharedImagePreprocessor (pure Dart)", "1.1.0", "Pure Dart", "Pure Dart", "Yes", "Pixel & header metrics", "Implemented & Unit/Bomb-Test Verified", "Pre-decode SOF/IHDR/VP8/BMP/GIF header inspection + 8192px / 24 MP decompression-bomb rejection; single isolate decode"],
        ["Language Identification", "google_mlkit_language_id + CareLanguageDetector", "^0.11.1", "com.google.mlkit:language-id:17.0.6 (minSdk 21)", "GoogleMLKit/LanguageID (~> 6.0.0)", "Yes (bundled)", "ML Kit: double; Deterministic: double", "Implemented & Mock/Unit/Challenge Verified; iOS pods installed; Device test pending", "0.12.0+ conflicts with iOS GoogleMLKit ~> 6.0.0; hybrid Hinglish/Devanagari layer handles code-mixed utterances"],
        ["Text Recognition (Latin)", "google_mlkit_text_recognition + OcrCoordinator", "^0.13.1", "com.google.mlkit:text-recognition:16.0.1", "GoogleMLKit/TextRecognition (~> 6.0.0)", "Yes (bundled)", "Android line: double; iOS: null (not fabricated)", "Implemented & Mock/Concurrency Verified; iOS pods installed; Device test pending", "Bounded max 1600px temp image copy; path/PII redaction on native errors; never alters original file"],
        ["Text Recognition (Devanagari)", "google_mlkit_text_recognition + OcrCoordinator", "^0.13.1", "com.google.mlkit:text-recognition-devanagari:16.0.1 (host build.gradle.kts)", "GoogleMLKit/TextRecognitionDevanagari (~> 6.0.0) in host Podfile", "Yes (once bundled)", "Android line: double; iOS: null", "Implemented & Mock Verified; Podfile verified; Device test pending", "Gracefully surfaces PARTIAL_RESULT or MODEL_UNAVAILABLE; never masks failures as SUCCESS"],
        ["Barcode Scanning", "google_mlkit_barcode_scanning + BarcodeSafetyValidator", "^0.12.1", "com.google.mlkit:barcode-scanning:17.3.0", "GoogleMLKit/BarcodeScanning (~> 6.0.0)", "Yes (bundled)", "null (native SDK omits score)", "Implemented & Mock Verified; Podfile verified; Device test pending", "GS1 check-digit validation; blocks upi:// QR & untrusted URLs"],
        ["PDF Text Inspection", "PdfTextInspector (pure Dart)", "1.1.0", "Pure Dart (all platforms)", "Pure Dart (all platforms)", "Yes", "Deterministic score", "Implemented & Unit Verified", "Distinguishes text PDFs vs scanned PDFs; bounded 10 MiB / 10 pages"],
        ["Domain & Generic Entity Extraction", "DomainEntityExtractor + StandardGenericEntityExtractor", "1.1.0", "Pure Dart (all platforms)", "Pure Dart (all platforms)", "Yes", "Deterministic score", "Implemented & Entity-Eval Verified (TP=37, FP=0, FN=0)", "23 entity types; integer minor units; ambiguous date detection; excludes CVV/OTP/PIN/PAN"],
        ["Image Quality Assistance", "ImageQualityAnalyzer (pure Dart)", "1.1.0", "Pure Dart (all platforms)", "Pure Dart (all platforms)", "Yes", "Pixel metrics (sharpness/lum/glare)", "Implemented & 100/100 Image Fixture Verified", "Reuses single decoded frame (analyzeDecoded); strictly advisory; never blocks submission or P0 safety"],
        ["Speech-to-Text Contract", "SpeechToTextAdapter (interface only)", "1.1.0", "Interface only (host speech_to_text 7.4.0)", "Interface only", "N/A", "Optional adapter-provided", "Contract Defined; Implementation Deferred", "Prepared for future voice/nutrition/care consumers; zero speech engine bundled in V1.1"],
        ["Entity Extraction (ML Kit)", "google_mlkit_entity_extraction", "0.13.1 (Evaluated, Excluded)", "16.0.0-beta5", "GoogleMLKit/EntityExtraction (~> 6.0.0)", "No (remote model download)", "N/A", "Deferred / Excluded", "Excluded due to beta status, 15-30 MB download footprint, and weak fit vs Health Tribe parsers"],
        ["Smart Reply / Translation", "google_mlkit_smart_reply / translation", "Evaluated", "N/A", "N/A", "No", "N/A", "Deferred Capability", "Explicitly deferred; customer raw_text must remain untranslated"],
    ]
    with open(HANDOVER / "MLKIT_CAPABILITY_MATRIX.csv", "w", newline="") as f:
        csv.writer(f).writerows(rows)


def write_intent_and_entity_registry():
    taxonomy_text = (ROOT / "lib" / "src" / "intent" / "intent_taxonomy.dart").read_text()
    pattern = re.compile(
        r"IntentRuleDefinition\(\s*intentId:\s*'([^']+)',\s*ruleCode:\s*'([^']+)',\s*"
        r"domainCategory:\s*SupportDomainCategory\.(\w+),\s*suggestedCategoryCode:\s*'([^']+)',\s*"
        r"categoryDisplayName:\s*'([^']+)',\s*defaultPriority:\s*'([^']+)',\s*"
        r"allowedHandler:\s*'([^']+)',\s*requiresConfirmation:\s*(true|false)(?:,\s*safetyCritical:\s*(true|false))?",
        re.MULTILINE,
    )
    rows = [["Kind", "ID / Wire Type", "Rule Code", "Backend DomainCategory", "Backend Category Code", "Default Priority", "Allowlisted Handler", "Requires Confirmation", "Safety Critical", "Notes"]]
    for m in pattern.finditer(taxonomy_text):
        intent_id, rule_code, domain, cat_code, disp, prio, handler, req_conf, safety = m.groups()
        rows.append([
            "INTENT",
            intent_id,
            rule_code,
            domain.upper(),
            cat_code,
            prio,
            handler,
            req_conf,
            safety or "false",
            disp,
        ])

    entities_text = (ROOT / "lib" / "src" / "models" / "entity_models.dart").read_text()
    for em in re.finditer(r"(\w+)\('([A-Z0-9_]+)'\)", entities_text):
        dart_name, wire = em.groups()
        sensitive = wire in ("UPI_TRANSACTION_ID", "UTR_REFERENCE", "RRN_REFERENCE")
        rows.append([
            "ENTITY",
            wire,
            f"PARSER_{wire}",
            "CUSTOMER_CARE",
            "CANDIDATE_ENTITY",
            "N/A",
            "context_or_metadata_candidate",
            "true",
            "false",
            f"Dart enum CareEntityType.{dart_name}; sensitive_redacted={sensitive}",
        ])

    with open(HANDOVER / "INTENT_AND_ENTITY_REGISTRY.csv", "w", newline="") as f:
        csv.writer(f).writerows(rows)


def write_scenario_traceability():
    rows = [["Scenario ID", "Fixture File", "Language", "Expected Intent / Focus", "Safety Behaviour", "Ambiguity / Fallback", "Authorization Outcome", "Verification Test"]]
    text_files = [
        ("english_messages.json", "test/multilingual/dataset_accuracy_evaluation_test.dart"),
        ("hindi_messages.json", "test/multilingual/dataset_accuracy_evaluation_test.dart"),
        ("hinglish_messages.json", "test/multilingual/dataset_accuracy_evaluation_test.dart"),
        ("ambiguous_negated_multi_messages.json", "test/multilingual/dataset_accuracy_evaluation_test.dart"),
        ("adversarial_privacy_cases.json", "test/multilingual/dataset_accuracy_evaluation_test.dart"),
    ]
    for fname, test_file in text_files:
        data = json.loads((ROOT / "fixtures" / "text" / fname).read_text())
        for item in data:
            rows.append([
                item["scenario_id"],
                f"fixtures/text/{fname}",
                item["expected_language_category"],
                item["expected_candidate_intent"],
                item["expected_safety_behaviour"],
                item["expected_ambiguity_or_fallback"],
                item["expected_authorization_outcome"],
                test_file,
            ])

    for item in json.loads((ROOT / "fixtures" / "text" / "v1_1_independent_challenge_set.json").read_text()):
        rows.append([
            item["scenario_id"],
            "fixtures/text/v1_1_independent_challenge_set.json",
            item["expected_language_category"],
            item["expected_candidate_intent"],
            "SAFETY_P0" if item["safety"] else "NORMAL",
            f"ambiguous={item['ambiguous']};negated={item['negated']}",
            "OWNED_OR_ORDERLESS",
            "test/multilingual/v1_1_detailed_accuracy_test.dart",
        ])

    for item in json.loads((ROOT / "fixtures" / "expected_results" / "v1_1_entity_eval_fixtures.json").read_text()):
        types = ";".join(e["type"] for e in item["expected"])
        rows.append([
            item["id"],
            "fixtures/expected_results/v1_1_entity_eval_fixtures.json",
            "en",
            types,
            "NORMAL",
            "ENTITY_EVAL",
            "CANDIDATE_ONLY",
            "test/multilingual/v1_1_detailed_accuracy_test.dart",
        ])

    for item in json.loads((ROOT / "fixtures" / "text" / "v1_2_heldout_challenge_set.json").read_text()):
        rows.append([
            item["scenario_id"],
            "fixtures/text/v1_2_heldout_challenge_set.json",
            item["expected_language_category"],
            item["expected_candidate_intent"],
            "SAFETY_P0" if item["safety"] else "NORMAL",
            f"category={item['category']}",
            "OWNED_OR_ORDERLESS",
            "test/multilingual/v1_2_heldout_and_entity_eval_test.dart",
        ])

    for item in json.loads((ROOT / "fixtures" / "expected_results" / "v1_2_entity_eval_fixtures.json").read_text()):
        types = ";".join(e["type"] for e in item["expected"]) or "NONE_TRAP"
        rows.append([
            item["id"],
            "fixtures/expected_results/v1_2_entity_eval_fixtures.json",
            "en",
            types,
            "NORMAL",
            "ENTITY_EVAL_V12",
            "CANDIDATE_ONLY",
            "test/multilingual/v1_2_heldout_and_entity_eval_test.dart",
        ])

    for item in json.loads((ROOT / "fixtures" / "expected_results" / "ocr_fixtures.json").read_text()):
        rows.append([
            item["scenario_id"],
            item["image_relative_path"],
            "en",
            item["document_type_hint"],
            item["expected_safety_behaviour"],
            item["quality_variant"],
            "OWNED_OR_ORDERLESS",
            "test/multilingual/dataset_accuracy_evaluation_test.dart",
        ])

    for item in json.loads((ROOT / "fixtures" / "expected_results" / "label_expiry_fixtures.json").read_text()):
        rows.append([
            item["scenario_id"],
            "fixtures/expected_results/label_expiry_fixtures.json",
            "en",
            "EXPIRY_BATCH_COMPLAINT",
            item["expected_safety_behaviour"],
            "AMBIGUOUS_DATE" if item["expected_ambiguous_date"] else "NONE",
            "OWNED_OR_ORDERLESS",
            "test/multilingual/dataset_accuracy_evaluation_test.dart",
        ])

    for item in json.loads((ROOT / "fixtures" / "expected_results" / "barcode_fixtures.json").read_text()):
        rows.append([
            item["scenario_id"],
            "fixtures/expected_results/barcode_fixtures.json",
            "und",
            item["expected_safety_classification"],
            "NORMAL",
            f"check_digit={item['expected_check_digit_valid']}",
            "UNTRUSTED_CANDIDATE",
            "test/multilingual/dataset_accuracy_evaluation_test.dart",
        ])

    with open(HANDOVER / "SCENARIO_TRACEABILITY.csv", "w", newline="") as f:
        csv.writer(f).writerows(rows)


def write_dependency_closure_matrix():
    rows = [
        ["Package", "Resolved Version (Package & Example)", "Host Version (Health-Tribe-App-integration)", "License / Source", "iOS Pod Resolved (example/ios/Podfile.lock)", "Compatibility Status"],
        ["flutter", "3.44.6 (sdk)", "3.44.6 (sdk)", "BSD-3-Clause", "Flutter.xcframework", "MATCH"],
        ["google_mlkit_commons", "0.8.1", "0.8.1", "MIT (pub.dev)", "google_mlkit_commons (0.8.1)", "EXACT_MATCH"],
        ["google_mlkit_language_id", "0.11.1", "New (proposed, isolated host verified)", "MIT (pub.dev)", "GoogleMLKit/LanguageID (6.0.0) / MLKitLanguageID (6.0.0)", "COMPATIBLE"],
        ["google_mlkit_text_recognition", "0.13.1", "New (proposed, isolated host verified)", "MIT (pub.dev)", "GoogleMLKit/TextRecognition (6.0.0) + TextRecognitionDevanagari (6.0.0)", "COMPATIBLE"],
        ["google_mlkit_barcode_scanning", "0.12.1", "New (proposed, isolated host verified)", "MIT (pub.dev)", "GoogleMLKit/BarcodeScanning (6.0.0) / MLKitBarcodeScanning (5.0.0)", "COMPATIBLE"],
        ["google_mlkit_pose_detection", "0.12.1 (example co-test)", "0.12.1 (preserved untouched)", "MIT (pub.dev)", "GoogleMLKit/PoseDetection (6.0.0)", "EXACT_MATCH"],
        ["google_mlkit_object_detection", "0.13.1 (example co-test)", "0.13.1 (preserved untouched)", "MIT (pub.dev)", "GoogleMLKit/ObjectDetection (6.0.0)", "EXACT_MATCH"],
        ["google_mlkit_image_labeling", "0.12.1 (example co-test)", "0.12.1 (preserved untouched)", "MIT (pub.dev)", "GoogleMLKit/ImageLabeling (6.0.0)", "EXACT_MATCH"],
        ["speech_to_text", "Host interface only", "7.4.0 (preserved)", "BSD-3-Clause (pub.dev)", "N/A (interface contract)", "INTERFACE_READY"],
        ["image", "4.13.1 (^4.3.0)", "4.8.0 (^4.3.0)", "Apache-2.0 (pub.dev)", "Pure Dart", "COMPATIBLE"],
        ["crypto", "3.0.8 (^3.0.3)", "3.0.7 (^3.0.3)", "BSD-3-Clause (pub.dev)", "Pure Dart", "COMPATIBLE"],
        ["path", "1.9.1", "1.9.1", "BSD-3-Clause (pub.dev)", "Pure Dart", "EXACT_MATCH"],
    ]
    with open(HANDOVER / "DEPENDENCY_CLOSURE_MATRIX.csv", "w", newline="") as f:
        csv.writer(f).writerows(rows)


if __name__ == "__main__":
    write_mlkit_capability_matrix()
    write_intent_and_entity_registry()
    write_scenario_traceability()
    write_dependency_closure_matrix()
    print("V1.2 CSV registries generated in", HANDOVER)
