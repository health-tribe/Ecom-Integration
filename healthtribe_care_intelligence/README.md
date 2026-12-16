# Health Tribe On-Device Customer Care Intelligence Module (`healthtribe_care_intelligence`) V1.0

An independent, privacy-preserving, on-device Flutter intelligence package for Health Tribe Customer Care combining compatible Google ML Kit plugins, deterministic multilingual NLP (English, Hindi Devanagari, Romanized Hindi, Hinglish), context-anchored domain entity extraction, barcode safety validation, and lightweight image-quality assistance.

## Key Design Guarantees

- **Zero Backend Authority Override:** The existing Customer Support backend (`customer_support/`) remains the single authoritative source of truth for intents, category trees, ownership, and consequential actions.
- **Zero Auto-Submission / Zero Consequential Actions:** Never sends customer messages, executes refunds, cancels orders, adjusts wallets, or creates complaints automatically.
- **Strict Host Compatibility:** Pinned to `google_mlkit_commons: ^0.8.1`, `google_mlkit_language_id: ^0.11.1`, `google_mlkit_text_recognition: ^0.13.1`, and `google_mlkit_barcode_scanning: ^0.12.1` to avoid conflicts with `Health-Tribe-App-integration`'s locked `google_mlkit_pose_detection: 0.12.1`, `google_mlkit_object_detection: 0.13.1`, and `google_mlkit_image_labeling: 0.12.1`.
- **Production-Safe Rollout:** `CareIntelligenceFeatureFlags.masterEnabled` defaults to `false` (`CareIntelligenceFeatureFlags.productionDisabled`). All ML Kit models initialize lazily.
- **Privacy & Session-Epoch Isolation:** All jobs bind to `(accountId, sessionEpoch)`, purge duplicate caches and temporary resized copies on logout/account switch, and never extract or log CVV, OTP, UPI PIN, passwords, card PANs, or full OCR transcripts.

## Architecture

```text
lib/
  healthtribe_care_intelligence.dart
  src/
    configuration/     # Independent feature flags & memory/timeout bounds
    contracts/         # Abstract adapter interfaces for DI & testing
    models/            # Typed requests, results, confidence separation, statuses
    language/          # Phase ML-A: Unicode/Hinglish normalizer & language detector
    intent/            # Phase ML-B: Deterministic EN/HI/Hinglish intent & category engine
    ocr/               # Phase ML-C: Mixed-script OCR coordinator & bounded PDF text inspector
    entities/          # Phase ML-D: Context-anchored entity extraction & Indian dates/paise
    barcode/           # Phase ML-E: GS1 check digits & UPI/URL QR safety guard
    image_quality/     # Phase ML-F: Non-blocking blur/brightness/glare/resolution checks
    context/           # Phase ML-G: 5-tier context priority & foreign-account rejection
    safety/            # Deterministic P0 safety escalation detector
    privacy/           # SensitiveDataGuard & TempArtifactManager
    telemetry/         # Privacy-safe operational telemetry sink
    adapters/
      mlkit/           # Lazy native Google ML Kit adapters
      deterministic/   # Fake/deterministic adapters for tests
      fallback/        # Unavailable safe fallback adapters
    orchestration/     # Central CareIntelligenceCoordinator
    presentation/      # CareIntelligenceController & inline suggestion widgets
```

## Quick Verification

```bash
flutter pub get
flutter analyze
flutter test
```
