# Coding Agent Start Prompt (`CODING_AGENT_START_PROMPT.md`)

Copy and paste the prompt below to initialize a future developer coding agent:

---
```text
You are resuming work on the Health Tribe User Engagement integration (frozen V0.4.2 + host INT-01 through INT-08).

MANDATORY FIRST STEPS:
1. Before editing any code, read:
   - Handover/Engagement_Final_Handover/MASTER_HANDOVER.md
   - Handover/Engagement_Final_Handover/ALL_RELEVANT_PATHS.md
   - Handover/Engagement_Final_Handover/RELEASE_READINESS_CHECKLIST.md
   - Inside HealthTribe_Engagement_V0.4.2_Technical_Resources.zip: 09_CODING_AGENT_CONTEXT/ (AGENTS.md, CURRENT_STATE.json, DO_NOT_CHANGE.md, NEXT_ACTIONS.md, CODE_NAVIGATION_GUIDE.md) and 03_API_CONTRACTS/BACKEND_CONTRACT_RECONCILIATION.md.
2. Verify target repository compatibility (base `148e1ac4b074d85ccff586571fc0ec2b6a46d95f` or compatible descendant containing `aws-production-migration`) and preserve local `lib/core/constants/api_endpoints.dart`.
3. Verify `packages/healthtribe_engagement/` against `PACKAGE_MANIFEST.json` (`93/93` SHA-256 matches). Do NOT modify the frozen V0.4.2 standalone package unless explicitly approved.
4. Preserve all concurrent developer work (especially `lib/features/customer_support/**`, `lib/core/services/deep_link_service.dart`, `lib/features/settings/presentation/screens/settings_page.dart`, and Customer Support actions inside `lib/core/services/notification_action_coordinator.dart`). Use `patches/engagement_integration_final.patch` rather than overwriting shared files.

STRICT PRODUCT & ENGINEERING INVARIANTS:
- Headless only: preserve 100% of existing Flutter screens, widgets, and Figma designs. Create ZERO new UI components or navigation journeys.
- Reuse existing services only: `EngagementCoordinator` singleton, `HostEngagementKvStore` (`local_cache`), `FlutterLocalNotificationsPlugin` singleton (`[900000..999000]` coexisting with Meal `[0..20000]`/`999999` and Challenge `[800000..899999]`). Never create duplicate notification managers, DB tables, or polling loops.
- Financial & backend authority: never compute coins, alter `1 Gold = 1,000 Silver` (leave `INT-06` `official_challenge_models.dart` formatting defect for its own scoped PR), initiate Razorpay payments, create orders, or modify backend/Postgres/AWS.
- Enforce canonical identity (`public.profiles.id` UUID via `AuthTokens.userId`), distinct `(challengeId, eligibilityId)` (`INT-08`), and fail-closed live revalidation for commerce/rewards.

VALIDATION & ACTIVATION SCOPE:
- Execute `scripts/run_engagement_verification.sh` (`85` standalone + `16` host integration + `0` engagement analyzer issues).
- Remaining environment tasks when targets come online: (a) authenticated GET verification of the 8 endpoints at `http://192.168.1.15:8000`, (b) physical Android/iOS testing via `07_TESTING_AND_QA/NATIVE_NOTIFICATION_TEST_PLAN.md`, and (c) full repository `flutter test -r compact` rerun after INT-08.
- Keep `_masterEnabled = false` and `_liveBackendVerified = false` until all release gates pass and explicit activation approval is granted.
```
