# Release Readiness Checklist — Health Tribe Care Intelligence V1.2

- [x] V1.0 and V1.1 deliverables, git tags (`v1.0`, `v1.1`), and backup ZIPs preserved untouched.
- [x] Safety escalation covers plural/singular symptoms, pediatric/caregiver forms, post-consumption reactions, chemical/tamper phrases, Hinglish/Hindi, category-scoped negations, and non-medical escalation wording (`0` missed safety cases in V1.2 challenge & safety suites).
- [x] Proposed backend safety alignment patch & regression spec created (`integration/proposed_backend_patches/`) without mutating shared `customer_support/`.
- [x] Noisy Hinglish & SMS contractions improved cleanly while preserving negation (`0` negation violations) and keeping fuzzy matching off destructive actions; evaluated on untouched 60-case V1.2 held-out challenge set after freeze.
- [x] `toBackendCandidatePayload()` and `buildMinimalBackendCandidatePayload()` require explicit confirmation (`onlyConfirmedEntities = const []` default => 0 unconfirmed entities transmitted, even when category/context is selected); verified against live `ApiCareRepository` HTTP POST bodies.
- [x] All stale analysis & confirmation states reset across message edits (`onChatDraftChanged`), submission (`onChatMessageSubmitted`), SHA-256 attachment replacement (`createAttachmentInstanceId`), category change without nav, context removal, back/home nav, chat switching, and mid-flight disable transitions.
- [x] UI `updateSessionScope()` removed; UI controllers observe sessions passively (`onHostSessionChanged`) and cannot bind or clear newer sessions.
- [x] `SharedMlService` uses independent `SharedRuntimeFlags` decoupled from Customer Care `masterEnabled`; Care disposal leaves shared runtime intact; bounded queue & 200ms `dispose()` timeout prevent stalled-call deadlocks.
- [x] Expanded 20-fixture entity evaluation verified (`100%` precision, `97.96%` recall, `0` FPs on phone/OTP/PIN/Aadhaar/bank traps).
- [x] All 3 host integration patches verified cleanly in an isolated disposable host copy (`11/11` tests passing including enabled-ML chat/evidence/logout/safety/parity tests); shared host untouched.
- [x] `CareIntelligenceFeatureFlags.masterEnabled` defaults to `false` (`productionDisabled`).
- [ ] Run `integration_test/native_mlkit_integration_test.dart` on physical Android device & measure combined host split-ABI APK delta via `./tools/measure_native_sizes.sh`.
- [ ] Run `integration_test/native_mlkit_integration_test.dart` on physical iOS device & measure combined host thinned IPA delta via `../tools/measure_native_sizes.sh .` + Xcode archive.
- [ ] Review & apply `01_backend_safety_taxonomy.patch` on Customer Support backend prior to host ML rollout.
