# Coding Agent Start Prompt (For Next Technical Team Session)

Read these files first before making any code change in the canonical repositories:
1. `MASTER_HANDOVER.md`
2. `FINAL_ACCEPTANCE_REPORT.md`
3. `DEPENDENCY_CLOSURE_MATRIX.csv`
4. `CANONICAL_INTEGRATION_GUIDE.md`
5. `FLUTTER_HOST_INTEGRATION_GUIDE.md`
6. `ADMIN_HOST_INTEGRATION_GUIDE.md`
7. `CALLBACK_OPERATING_POLICY.md`
8. `SHARED_ML_ARCHITECTURE.md`
9. `NATIVE_DEVICE_TEST_RUNBOOK.md`

Non-negotiable invariants to preserve:
- Never weaken fail-closed Cognito Auth, ownership (`404`/`403`), maker-checker (`reviewer_id != proposed_by`), payload_hash binding, or `require_sla=True`.
- Never place Customer Support inside `shopify/` or bypass `OrderService` write guards (`allow_test_writes=False`, `test_mode=True`).
- Never deploy `DevPreviewHarness`, synthetic `X-User-ID` auth, or `support_reference.db` outside local dev/QA.
- Keep `CareIntelligenceFeatureFlags.masterEnabled == false` until `NATIVE_DEVICE_TEST_RUNBOOK.md` passes on physical Android/iOS builds, and keep `EngagementCoordinator.isMasterEnabled == false` until product sign-off.
- Keep Customer Care CTA confirmation locks, entity-type validation, zero broad-domain fallback, strict `ml_kit_candidates` sanitization, durable automatic P0 safety escalation, and `Asia/Kolkata` `09:00–18:00` 3-slot callback policy intact (`P0` safety never blocked on operating hours/capacity).
- Enforce wallet currency invariant (`1 Gold = 1,000 Silver = INR 1.00`) while preserving historical ledger & DB `currency_configurations` rows.
