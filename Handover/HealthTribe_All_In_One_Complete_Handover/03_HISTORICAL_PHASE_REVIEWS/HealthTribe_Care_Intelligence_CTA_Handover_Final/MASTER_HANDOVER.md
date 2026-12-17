# Health Tribe — Final ML Intent CTA Enhancement & Customer Care Integration Handover

**Package Baseline:** Care Intelligence V1.2+ CTA Enhancement (Ownership Transfer Freeze)  
**Worktree Status:** `Health-Tribe-App-integration/` is **FROZEN** and ready for Customer Care & Admin agent ownership transfer.  
**Production Kill Switches:** `CareIntelligenceFeatureFlags.productionDisabled` (`masterEnabled = false`), `EngagementCoordinator.isMasterEnabled = false` (`SharedMlService` remains active via independent `SharedRuntimeFlags` for future features).

---

## 1. Deliverables Index (`Handover/HealthTribe_Care_Intelligence_CTA_Handover_Final/`)
- [MASTER_HANDOVER.md](./MASTER_HANDOVER.md) — Executive overview and ownership transfer state
- [FINAL_ACCEPTANCE_REPORT.md](./FINAL_ACCEPTANCE_REPORT.md) — Combined regression metrics (`Top-1`, `Top-3`, `Top-5`, avg CTA count, fallback rate, irrelevant CTA rate, safety recall) & verification matrix
- [TOP5_INTENT_CTA_FLOW.md](./TOP5_INTENT_CTA_FLOW.md) — Top-5 deterministic CTA ranking, deduplication, `"Something else"` category/subcategory & free-text/callback fallback flow
- [INTENT_TO_BACKEND_ACTION_MAPPING.csv](./INTENT_TO_BACKEND_ACTION_MAPPING.csv) — Complete mapping of all 37 intents to customer CTA labels, backend categories, allowlisted handlers & resolution journeys
- [CALLBACK_SLOT_INTEGRATION_CONTRACT.md](./CALLBACK_SLOT_INTEGRATION_CONTRACT.md) — Coordinated `09:00–12:00`, `12:00–15:00`, `15:00–18:00` (`Asia/Kolkata`, `09:00–18:00` operating hours) callback contract
- [BACKEND_ML_CORRECTIONS.patch](./BACKEND_ML_CORRECTIONS.patch) — Complete unified backend diff (`ML-05` defensive candidate sanitization, `ML-06` unconditional safety precedence, `ML-07` 4,000-char coverage, clause-aware per-signal safety)
- [test_backend_ml_corrections.py](./test_backend_ml_corrections.py) & [test_backend_safety_regression.py](./test_backend_safety_regression.py) — Self-contained executable pytest suites validating the backend patches against a disposable copy of `customer_support/`
- [CUSTOMER_CARE_AGENT_NEXT_STEPS.md](./CUSTOMER_CARE_AGENT_NEXT_STEPS.md) — Exact patch order, backend/admin/callback checklist & acceptance gates for the Customer Care & Admin agent
- [API_AND_PRIVACY_CONTRACTS.md](./API_AND_PRIVACY_CONTRACTS.md) — Strict minimal `{detected_language, candidate_tokens}` payload & security guarantees
- [RELEASE_READINESS_AND_NATIVE_GATES.md](./RELEASE_READINESS_AND_NATIVE_GATES.md) — Portable workstation build regeneration list (excluding Mac-specific generated files), measured iOS Pods footprint, and pending native device gates
- [ROLLBACK_GUIDE.md](./ROLLBACK_GUIDE.md) — Kill switches, patch revert commands & backup restoration paths
- [HANDOVER_MANIFEST.json](./HANDOVER_MANIFEST.json) — SHA-256 checksums, entry counts, and baseline-hash replacement manifest

### Portable Archives (`packages/`)
- `packages/HealthTribe_Care_Intelligence_Source.zip` — Standalone `healthtribe_care_intelligence/` source (excludes `.dart_tool`, `build/`, `Pods/`)
- `packages/HealthTribe_Portable_Host_Integration.zip` — Portable modified/added source & config files from `Health-Tribe-App-integration/` (excludes workstation-specific generated Xcode/Flutter build artifacts)
- `packages/portable_host_integration.patch` — Reproducible unified diff of all portable host source/config edits against the pre-integration baseline
- `packages/04_callback_slots_contract_proposal.patch` — Proposed coordinated Flutter callback slot update (hold until backend/Admin slot config is active)

### Preserved Prior Baselines & Backups (Intact)
- `Handover/HealthTribe_Commerce_Support_Engagement_Final/` (`shopify/` 270/270 SHA-256 verified, `customer_support/` 176/176 SHA-256 verified)
- `Handover/HealthTribe_Care_Intelligence_Integrated_Final/` (278 entries ML ZIP, 26 entries host diff)
- `Handover/HealthTribe_Care_Intelligence_V1.0/`, `V1.1/`, `V1.2/`
- `backups/pre_final_cta_enhancement/` & `backups/pre_final_ml_integration/`
