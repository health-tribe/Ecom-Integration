# All Relevant Paths — V1.2

## Isolated Intelligence Package (`healthtribe_care_intelligence/`)
- Public barrel: `healthtribe_care_intelligence/lib/healthtribe_care_intelligence.dart`
- **Shared ML Runtime & Config (`lib/src/shared/`, `lib/src/configuration/`):**
  - `shared_ml_service.dart` (`SharedMlService`, `SharedRuntimeFlags`, true native slot pool, deferred temp cleanup, 200ms bounded dispose wait, recognition-only cache)
  - `authoritative_session_manager.dart`, `shared_image_preprocessor.dart`, `generic_entity_extractor.dart`
  - `intelligence_config.dart` (`CareIntelligenceFeatureFlags`, `SharedRuntimeFlags`, `CareIntelligenceLimits`)
- **Safety, Language, Intent, Entities, Serialization & Presentation:**
  - `lib/src/safety/safety_escalation_detector.dart` (category-scoped negations, plural/pediatric/post-consumption/chemical/tamper rules)
  - `lib/src/language/{text_normalizer.dart,language_detector.dart}`
  - `lib/src/intent/{intent_taxonomy.dart,deterministic_intent_engine.dart}`
  - `lib/src/models/intelligence_result.dart` (`toBackendCandidatePayload` strict confirmed-only entities + `detected_language` + `candidate_tokens`)
  - `lib/src/presentation/{care_intelligence_controller.dart,care_suggestion_widgets.dart}` (`onChatDraftChanged`, `onChatMessageSubmitted`, `createAttachmentInstanceId`, state-reset fencing, zero UI session-binding)
- **Proposed Patches & Tests:**
  - Host patches (`Health-Tribe-App-integration/`): `integration/proposed_host_patches/` (`01`..`03`, `PATCH_SUMMARY.md`, `customer_support_care_intelligence_integration_test.dart.template`)
  - Backend safety patch (`customer_support/`): `integration/proposed_backend_patches/` (`01_backend_safety_taxonomy.patch`, `test_backend_safety_regression.py`)
  - V1.2 Test & Evaluation Suites: `test/security/v1_2_controller_shared_runtime_test.dart`, `test/multilingual/v1_2_heldout_and_entity_eval_test.dart`, `fixtures/text/v1_2_heldout_challenge_set.json`, `fixtures/expected_results/v1_2_entity_eval_fixtures.json`, `tools/measure_native_sizes.sh`

## Read-Only Reference Paths (Verified Unmodified)
- `Health-Tribe-App-integration/`, `customer_support/`, `healthtribe_engagement/`, `shopify/`, `reference/`, `Handover/HealthTribe_Care_Intelligence_V1.0/`, `Handover/HealthTribe_Care_Intelligence_V1.1/`
