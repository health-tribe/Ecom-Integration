# API & Privacy Contracts — Customer Care & Shared ML Intelligence

## 1. Outbound `ml_kit_candidates` Contract (`POST /api/v1/support/customer/chat/sessions/{session_id}/messages`)
Enforced in [intelligence_result.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/models/intelligence_result.dart) and defensively sanitized in backend [BACKEND_ML_CORRECTIONS.patch](./BACKEND_ML_CORRECTIONS.patch) (`ML-05`):

```json
{
  "detected_language": "hinglish",
  "candidate_tokens": ["HT-900123"]
}
```

### Invariants
- **Strict Field Allowlist:** Outbound HTTP JSON payload under `ml_kit_candidates` contains ONLY `detected_language` and `candidate_tokens` (max `12` strings, max `80` chars each).
- **Zero Forbidden Leakage:** Raw QR/UPI URIs (`upi://`), external URLs, raw barcode objects, OCR full text, OTP/CVV/PIN/PAN/card/bank secrets, internal rule codes (`R_*`), probability scores, `safety_hint`, `job_id`, and `status` are never transmitted.
- **Explicit Customer Confirmation Required:** `buildMinimalBackendCandidatePayload()` returns `null` when zero entities/categories/contexts are explicitly confirmed by the customer for the current active message revision and attachment fence. Selecting a ranked intent CTA never attaches candidates from an earlier draft or replaced attachment.
- **Chat Retry & Idempotency:** Failed `sendChat` retains exact original `client_message_id` and `_pendingChatCandidates`, blocks competing draft submission while retry is pending, and clears pending data only on server acknowledgement, `abandonPendingChat()`, or session invalidation.
- **ML-05 Defensive Backend Sanitization:** `_sanitize_ml_kit_candidates` safely handles strings, integers, booleans, dicts, nested arrays, and `null` in `candidate_tokens` or `detected_language` without raising HTTP 500 or blocking valid support submissions.

---

## 2. Unconditional Safety & Clause-Aware Negation (`ML-06`, `ML-07`, Section 6)
- Both Flutter ([safety_escalation_detector.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/safety/safety_escalation_detector.dart)) and proposed backend (`BACKEND_ML_CORRECTIONS.patch`) split text by punctuation and discourse conjunctions and evaluate negation **per individual signal/symptom**, eliminating category-wide suppression (so `"No mold and a chemical smell"` and `"No allergic reaction initially, followed by vomiting"` trigger P0).
- Backend scans full `4,000`-character accepted messages (`ML-07`) and runs P0 safety precedence unconditionally before `selected_quick_action`, context conflict clarification, KB search, and ordinary intent rules (`ML-06`).
- P0 manual safety reporting and confirmation gates remain active even when `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled: false`). No medical diagnoses or automated refunds/cancellations/orders are ever executed by ML.
