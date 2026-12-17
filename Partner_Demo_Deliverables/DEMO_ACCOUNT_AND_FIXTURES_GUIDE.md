# Demo Account & Synthetic Fixtures Guide

All accounts and records below are **100% synthetic development/QA fixtures**. No real customer data, live Shopify stores, real Razorpay transactions, or production credentials are present.

---

## 1. Synthetic Partner Demo Customer Account

- **User ID:** `cust-partner-demo-1`
- **Full Name:** `Aarav Mehta`
- **Username:** `aarav_partner_demo`
- **Phone Login:** `+919999999998` (OTP: `123456`)
- **Email:** `demo@qa.healthtribe.local`
- **Masked Contact:** `•••• 9998` (`contact_ref`: `cref-partner-demo-1`)
- *(Note: Existing QA customer accounts `+919999999991` / `cust-demo-1` and `+919999999992` / `cust-demo-2` also continue to work without conflict.)*

---

## 2. Coherent Pre-Seeded Dataset for `cust-partner-demo-1`

### A. Nutrition, Meal History & Saved Meals
- **Daily Targets:** `2,100 kcal`, `130g Protein`, `210g Carbs`, `65g Fat`, `32g Fiber`.
- **7-Day Diary History (`partner_demo_ext_state.json` + `PartnerDemoSeeder` offline cache):**
  - Today + past 6 days populated across Breakfast, Lunch, Dinner, and Snacks (*Masala Oats Bowl*, *Boiled Eggs*, *Grilled Paneer Quinoa Bowl*, *Moong Dal Khichdi & Curd*, *FORME BCAA Citrus Lime*, *FORME Protein Bar Dark Chocolate Crunch*, *Filter Coffee Low Sugar*).
- **Saved Meals (`SavedMealsService` on-device):**
  1. `Morning Masala Oats + 2 Boiled Eggs` (Breakfast)
  2. `Post-Run FORME BCAA + Protein Bar` (Snacks)
  3. `Filter Coffee (Low Sugar)` (Breakfast)
- **Conversational History:** 1 pre-seeded **YAP** chat thread (`conv-demo-1`).

### B. Outdoor Running History (`RunChallengeStore` on-device)
- **2 General Outdoor Runs** (explicitly independent of challenges — no fabricated `challenge_id`):
  1. `demo-run-1`: Cubbon Park loop, `4,820 m`, `28m 14s`, `+24 m` elev, validated.
  2. `demo-run-2`: Indiranagar loop, `3,450 m`, `21m 05s`, `+16 m` elev, validated.

### C. Official Challenges & Policy State
- `chg-qa-steps-1` (**10K Daily Steps & Active Burn**): Active enrollment, Day `6/14`, `5` completed days, `5`-day streak.
- `chg-qa-nutrition-1` (**7-Day Protein & Meal Check-In**): Active enrollment, Day `4/7`, `3` completed days, `3`-day streak.
- **Official Running Rewards:** Explicitly **DISABLED** (`is_reward_enabled: false`).

### D. Wallet, Tribe Points & Silver Club
- **Conversion Rule:** Strictly **`1 Gold = 1,000 Silver = INR 1`** (`silver_per_gold: 1000`).
- **Balances:** `125 Gold Coins`, `4,500 Silver Coins`.
- **Filtered Ledger Transactions (`wtx-demo-1` .. `wtx-demo-4`):** Mix of `GOLD` / `SILVER` and `IN` / `OUT` entries matching BCAA order credit (`+20 Gold`), Silver Club bonus (`+500 Silver`), and checkout coin redemption (`-50 Gold`).
- **Silver Club Milestones:** `meal_days: 5`, `active_days_28: 9`, `consistency_earned: true`, `longest_active_streak: 5`.
- **Tribe Points Gamification:** `740` available / lifetime points, `5`-day streak.

### E. Discover Catalogue, Cart & Multi-Stage Orders
- **Catalogue:** Seeded from `qa_forme_demo.json` (`FORME Nutrition BCAA – Citrus Lime`, `FORME Protein Bar – Dark Chocolate Crunch`) + base QA catalogue (`CocoPure Electrolyte`, etc.) & marketing campaign banners.
- **Pre-loaded Cart:** `1 × FORME Nutrition Protein Bar – Dark Chocolate Crunch` with Gold Coin redemption toggled on.
- **3 Orders Across Distinct Stages:**
  1. `HT-DEMO-1003` (`CONFIRMED`): *HydraPeak Electrolyte Formula* (`partner-hydrapeak`, `₹699`)
  2. `HT-DEMO-1002` (`OUT_FOR_DELIVERY`): *FORME Protein Bar × 2* (`partner-forme`, BlueDart tracking `BD-QA-884120`, `₹238`)
  3. `HT-DEMO-1001` (`DELIVERED`): *FORME BCAA – Citrus Lime* (`partner-forme`, Delhivery tracking `DLV-QA-551902`, `₹1,149` + 50 Gold Coins)

### F. Customer Care Tickets & IST Callbacks
- **Ticket 1 (`DELIVERY`, `IN_PROGRESS`):** Linked to `HT-DEMO-1002` (`partner-forme`) with customer message + public agent reply ready to view in **My Requests**.
- **Ticket 2 (`REWARD`, `RESOLVED`):** Linked to `HT-DEMO-1001` (`partner-forme`) confirming Gold Coin credit.
- **Callback 1:** Scheduled within approved IST window linked to Ticket 1.

---

## 3. Pre-Existing Founder Interactive QA Files Preservation

Verified SHA-256 checksums before and after all demo builds and smoke tests:

| File | SHA-256 (Unchanged) |
|---|---|
| `qa_commerce_state.json` | `8cac814d88232e5cf13f5b4adb09afb3be637380d7964293b52a19164eae7439` |
| `qa_health_state.json` | `cfcd39fc71036e624ef90e845eae31012eb65618bd6877834a0278a8002b6824` |
| `qa_device_uat.db` | `82e8f090cdd28d963ea34e2588a0966e032b3f689268e85537c387d6eeac33da` |
| `qa_forme_demo.json` | `1400509a02181e394693ea67b009c46594eac8cc4f6fed71372d0c92b7377c4f` |
