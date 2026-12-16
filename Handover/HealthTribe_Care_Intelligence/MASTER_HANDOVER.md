# Health Tribe Care Intelligence V1.2 — Master Handover

**Package:** `healthtribe_care_intelligence` (`1.2.0`)
**Workspace:** `/Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/`
**Prior Baselines Preserved:** Git tags `v1.0` and `v1.1`, backups [healthtribe_care_intelligence_v1.0_backup.zip](file:///Users/nirmalapanchole/health-tribe-integrations/backups/healthtribe_care_intelligence_v1.0_backup.zip) and [healthtribe_care_intelligence_v1.1_backup.zip](file:///Users/nirmalapanchole/health-tribe-integrations/backups/healthtribe_care_intelligence_v1.1_backup.zip), plus unmodified V1.0 and V1.1 handover folders.
**Host Activation Default:** `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled = false`)

## 1. Executive Summary (V1.2 Final Safety & Host Interaction Hardening)

V1.2 resolves all remaining safety, noisy-multilingual, explicit-confirmation, stale-state, UI-session, and host-wiring findings without expanding product scope into unrelated features and without modifying any shared Health Tribe repository.

Key V1.2 hardenings:
1. **Deterministic Safety Escalation Hardening ([SafetyEscalationDetector](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/safety/safety_escalation_detector.dart)):**
   - Supports singular and plural symptom forms (`rash`/`rashes`, `hive`/`hives`, `blister`/`blisters`, `vomit`/`vomiting`, `diarrhea`/`diarrhoea`, `cramps`), pediatric/caregiver phrasing (`baby`/`toddler`/`child`/`bacha` + illness/post-consumption), delayed post-consumption onset, chemical smell/tampered seal (`chemical smell`, `seal cut`, `dubara chipkaya`), and EN/HI/Hinglish safety expressions with **0** missed safety cases on the untouched V1.2 60-case held-out set and expanded safety regression suite.
   - Replaces coarse global negation suppression with **category-scoped negation** (`not expired` no longer blankets co-occurring rashes or broken seals).
   - Preserves clear separation between P0 product safety escalation and medical diagnosis/treatment advice.
   - Delivers an unapplied proposed backend patch ([01_backend_safety_taxonomy.patch](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/integration/proposed_backend_patches/../proposed_backend_patches/01_backend_safety_taxonomy.patch)) + regression spec targeting read-only `customer_support/domain/phase4c_models.py` (`_SAFETY_TERMS`).
2. **Explicit Entity Confirmation & Strict Outbound Payload ([intelligence_result.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/models/intelligence_result.dart), [care_intelligence_controller.dart](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/presentation/care_intelligence_controller.dart)):**
   - Eliminated nullable `onlyConfirmedEntities` fallback in `toBackendCandidatePayload`: zero confirmed entities always serializes zero entity candidates (`entities: []`, `entity_count: 0`), even when category or context is selected.
   - Added `detected_language` and bounded `candidate_tokens` (exclusively from confirmed values, zero raw OCR transcripts or secrets) aligned with backend `_sanitize_ml_kit_candidates`.
3. **Complete State Reset, Debounced Chat Analysis & Content-Hashed Attachment IDs:**
   - Added `onChatDraftChanged` (250ms bounded debounce, message-revision fencing, immediate cancellation & confirmation wipe on edit) and `onChatMessageSubmitted` (non-blocking submit reset).
   - Generated SHA-256 + monotonic sequence attachment IDs (`createAttachmentInstanceId`).
   - Added reset fencing across category switches without navigation, context removal, back/home navigation, chat session switches, attachment replacement, and mid-flight disablement.
4. **UI Auth Restriction & Shared Runtime Decoupling:**
   - Removed legacy `CareIntelligenceController.updateSessionScope()`; UI controllers observe sessions only.
   - Introduced `SharedRuntimeFlags` on [SharedMlService](file:///Users/nirmalapanchole/health-tribe-integrations/healthtribe_care_intelligence/lib/src/shared/shared_ml_service.dart) so `CareIntelligenceFeatureFlags.productionDisabled` never disables future Nutrition, Klik, Workout, Document, or Voice shared consumers; bounded `dispose()` wait (200ms timeout) prevents deadlocks on permanently stalled native calls.
5. **Isolated Host Integration & End-to-End HTTP Verification:**
   - Revalidated all 3 unified host diffs cleanly against a disposable copy of `Health-Tribe-App-integration/` (`patch -l -p1`, `flutter pub get`, `flutter analyze` 0 issues, plus **11/11** host tests passing including enabled-ML chat analysis, explicit confirmation HTTP body capture, non-blocking preview, attachment replacement, manual fallback, disabled parity, logout isolation, and Engagement coexistence).

## 2. Verification Classification

| Area | Classification | Evidence |
|---|---|---|
| Deterministic Safety, Multilingual NLP, Explicit Confirmation, State Resets, SharedRuntime | **Implemented and Tested** | `flutter analyze` (0 issues); `57/57` root tests passing |
| Host Integration Patches (`01`..`03`) & Enabled-ML Host Tests | **Verified in Isolated Host Copy; Shared Host Unmodified** | `11/11` host tests (`customer_support_care_test.dart` 9/9 + `customer_support_care_intelligence_integration_test.dart` 2/2) |
| Backend Safety Alignment Patch (`proposed_backend_patches/`) | **Prepared & Diff-Verified; Shared Backend Unmodified** | `patch -p1 --dry-run` clean against `phase4c_models.py` |
| Native Physical Device OCR / Barcode / LanguageID & APK/IPA Size Deltas | **Pending Physical Device & CI Build** | Workstation lacks Android SDK & Xcode iOS 26.5 platform runtime; run `NATIVE_DEVICE_TEST_RUNBOOK.md` |
