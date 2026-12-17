# Known Limitations & Simulated vs Live Feature Classification

This document clearly distinguishes which Partner Demo capabilities run on real local code/on-device engines vs isolated QA simulators, and lists known boundaries.

---

## 1. Feature Execution Mode Classification

| Journey / Module | Execution Mode | Simulation Disclosure |
|---|---|---|
| Flutter Navigation, Routing, UI & Responsive Screens | **Live Local Code** | Real Flutter code merged cleanly (`main` + Run/GPS + KliK AI/ML + Discover + Support). |
| Physical GPS Recording, Route Map, Auto-Pause & Hive Repair | **Live On-Device Engine** | Real `RunChallengeStore` + `geolocator` + Hive route persistence on iPhone. |
| Saved Meals Library, One-Click Repeat, 7-Day Meal Plan & Trends | **Live Local Engines** | Real `SavedMealsService`, `NutritionTrendEngine`, `MealPatternEngine`, `MealPlanningEngine`. |
| Care Intelligence Classifier, Top-5 CTAs & Urgent P0 Escalation | **Live Shared On-Device / Reference Engine** | Uses real shared Care Intelligence + Customer Support policy engine against local QA SQLite DB. |
| Wallet Conversion & Ledger Filtering | **Local QA Reference Backend** | Enforces exact `1 Gold = 1,000 Silver = INR 1`; demo balances & transactions live in isolated `partner_demo_state/`. |
| Discover Catalogue, Banners, Cart & Order History | **Local QA Commerce Backend** | Seeded FORME Nutrition (`BCAA`, `Protein Bar`) & HydraPeak items via `qa_forme_demo.json`; zero live Shopify calls. |
| Checkout & Payment Verification | **Explicit QA Simulator** | Uses `Razorpay QA Simulated` endpoint (`/verify-payment`) — zero live Razorpay charges or refunds. |
| KliK Food Scan (`/scan-food`), YAP Voice Parse (`/parse-voice`) & YAP Chat (`/chat`) | **Explicit QA Simulator (`qa_local_demo_simulator`)** | Deterministic structured estimates tailored for demo items; live Gemini API credentials are intentionally excluded from local QA builds. On-device iOS Speech-to-Text & Camera/ML Kit hardware run natively when tapped on iPhone. |
| OTP Sign-In (`+919999999998` / `123456`) | **Synthetic QA Auth** | Maps only to synthetic `cust-partner-demo-1` inside local QA server; refused if `HT_ENV`/`FLAVOR` is `prod`/`staging`. |
| Push Notifications & SMS OTP | **Disabled in Demo** | Zero real SMS or push alerts sent externally. |
| Official Running Rewards | **Disabled by Policy** | `is_reward_enabled: false` strictly enforced; challenge progress works cleanly for Steps & Meal challenges. |

---

## 2. Known Limitations

1. **Physical iPhone Install Pending Founder Confirmation:** The freshly built `Runner.app` (configured with `http://192.168.1.16:8765`) is ready on Mac and **not yet installed** onto `Admin’s iPhone` (`00008120-000A4D2036C3A01E`) to protect your existing installed app & local device data until you approve.
2. **Mac Wi-Fi IP Binding (`192.168.1.16`):** If the partner meeting uses a different Wi-Fi hotspot (different Mac LAN IP), either run flutter directly (`flutter run --dart-define=API_BASE_URL=http://<NEW_IP>:8765 ...`) or rely on the documented offline features (Run, Run History, Saved Meals, 7-Day Diary/Plan).
3. **Full Canonical Consolidation Deferred:** Post-demo canonical Windows backend, Web Admin host merge, and full `htt-flutter` reconciliation are intentionally deferred to the dedicated follow-up prompt.
