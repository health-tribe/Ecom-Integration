# Release Readiness Checklist (`RELEASE_READINESS_CHECKLIST.md`)

## Engineering & Integration Complete (Verified)
- [x] Frozen standalone package `V0.4.2` intact (`93/93` SHA-256 checksums, `85/85` tests, `0` analyzer issues)
- [x] Headless host integration completed & `INT-01`..`INT-08` resolved (`16/16` host tests, `0` engagement analyzer issues)
- [x] Full repo static analysis shows `0` newly introduced issues (`5` pre-existing issues unchanged)
- [x] Canonical identity (`public.profiles.id`), `_sessionEpoch` fencing, and disjoint notification ID ranges (`[900000..999000]`) enforced
- [x] Mandatory interaction-time fail-closed revalidation enforced for commerce, wallet & rewards (`INT-01..03`, `INT-07`, `INT-08`)
- [x] Zero production UI added; original Flutter & Figma designs preserved (`UI_PRESERVATION_REPORT.md`)
- [x] Zero financial/currency mutations; `1 Gold = 1,000 Silver` authority preserved
- [x] Concurrent Customer Support work isolated & preserved untouched (`patches/engagement_integration_final.patch`)
- [x] Production master switch set to **DISABLED** (`_masterEnabled = false`, `_liveBackendVerified = false`)

## Pending Pre-Activation Release Gates
- [ ] **Local Backend Runtime Check (`http://192.168.1.15:8000`):** Run authenticated `GET` verification for all 8 endpoints with designated test accounts (`07_TESTING_AND_QA/MANUAL_AND_LOCAL_API_RUNBOOK.md`)
- [ ] **Native Mobile Verification (`I7`):** Execute `NT-01` through `NT-07` on physical Android (API 33+) & iOS targets (`07_TESTING_AND_QA/NATIVE_NOTIFICATION_TEST_PLAN.md`)
- [ ] **Final Post-INT-08 Full Repo Regression Rerun:** Execute `flutter test -r compact` across the entire app (prior full run `578` pass / `39` fail / `1` skip / `1` compile-error was captured post-INT-06 prior to INT-07/INT-08)
- [ ] **Separate Baseline Defect Triage (Outside Engagement Scope):** Track `INT-06` UCGE `100` vs `1,000` formatting fix in `official_challenge_models.dart` and pre-existing baseline failures (`test/api_environment_test.dart` + 39 baseline failing tests)
- [ ] **Explicit Activation Sign-off:** Requires stakeholder/Nirmala approval before setting `_masterEnabled = true`
