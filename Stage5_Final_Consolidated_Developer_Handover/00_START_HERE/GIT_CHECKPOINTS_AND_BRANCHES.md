# GIT CHECKPOINTS AND BRANCHES REGISTER

| Repository / Worktree | Role | Base Ref / Commit | Final Stage 5 Ref / Commit | Backup Ref | Notes |
|---|---|---|---|---|---|
| `canonical_repositories/app` | Consolidated Flutter App | `aws-production-migration` @ `ecca6fa4dcc73c5e4a1f5f5e19dfc40cadbe2dcb` | **`integrate/stage5-final-app`** @ **`bf5f4ce82624d201d587a95245ac263819978c92`** | `backup/pre-stage5-app-20261217` (`4e3db94`) | Merges Stage 1 + Wallet `88ddc61` + Agent 3 `57e15f8` + Stage 5 review fixes; `packages/*/build/` gitignored |
| `canonical_repositories/backend` | Canonical Middleware & Config Backend | `local-testing` @ `e0ccb6138f527ae1b7205e16407254b52532fd8e` | **`integrate/stage5-final-backend`** @ **`e3af7e2b709adaacbd90df7d0d2fb7d5d4cd2b4e`** | `backup/pre-stage5-backend-20261217` (`e0ccb61`) | Merges Stage 3 `567b4a3` + `DEFAULT_SILVER_PER_GOLD=1000` (`e3af7e2`); Shopify M1-M4 untouched |
| `canonical_repositories/admin` | Consolidated Web Admin Portal | `local_testing` @ `3b9c131657c2fef2a3551d7cdbd9218131a3eaa9` | **`integrate/stage5-final-admin`** @ **`4644516b43c99921f8167951c7b0d19ba218e88a`** | `backup/pre-stage5-admin-20261217` (`6e75ea3`) | Merges Stage 1 Support Admin `6e75ea3` + Stage 3 Dynamic Config `e71598c` |
| `~/health-tribe-integrations` | Mac Orchestration & QA Repo | `origin/main` | `main` @ `adb67cfb24e495ab1632704712bc6be25b5a3dfb` | — | Hosts `customer_support/`, `web_admin_customer_support/`, `canonical_integration_kit/`, `qa_tools/`, `shopify/` |
| `~/health-tribe-stage4-wallet-membership` | Preserved Worktree (Agent 2) | `e76d098` | `feature/stage4a-wallet-membership-closure` @ `88ddc61a2853f1553d09189ed33eb2b8efaa5731` | — | Preserved intact |
| `~/health-tribe-stage4-widgets-live-activities` | Preserved Worktree (Agent 3) | `e76d098` | `feature/stage4a-widgets-live-activities` @ `57e15f8a5e0ddd90044f884e9b3bcabf48e23882` | — | Preserved intact; ZIP SHA-256 `4b4882618f0a592dfee96643d690a26fdf003099f74c6d7fb614e6f4eb971ddd` |
| `~/health-tribe-stage3-backend` | Preserved Worktree (Agent 4) | `e0ccb61` | `feature/stage3-dynamic-configuration` @ `567b4a3b114a7414891c656021392f1bb0b38131` | — | Preserved intact |
| `~/health-tribe-stage3-admin` | Preserved Worktree (Agent 4) | `3b9c131` | `feature/stage3-admin-configuration` @ `e71598c2759157787b7b53dec46bd0f933e2ad88` | — | Preserved intact |
