# Phase 6B — Saved Nutrition Persistence Verification

## Verified Capabilities Across Saved Meals, Meal Plans & Grocery Lists

| Requirement | Implementation | Verified Behavior |
|---|---|---|
| **Authenticated Ownership** | `get_current_user` + `resolve_canonical_user_id` + `get_linked_user_ids` | Untrusted `account_id` mismatched with authenticated identity rejected with `HTTP 403`. Cross-account reads/edits rejected (`404`/`403`). |
| **Multiple Saved Plans & Linked Grocery Lists** | `nutrition_meal_plans` (`UNIQUE (user_id, plan_id)`) + `nutrition_grocery_lists` (`UNIQUE (user_id, plan_id, plan_version)`) | Supports multiple plans per user and version-bound grocery lists per `(plan_id, plan_version)`. |
| **Persistent Grocery Checklist State** | `_normalize_grocery_categories` + `PATCH /api/nutrition/grocery-lists/{plan_id}/checklist` | Persists `item_id`, `checked`, and `confirmed` cleanly across devices and restarts. |
| **Stable Identifiers & Idempotency** | `submission_id` / `client_key` + `request_fingerprint` + `pg_advisory_xact_lock` | Replays with identical `(submission_id, payload)` return `idempotent_replay: true`; conflicting payloads return `409 Conflict`. |
| **Optimistic Version Control & Conflict Handling** | `version` + `expected_version` on `saved-meals`, `meal-plans`, and `grocery-lists` | Stale `expected_version` returns `409` with `latest_*` payload for client reconciliation. |
| **Offline Retry & Cross-Device Sync** | Idempotent `submission_id` + `sync_state='synced'` + `updated_at` | Concurrent retries produce strictly 1 row; cross-device pulls return latest version. |
| **Confirmed vs Draft State** | `nutrition_meal_plans.is_confirmed` + safety calorie bounds `[1200..4000]` | Draft plans and confirmed plans persisted cleanly without creating diary entries. |
| **Recalculation After Meal Swaps** | `recalculate_grocery_list=true` on `POST /api/nutrition/meal-plans` & `POST /api/nutrition/grocery-lists/recalculate` | Recomputes ingredients for new `plan_version`, preserves `checked` state for unchanged items, flags new/changed items with `recalculated: true`. |
| **Deletion & Cancellation** | `DELETE /api/nutrition/saved-meals/{id}`, `DELETE /api/nutrition/meal-plans/{plan_id}`, `DELETE /api/nutrition/grocery-lists/{plan_id}` | Clean soft-delete / cancellation (`is_cancelled = TRUE`, `deleted_at = now()`). |
| **Zero Side-Effects** | Isolated tables (`nutrition_saved_meals`, `nutrition_meal_plans`, `nutrition_grocery_lists`) | Zero inserts into `nutrition_diary`, `challenge_activity_logs`, `user_xp_accounts`, `coin_transactions`, or `commerce_orders`. |
