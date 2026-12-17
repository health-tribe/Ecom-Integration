# Shared ML & Care Intelligence Architecture (`healthtribe_care_intelligence`)

## 1. Zero Duplication Across Shared Native MLKit & Feature Packages
`healthtribe_care_intelligence` provides a single coordinator-owned, privacy-safe on-device preprocessing layer (`SharedMlService` + `CareIntelligenceCoordinator`), reusing existing Google ML Kit packages (`language_id`, `text_recognition`, `barcode_scanning`, keeping `pose_detection`, `object_detection`, and `image_labeling` isolated):
- **Kill Switch Default:** `CareIntelligenceFeatureFlags.masterEnabled == false` at launch; renders zero ML UI/CTAs when disabled while preserving manual `F01`–`F27` support, manual `P0` safety reporting, and backend chat.
- **Session & Revision Isolation:** Every `analyzeText` and `analyzeImage` call binds to `(accountId, sessionEpoch, screenTag, chatSessionId, messageRevision, activeAttachmentId)`; changing draft text, replacing attachments, logging out, or switching accounts invalidates stale results (`selectIntentCta` returns `null`) and purges temp caches (`TempArtifactManager`).

## 2. Outbound `ml_kit_candidates` Privacy Contract (`ML-05`)
Outbound JSON under `POST /api/v1/support/customer/chat/sessions/{id}/messages`:
```json
{
  "detected_language": "hinglish",
  "candidate_tokens": ["HT-900123"]
}
```
- Client strictly strips `upi://`, `http(s)://`, raw OCR/barcode strings, OTP/CVV/PIN/PAN/card secrets, internal rule codes, and scores (`buildMinimalBackendCandidatePayload()` returns `null` unless confirmed for the active revision/fence).
- Backend (`customer_support/domain/phase4c/service.py`) independently enforces `_sanitize_ml_kit_candidates`: requires JSON list of strings (rejecting booleans, dicts, nested lists, URIs, OTP/PIN/password/free-text strings, >12 tokens, >80 chars), validates `detected_language`, and assigns `source` server-side while never raising HTTP 500 on malformed optional ML payloads (`ML-05`).

## 3. Top-5 CTA Ranking & Clause-Aware P0 Safety (`ML-06`, `ML-07`)
- **Top-5 Intent Ranking:** Surfaces up to 5 ranked contextual CTAs mapped strictly to `INTENT_TO_BACKEND_ACTION_MAPPING.csv` (37 intents), enforcing pending confirmation lock (`AWAITING_CONFIRMATION`), entity-type matching via `CareScreen.chooseContext`, preserved user query continuation (`_dispatchSuggestedIntent`), and zero broad-domain fallback when a sub-category is missing.
- **P0 Safety Precedence:** Both Flutter (`SafetyEscalationDetector`) and backend (`phase4c_models.has_deterministic_safety_signal`) scan full `4,000`-character complaints (`ML-07`), evaluate EN/HI/Hinglish clause-aware per-signal negation (`"No mold and chemical smell"` triggers P0), override non-safety flows (`ML-06`), and durably auto-create/route 1 `P0` `FOOD_SAFETY` ticket (`q-safety`) with outbox recovery (`worker.run_once`) without fabricating 24x7 live human staffing claims.
