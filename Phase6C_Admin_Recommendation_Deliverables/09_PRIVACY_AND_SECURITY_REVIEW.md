# PRIVACY AND SECURITY REVIEW — PHASE 6C

## 1. Sensitive Data & Clinical Boundary Controls
- **No Raw Health Records / Private YAP Access:** Admin UI contains zero endpoints, fields, or viewers for private YAP transcripts, raw voice logs, lab biomarkers, or medical records (`SENSITIVE_DATA_EXCLUSIONS` explicitly locked in `PrivacyGovernanceConfig`).
- **No Clinical Inference:** Context rules explicitly declare insufficient meal logging as `UNKNOWN`, never as low intake or deficiency. `CLINICAL_CLAIM_REGEX` blocks clinical, diagnostic, or deficiency terms (`diagnos*`, `deficien*`, `cur*`, `treat*`, `prescrib*`, `diseas*`, `diabetes`, `hypertension`, `medication`) in placement explanation templates and sponsored campaign names.
- **Sponsored Targeting Isolation:** `SponsoredCampaignItem` enforces `audience_scope: "GENERIC_BROWSING_INTEREST_ONLY"` and `health_targeting_blocked: true`; organic paid influence is locked to `0%`.

## 2. Fail-Closed Authentication, RBAC & Session Isolation
- Route gated behind `AdminRoute` (`/admin`) plus fail-closed Stage 3 permission verification (`recommendationsAdminService.getStage3Permissions()` -> `resolveRecommendationAccess()`).
- On `403`, missing Stage 3 permissions, or partner role without `partner_ids`, UI renders `Access denied` and performs zero policy reads or mutations.
- Reuses `src/lib/api-client.ts` single-flight `401` JWT refresh, `authGeneration` scope isolation, and `AbortController` cancellation on logout/scope switch.
- Production bundle (`dist/`) verified free of mock adapters, hardcoded credentials, DevPreviewHarness, or dev-only fixture strings (`PROD_BUNDLE_CLEAN`).
