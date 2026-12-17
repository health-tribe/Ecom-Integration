# Partner Demo Walkthrough Runbook

Use this script for a smooth 10-minute partner demonstration once the Mac backend is running and the iPhone demo build is approved/installed.

---

## Pre-Meeting 60-Second Check

1. Confirm Mac & iPhone are on the same Wi-Fi network (`en0` IP = `192.168.1.16`).
2. Start the isolated demo backend (does **not** touch your QA UAT files):
   ```bash
   cd /Users/nirmalapanchole/health-tribe-partner-demo
   ./shopify/.venv/bin/python Health-Tribe-App-device-qa/qa_server/run_partner_demo_backend.py
   ```
   *(If port `8765` is currently occupied by your QA server, stop it first or follow `QA_BACKEND_START_STOP.md`.)*
3. Verify Mac & iPhone reachability:
   ```bash
   curl -s http://192.168.1.16:8765/health
   ```
4. Launch Health Tribe on iPhone and sign in as **Aarav Mehta (Partner Demo)**:
   - **Mobile:** `+91 99999 99998` (`9999999998`)
   - **OTP:** `123456`

---

## Live Partner Storyline (Recommended Order)

### 1. Discover & Partner Commerce (~2 min)
- Open **Discover** tab: highlight curated banners (*Fuel Your Next Move*, *Make Every Bite Count*) and products (*FORME Nutrition BCAA – Citrus Lime*, *FORME Protein Bar – Dark Chocolate Crunch*).
- Tap a product -> inspect variants/nutrition attributes -> open **Cart** (pre-loaded with 1× Protein Bar and Gold Coin discount active).
- Proceed through **QA Checkout -> UPI -> Verify Payment (QA Simulator)** to demonstrate instant coin credit (`1 Gold = 1,000 Silver = INR 1`) and new order creation.

### 2. Order Tracking -> Contextual Customer Care (~2 min)
- Open **Orders**: show multi-stage fulfilment (`Confirmed`, `Out for Delivery`, `Delivered`).
- Tap **Need Help / Customer Care** from `HT-DEMO-1002` (*Out for Delivery*) -> note pre-attached order & brand/partner context (`FORME Nutrition`) without retyping order numbers.
- Show **Help Centre** smart ML intent chips + **My Requests** (1 open agent reply + 1 resolved wallet ticket) + **Book Callback** showing approved IST windows (`09:00–12:00`, `12:00–15:00`, `15:00–18:00 IST`).

### 3. KliK Camera, **YAP** Voice & Saved Meals (~3 min)
- Open **KliK**: notice top inner tabs (**Run** first, then **Insights**, **Nutrition**, **Fitness**, **Vitals**) and the **`KliK it. YAP it. Track it.`** tagline on **KliK Nutrition Insights**.
- Tap **Camera Shutter**: capture a sample meal photo (routed to `qa_local_demo_simulator`) and inspect itemized calories/macros -> **Track Meal**.
- Tap **Mic / YAP Voice** (or **Nutrition -> Search Meals -> YAP Voice** card): point out the **YAP** pill, **`KliK it. YAP it. Track it.`**, and speak or type *"2 boiled eggs and 1 bowl oats"* -> review parsed macros and **Track** or test conversational correction (*"make it half portion"*).
- Open **Saved Meals** (*My Meals*): show 3 pre-seeded favourites (*Morning Masala Oats + 2 Boiled Eggs*, *Post-Run FORME BCAA + Protein Bar*, *Filter Coffee (Low Sugar)*) and demonstrate one-tap repeat tracking.
- Generate/open the **7-Day Meal Plan & Grocery List** and show interactive meal swap + grocery macro recalc.

### 4. Outdoor Running & Active Challenges (~2 min)
- Switch to the first inner tab in **KliK** -> **Run**: show outdoor running independent of any challenge, GPS overview, and the 2 seeded Bengaluru route histories (Cubbon Park 4.82 km, Indiranagar 3.45 km).
- Open **Challenges**: show *10K Daily Steps & Active Burn* (Day 6 streak) and *7-Day Protein & Meal Check-In* (Day 4 streak). Note clearly if asked: **Official running rewards remain intentionally disabled**.

### 5. Wallet & Membership (~1 min)
- Open **Wallet**: highlight `125 Gold` & `4,500 Silver` (`1 Gold = 1,000 Silver = INR 1`), transaction history filters (Gold/Silver & Earned/Spent), and **Silver Club** 5-day streak progress.

---

## Quick Recovery During Demo

- **If Wi-Fi drops:** Do not panic — **Run**, **Run History**, **Saved Meals**, **7-Day Nutrition Diary**, and **7-Day Meal Plan** continue functioning offline via Hive/SQLite and queue tracked meals automatically for later sync.
- **What requires Mac backend running:** Login OTP, Product Catalogue & Checkout, Order History refresh, Customer Care ticket submission/callbacks, KliK scan-food & YAP AI parse/chat, and Wallet balance refresh.
