# Context Summary (`CONTEXT.md`)

- **Project:** Health Tribe Mobile App Engagement Integration (`V0.4.2`, frozen — corrected for `INT-01`–`INT-08`)
- **Worktree:** `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` (`feat/engagement-v042-integration` @ `148e1ac` + integration changes)
- **Frozen Standalone Package:** `packages/healthtribe_engagement/` (`0.4.2`, `93/93` SHA-256 checksums intact, `85/85` tests)
- **Corrections Applied & Verified:**
  - `INT-01`: Removed `upcoming_rewards` false-positive claimability; requires explicit claimable status + authoritative ID and separates challenge/rule/claim IDs.
  - `INT-02`: Enforced strict cart (`/checkouts/active`) vs checkout (`/checkouts/{checkout_id}`) route revalidation without ever passing a cart ID as a checkout ID.
  - `INT-03` & `INT-07`: Required explicit `checkout` key even when `active == false`; failed closed on malformed or contradictory checkout payloads.
  - `INT-04`: Ran complete baseline vs final analyzer (`5` issues == `5` baseline) and full regression suite (`0` new failures; `16/16` integration tests passing).
  - `INT-05`: Mapped category-specific `ReminderPreferences` & `MealReminderSettings` to per-domain mutes (`Domain.comeback`, `challenge`, `wallet`, `health`).
  - `INT-06`: Explicitly documented pre-existing UCGE `100` vs Commerce/Wallet `1,000` Silver-to-Gold discrepancy without altering financial logic.
  - `INT-08`: Preserved distinct `challengeId` and reward `eligibilityId` end-to-end via `HostRewardContextStore` + `HostPayloadEnrichingDriver`; never substitutes reward UUIDs for `challengeId`.
- **Remaining Work:** Exclusively authenticated local backend verification (`192.168.1.15:8000`) and physical Android/iOS device testing when available. Master flag remains **disabled (`false`)**.
