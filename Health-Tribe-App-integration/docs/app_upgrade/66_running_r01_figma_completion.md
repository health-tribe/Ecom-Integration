# Running Challenge — R01 Figma Completion (Step 3B.5)

**Date:** 2026-12-15  
**References:** `running_reference_overview__11808_2533.png`, `running_reference_summary__11808_2553.png`, `running_reference_share__11808_2557.png`, `running_reference_collage__11811_2876.png`.  
**Files:** `lib/features/challenges/presentation/widgets/run_r01_widgets.dart`, `lib/features/challenges/presentation/screens/run_challenge_page.dart`.

---

## 1. Implemented R01 Components

- **`RunOverviewHero`:** Light yellow `#FFFBDE` hero with `mascot_run_kettlebell__12284_25518.svg`, `Run your way` heading, duration pill (`10 days`), goal pill (`runChallengeGoalMeters` = `1 m` maintained for initial founder testing; `15 km` in isolated design preview fixtures only), and nullable `joinedCount` (no fake `20 Joined` in live production UI).
- **`RunProductOfferCard`:** Inline expandable green/white product offer matching Figma collapsed & expanded states (`View Offer` / `Hide Offer`, `PRODUCT OFFER`, `SupeWhey Protein`, price/MRP, `How to Earn Reward`, yellow rewards panel, gated `Commit Now`). In production without an active sponsored backend offer (`offer == null`), renders a clean non-promotional challenge card with zero fake prices, cashback, or coins.
- **`RunChallengeStatusCard`:** Green `#0EAC57` status card with Kettlebell mascot, `CHALLENGE STATUS`, completed/target distance (`tabularFigures`), segmented progress bar, `Day X of N · Y to go`, and `Local progress` vs `Confirmed` distinction.
- **Running Timeline & Day History (`_dayCell` & `_openHistory`):** 5-column timeline with selfie thumbnails / route indicators, and day detail listing all runs for that day with stats, selfies, route previews, publication status (`Posted to Discover` / `Pending publication` / `Private`), `Review sharing`, and `Retry failed publication`.
