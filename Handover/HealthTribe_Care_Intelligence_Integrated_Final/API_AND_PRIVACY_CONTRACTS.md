# API & Privacy Contracts — Customer Care Intelligence Integration

## 1. Strict Minimal Outbound `ml_kit_candidates` Contract
Aligned with `customer_support/domain/phase4c/service.py` (`_sanitize_ml_kit_candidates`), `CareIntelligenceResult.toBackendCandidatePayload()` emits **exclusively**:

```json
{
  "detected_language": "hinglish",
  "candidate_tokens": [
    "HT-900123"
  ]
}
```

### Enforced Restrictions
- **Allowed keys ONLY:** `detected_language`, `candidate_tokens` (`candidate_tokens` capped at `12` entries, max `80` characters each).
- **Explicit Confirmation Required:** `CareIntelligenceController.buildMinimalBackendCandidatePayload()` returns `null` when zero entities/categories/contexts are explicitly confirmed by the customer (even if OCR or barcode scanning extracted values locally).
- **Zero Forbidden Leakage:** Raw QR/UPI URIs (`upi://pay?...`), external phishing/tracking URLs, raw barcode objects, complete OCR transcripts, secrets (`OTP`, `CVV`, `UPI PIN`, passwords, PAN/card numbers, bank accounts), internal diagnostics (`ocr_summary`, `barcodes`, `image_quality`, `intents`, `safety_hint`, `job_id`, `status`, `degraded_capabilities`) are strictly excluded and verified across both Dart unit/host HTTP tests (`test/customer_support_care_ml_integration_test.dart`, `test/security/v1_2_controller_shared_runtime_test.dart`) and live FastAPI HTTP tests (`qa_tools/local_support_ref_server.py`).

---

## 2. Clause-Aware Safety Alignment (Flutter + Proposed Backend Patch)
- **Flutter Detector (`healthtribe_care_intelligence/lib/src/safety/safety_escalation_detector.dart`):**
  - Splits customer/OCR text by punctuation and discourse conjunctions (`but`, `however`, `yet`, `though`, `now`, `later`, `lekin`, `par`, `magar`, etc.) and evaluates symptom-specific negation strictly inside the local clause window.
  - Negating an earlier clause (e.g., `"I had no allergic reaction earlier, but now my baby got hives and vomiting after drinking this shake"`) never suppresses a genuine subsequent P0 adverse event or contamination/tampering signal.
  - P0 safety routing in Flutter (`CareController.openSafety()`, manual safety category selection, and evidence-optional `submitTicket()`) operates completely independently of ML feature flags (`CareIntelligenceFeatureFlags.productionDisabled`).
- **Proposed Backend Patch (Preserving Frozen `customer_support/`):**
  - Delivered at `healthtribe_care_intelligence/integration/proposed_backend_patches/01_backend_safety_taxonomy.patch` targeting `customer_support/domain/phase4c_models.py` (`_clause_negated_signal`, `has_deterministic_safety_signal`, `_normalize_safety_text`, pediatric/caregiver/post-consumption & plural symptom lexicon).
  - Verified via executable regression suite `healthtribe_care_intelligence/integration/proposed_backend_patches/test_backend_safety_regression.py` (**`10 passed in 0.15s`** against patched `phase4c_models` + live `ChatService` P0 escalation + `_sanitize_ml_kit_candidates`).
