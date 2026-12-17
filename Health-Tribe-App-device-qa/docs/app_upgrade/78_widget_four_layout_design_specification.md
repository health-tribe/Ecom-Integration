# Phase W1 — Four Primary Widget Layout Design Specifications

**Date:** 2026-12-15  
**Targets:** `R-S` (Running 2×2 / `systemSmall`), `R-M` (Running 4×2 / `systemMedium`), `M-S` (Meal 2×2 / `systemSmall`), `M-M` (Meal 4×2 / `systemMedium`).

---

## 1. Visual Identity & Mascot States

- **Running Theme (`R-S`, `R-M`):** Background Health Tribe Green (`#05A64B` / `#0EAC57`), primary text `#FFFFFF`, progress fill `#FACC15` (yellow), progress track `#6EE7B7` (light green), mascot `mascot_run_kettlebell__12284_25518` (preserve aspect ratio, never crop handle/feet), flame icon only when `streak > 0`.
- **Meal Theme (`M-S`, `M-M`):** Background Turquoise-to-Mint gradient (`#34E8C4` → `#B8F7E8`), primary text dark navy `#111827` (high contrast — never white on light mint!), progress fill `#F97316` (orange), progress track `#CBD5E1` (light slate/track), mascot `mascot_meal_widget__12004_5235` (blue meal mascot with yellow cap), meal/camera icons only (never running shoes or `km`).
- **Mascot States (`PROPOSED`):** `ready`, `encouraging`, `running`, `eating`, `happy`, `celebrating`, `resting`, `waiting_for_sync` — backed by bundled local assets with optional validated remote override.

---

## 2. Layout Specifications

### WIDGET R-S — Running Small (Android `2×2` / iOS `systemSmall`)
- **Top:** Large distance headline (`3.0 / 15 km` or `1.5 / 3 km`, `tabularFigures`, max 1 line `minimumScaleFactor(0.8)`).
- **Below Headline:** Rounded horizontal progress bar (yellow fill on light green track).
- **Middle-Right:** Short motivational text (`Great start!`, `Halfway there!`, max 2 lines).
- **Bottom-Left:** Yellow running kettlebell mascot (aspect-fit, clear of text/badges).
- **Bottom-Right:** White pill badge showing genuine `{streak}-day streak` (with flame icon when `streak > 0`) OR `Day {current_day} of {total_days}` (no flame if `streak == 0`).
- **Tap:** Opens active `RunTrackingPage` if running, else `RunChallengePage` / challenge overview.

### WIDGET R-M — Running Medium (Android `4×2` / iOS `systemMedium`)
- **Left Column (~38% width):** Yellow running kettlebell mascot (aspect-fit, safe padding).
- **Right Column (~62% width):**
  - Large distance metric (`3.0 / 15 km`)
  - Contextual motivational text (`Every step counts!`)
  - Horizontal milestone strip (sliding window up to 7–10 days for longer challenges; completed days highlighted, current day ring-highlighted, trophy icon at final milestone)
  - Footer pill: `Day {current_day} of {total_days}` + optional genuine `{streak}-day streak` flame badge.

### WIDGET M-S — Meal Small (Android `2×2` / iOS `systemSmall`)
- **Top:** Large meal headline (`2 / 3 meals` or `12 / 30 days`, dark navy `#111827`, max 1 line).
- **Below Headline:** Rounded horizontal progress bar (orange `#F97316` fill on light track).
- **Middle-Right:** Short meal motivational text (`One more to go!`, `Keep it up!`).
- **Bottom-Left:** Blue meal mascot with yellow cap (aspect-fit).
- **Bottom-Right:** White pill badge showing genuine `{streak}-day streak` or `Day {current_day} of {total_days}`.
- **Tap:** Opens KliK meal challenge / camera log.

### WIDGET M-M — Meal Medium (Android `4×2` / iOS `systemMedium`)
- **Left Column (~38% width):** Blue meal mascot with yellow cap (aspect-fit).
- **Right Column (~62% width):**
  - Large meal metric (`2 / 3 meals` or `12 / 30 days`, dark navy `#111827`)
  - Motivational text (`One more meal to go!` / `You're building a habit!`)
  - Dynamic orange progress bar OR configurable meal-slot chips (only show Breakfast/Lunch/Dinner when challenge config defines those slots; support `1, 2, 3, 4, 5+` targets)
  - Action pill: `Log Meal` (camera/meal icon, deep-linking to `healthtribe://camera`) or `View Progress`.
