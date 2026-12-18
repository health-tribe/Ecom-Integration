# REWARD ELIGIBILITY, 48-HOUR STATE MACHINE & WALLET LEDGER CONTRACT

## 1. Independent Per-Task Lifecycle

Each of the four Gulp setup tasks (`daily_goal`, `reminders`, `widget`, `alerts`) runs independently with server-authoritative UTC timestamps:

- **`NOT_CONFIGURED`** -> Task has not yet met activation prerequisites.
- **`ACTIVE`** -> Task prerequisite met (e.g., personal goal saved, reminders enabled, OS widget verified on device, or alerts enabled under an enabled campaign task). Qualification timer starts at `activated_at_utc` with deadline `eligible_at_utc = activated_at_utc + active_hours`.
- **`PENDING_VERIFICATION`** -> `server_now_utc >= eligible_at_utc`, configuration stayed continuous through the window, and final settlement is pending (either `rewards_payout_enabled == false`, missing final OS/widget verification, or awaiting settlement execution).
- **`EARNED`** -> Atomically settled into canonical `user_coin_wallets` + `coin_transactions` via `wallet_service.credit_wallet` under deterministic idempotent key (`gulp_hydration:{policy_version}:{task_code}:{user_id}`).
- **`INTERRUPTED`** -> User disabled/cleared the setting, revoked OS notification permission, or uninstalled/lost widget before `eligible_at_utc`. Re-enabling starts a fresh qualification window (cannot resume skipped hours).
- **`INELIGIBLE`** -> Platform/membership eligibility rule not met.
- **`EXPIRED`** -> Qualification window expired outside campaign dates.
- **`CAMPAIGN_DISABLED`** -> Task `enabled=false` or `feature_enabled=false` (as in `v1` default for `alerts`, where `alerts` shows `CAMPAIGN_DISABLED` cleanly without blocking alerts UX).

## 2. Non-Destructive Edit & Policy Pinning Rules

- **Timer Preservation on Valid Edits:** Changing an active parameter without disabling the feature (e.g., adjusting `daily_goal_ml` from `2000` to `2400` ml, or shifting reminder interval from `60m` to `90m` while reminders stay `true`) preserves `activated_at_utc` and `eligible_at_utc` so normal fine-tuning does not unfairly reset a user's progress.
- **Anti-Farming / One-Time Cap Guard:** Each task checks `max_awards_per_user` (default `1`) across `gulp_task_qualifications` and `gulp_reward_settlements`. Once `EARNED` / settled, toggling off and back on cannot re-earn the setup reward.
- **Policy Version Pinning:** Active qualifications pin `policy_id` / `policy_version`. Publishing `v2` via Maker-Checker (`test_48h_reward_settlement_concurrency_retry_and_maker_checker`) preserves `v1` pinned terms for already-active users and never mutates historical `coin_transactions`.

## 3. Financial Invariant & Concurrency Protection

- **Fixed Currency Invariant:** **`1 Gold = 1,000 Silver = INR 1`** — all settlement accounting uses integer Silver (`2000` Silver for `2` Gold illustrated in Figma), and Admin display switches between Silver and Gold without rounding drift.
- **Concurrent Settlement Safety:** `test_48h_reward_settlement_concurrency_retry_and_maker_checker` launches 4 concurrent `/api/hydration/rewards/evaluate` workers and verifies wallet balance increases strictly **once** (`+2000` Silver) via DB row locking & unique settlement constraint.
- **Failed Settlement Retry:** `test_failed_settlement_and_retry_recovery` verifies transient wallet failure records `FAILED` status cleanly and recovers via `POST /api/hydration/rewards/{task_code}/retry-settlement` without double credit.
- **Payout Governance Gate:** Seeded `v1` ships with `rewards_payout_enabled = false` (`alerts.enabled = false`) until Founder/Compliance approval flips the flag through Maker-Checker governance.
