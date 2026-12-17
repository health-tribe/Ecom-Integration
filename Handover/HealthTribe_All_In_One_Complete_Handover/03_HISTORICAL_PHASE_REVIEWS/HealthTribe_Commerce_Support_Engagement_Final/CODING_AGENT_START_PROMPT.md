# Coding Agent Start Prompt (For Next Technical Team Session)

Read these files first before making any code change in the canonical repositories:
1. `MASTER_HANDOVER.md`
2. `FINAL_ACCEPTANCE_REPORT.md`
3. `DEPENDENCY_CLOSURE_MATRIX.csv`
4. `CANONICAL_INTEGRATION_GUIDE.md`
5. `ADMIN_HOST_INTEGRATION_GUIDE.md`
6. `FLUTTER_HOST_INTEGRATION_GUIDE.md`

Non-negotiable invariants to preserve:
- Never weaken fail-closed Cognito Auth, ownership (`404`/`403`), maker-checker (`reviewer_id != proposed_by`), payload_hash binding, or `require_sla=True`.
- Never place Customer Support inside `shopify/` or bypass `OrderService` write guards (`allow_test_writes=False`, `test_mode=True`).
- Never deploy `DevPreviewHarness`, synthetic `X-User-ID` auth, or `support_reference.db` outside local dev/QA.
- Keep `EngagementCoordinator.isMasterEnabled == false` until product sign-off; always respect `GET /api/v1/support/customer/suppression-summary`.
- Enforce wallet currency invariant (`1 Gold = 1,000 Silver = INR 1.00`) while preserving historical ledger & DB `currency_configurations` rows.
