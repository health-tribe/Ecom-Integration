# Security and Privacy Review — Health Tribe Care Intelligence V1.2

## 1. Explicit Candidate Confirmation & Serialization Hardening
- **`toBackendCandidatePayload()` (`lib/src/models/intelligence_result.dart`):** Defaults `onlyConfirmedEntities` strictly to `const []` with **no** fallback to unconfirmed `entityResult?.entities`. If `customerConfirmed == false` or zero entity chips were confirmed (even if category/context was selected), serialized `entities.entities` is guaranteed empty (`entity_count: 0`).
- **Backend Schema Alignment:** Emits `detected_language` and `candidate_tokens` built exclusively from customer-confirmed normalized/redacted entity values, confirmed category code, and confirmed context entity ID — strictly bounded to backend `_sanitize_ml_kit_candidates` limits (12 tokens, 80 chars max). Never serializes raw OCR text, prohibited secrets, or unconfirmed suggestions as confirmed fields.
- **Verified Over Mocked HTTP Transport:** `customer_support_care_intelligence_integration_test.dart` inspects live `POST /api/v1/support/customer/chat/sessions/{id}/messages` request bodies produced by `ApiCareRepository`.

## 2. State Isolation, Attachment Content Hashing & Stale Confirmation Prevention
- **`CareIntelligenceController`:**
  - Every `analyzeText`, `analyzeImage`, `analyzeDocument`, `onChatDraftChanged`, `onChatMessageSubmitted`, and `updateContextFence` transition immediately cancels pending debounced timers/native jobs and wipes `_latestResult`, `_confirmedEntityKeys`, `_confirmedContextRecord`, and `_confirmedCategory`.
  - Message-A confirmations never leak into Message B even when identical order/payment IDs appear.
  - Attachments receive collision-resistant SHA-256 + monotonic sequence IDs (`createAttachmentInstanceId`), preventing collisions from matching filename + byte size.
  - Category changes without navigation, context removal, back/home navigation, chat session switches, and mid-flight disable transitions all reset stale confirmations atomically.

## 3. Authoritative Session Ownership & Shared Runtime Isolation
- **UI Session Binding Eliminated:** Legacy `CareIntelligenceController.updateSessionScope()` has been removed. UI controllers observe sessions passively (`onHostSessionChanged`) and cannot establish or overwrite coordinator/shared-runtime sessions; a stale UI controller signaling logout (`null`) cannot clear a newer authenticated account.
- **SharedRuntime Decoupling (`SharedRuntimeFlags`):** Customer Care's `CareIntelligenceFeatureFlags.productionDisabled` never disables `SharedMlService` for independent consumers (Nutrition, Voice, Health Docs); disposing `CareIntelligenceCoordinator` never disposes injected app-root `SharedMlService`; host logout/epoch rotation purges account-bound recognition cache & temp files across all consumers cleanly.
- **Bounded Queue & Dispose Timeout:** Permanently stalled native operations remain counted against `maxConcurrentJobs` (`2`), waitlists cap cleanly at `maxQueuedJobs` (`8`), excess requests reject cleanly, and `SharedMlService.dispose()` bounds cleanup waits (`200 ms`) so shutdown never hangs.

## 4. Safety Escalation & Flash Cleanup Truthfulness
- **P0 Safety Routing (`SafetyEscalationDetector` & Proposed Backend Patch):** Handles plural symptoms, caregiver/pediatric phrasing, post-consumption adverse onset, chemical/tamper phrases, and category-scoped negations without medical diagnosis or treatment recommendations, while always preserving manual safety escalation when ML is disabled or failed.
- **Temporary File Lifecycle:** Leased temp files wait for active native futures to settle before best-effort zeroing + unlinking. Application-level zeroing + `unlink()` on iOS APFS / Android F2FS flash does not claim hardware block erasure; device encryption protects at-rest confidentiality.
