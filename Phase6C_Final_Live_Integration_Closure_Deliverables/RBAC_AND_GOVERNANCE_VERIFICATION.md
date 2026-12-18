# RBAC & Governance Verification

## Authoritative Stage 3 Permissions Enforced
Web Admin `resolveRecommendationAccess()` in `src/services/recommendations-admin.ts` requires exact permissions returned by `GET /api/admin/stage3/me/permissions`:
- `stage3.recommendation.view`: Required gate to enter `RecommendationsManager` (missing -> fail-closed `Recommendation governance access denied`, zero API calls dispatched).
- `stage3.recommendation.draft`: Create/edit drafts and submit for review (`POST /policies`, `PUT /policies/{id}`, `POST /policies/{id}/submit`).
- `stage3.recommendation.approve`: Approve `IN_REVIEW` policies by an actor other than `created_by`.
- `stage3.recommendation.publish`: Publish `APPROVED` policies (or schedule via `effective_from`) by an actor other than `created_by`.
- `stage3.recommendation.rollback`: Roll back `SUPERSEDED`/`ROLLED_BACK`/`ARCHIVED` versions by an actor other than `created_by`.
- `stage3.recommendation.kill_switch`: Toggle policy kill switches (`POST /policies/{id}/kill-switch`; backend also enforces `super_admin` for `GLOBAL` scope master kill switches).
- `stage3.audit.view`: Fetch immutable audit records (`GET /audit-log`).

## Verified Live Governance Controls
- **No Inferred Fallbacks:** Plural/unrelated permissions (`stage3.recommendations.*`, `stage3.personalization.*`, `stage3.config.*`) do not grant access.
- **Dual-Control Maker-Checker:** Maker (`engagement_admin`) cannot self-approve own `IN_REVIEW` draft (UI button disabled + backend returns `HTTP 403`). Independent Checker (`super_admin`) approves, publishes, and executes rollbacks.
- **Draft Isolation:** Unpublished drafts do not alter `GET /api/recommendations/config`.
- **Optimistic Concurrency:** Concurrent modification with stale `expected_version_lock` fails with `HTTP 409 Conflict` and preserves local draft edits in UI.
- **Partner Analytics Isolation:** Partner/seller actor (`commerce_seller_members` + `read_only_analyst`) receives backend `403 PARTNER_ANALYTICS_SCOPING_UNAVAILABLE` on `/analytics` and `403` on draft mutation.
- **Locked Safety Invariants & Privacy:** `require_safety_metadata_for_allergies`, `suppress_on_open_complaint`, `never_guarantee_allergy_safety`, and `never_infer_medical_deficiency` are sent as immutable `true`. No private YAP chat logs, raw meal records, GPS routes, or clinical records are accessible in UI or `/simulate`.
