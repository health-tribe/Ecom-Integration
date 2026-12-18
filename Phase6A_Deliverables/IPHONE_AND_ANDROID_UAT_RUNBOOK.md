# IPHONE & ANDROID UAT RUNBOOK — PHASE 6A

**Important Policy Notice:** No remote pushes, AWS writes, production notifications, live commerce order mutations, or unapproved physical iPhone installations were performed.

## 1. Pre-Conditions
- Backend (`canonical_repositories/backend`) running on local LAN (e.g. `http://<LAN_IP>:8891`) with Phase 6B migration `20261218_06` applied and at least one published recommendation policy (`GET /api/recommendations/config` returning `master_enabled: true` for test account).
- Build with:
  - **Live Backend Mode:** `--dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://<LAN_IP>:8891 --dart-define=REC_DATA_MODE=live_api`
  - **Offline UX Fixture Validation Mode (non-prod only):** `--dart-define=FLAVOR=dev --dart-define=REC_DATA_MODE=dev_fixtures`

## 2. iPhone UAT Checklist (Physical Device & Simulator)
1. **Saved Nutrition Access (KliK + Nutrition Diary):**
   - Sign in as Test User A -> scroll to bottom of **KliK -> Your Insights** (`Saved nutrition` card appears after `KliK Nutrition Insights`; Nutrition/Fitness/Health summary cards remain untouched).
   - Open **MY MEALS**, **MY MEAL PLAN**, **GROCERY LIST**, confirm back arrow returns cleanly to KliK.
   - Open **Nutrition Diary**, scroll below daily entries, verify identical **Saved nutrition** card opens the exact same 3 libraries and reflects newly saved items immediately.
2. **Offline, Pending Sync & Retry Sync:**
   - Enable Airplane Mode -> save a custom meal (`MY MEALS`) and a weekly plan (`MY MEAL PLAN`) + grocery list (`GROCERY LIST`). Confirm warm amber pending-sync banner appears without losing data and without creating Food Diary rows or XP/wallet changes.
   - Disable Airplane Mode -> tap **Retry sync** and verify transition to `Synced` across libraries.
   - Switch to User B -> verify User A's meals, plans, grocery lists, and hidden recommendation categories are completely isolated.
3. **Meal Planning V2 Regression & Exports:**
   - Open 7-Day Meal Plan -> verify Day 1..7 tabs + All 7 days toggle + single-slot meal replacement -> verify `Recalculated` tags on Grocery List -> verify PDF preview, native Share Sheet, WhatsApp UTF-8 export contain zero PII/medical conditions.
4. **Contextual Recommendations & Transparency (Placements A–E):**
   - **Nutrition Insights:** Open -> confirm non-diagnostic banner (`"Incomplete logs are not a diagnosis or proof of deficiency."`).
   - **Grocery List:** Confirm `"Shop items from your list"` renders separately below ingredient checklist; view a product -> verify checklist completion count does NOT change and no item is auto-added to cart.
   - **YAP Chat:** Verify `Explore nutrition products` button in Start Chat & Meal Ideas; verify typing `"Besan ki roti, dahi, 1 katori daal aur gavar sabji"` still logs all 4 dishes cleanly without substitution or hijacking.
   - **Active GPS Protection:** Start a **Run** (`RunTrackingPage`) and **Trek** (`TrekTrackingScreen`) -> verify **0** commercial recommendations appear during active tracking; finish run -> verify post-run summary shows policy-gated `Post-activity categories` card.
   - **Feedback & Preferences:** Dismiss a card via **Not interested / Hide category** -> open **Preferences** (`tune` icon) -> confirm category listed under **Hidden categories** and test **Restore** + **Personalised suggestions** OFF toggle.

## 3. Android UAT Checklist (When SDK/Gradle Configured)
- Verify Android emulator / device environment (`ANDROID_HOME`, platform SDK, Gradle) is provisioned before running `flutter build apk --debug --dart-define=FLAVOR=dev --dart-define=API_BASE_URL=http://<LAN_IP>:8891`.
- Repeat Sections 2.1–2.4 plus verify TalkBack / font scaling (`1.3x`) shows zero RenderFlex overflows on `RecommendationCard` and `SavedNutritionAccessCard`.
