# Dynamic Widget Configuration & Multi-Instance Specification

**Date:** 2026-12-15  
**Scope:** Reusable configuration, placeholders, time-based scheduling, mascot management, multi-instance storage, and offline/account safety.

---

## 1. Layered Configuration Architecture

Separate widget data into 7 distinct layers (never duplicating UCGE business rules):
1. **Widget Template:** `running_small`, `running_medium`, `meal_small`, `meal_medium` (colours, typography, layout rules).
2. **Official Challenge Config:** Authoritative `challengeId`, `durationDays`, `targetMeters` / `mealTarget`, `activityCode` (`RUNNING_DISTANCE`, `NUTRITION_DIARY`, etc.) from UCGE / `OfficialChallengeOverview`.
3. **Account-Specific Activity Progress:** Canonical metres (`int`), `mealsLogged` (`int`), `completedDays` (`List<int>`), `streakDays` (`int`, genuine consecutive days only), `syncStatus` (`localSaved`, `syncPending`, `synced`, `rejected`).
4. **Native Widget Instance Preferences:** Keyed by `widgetInstanceId` (`appWidgetId` on Android, WidgetKit configuration ID on iOS), storing `accountId`, `challengeId`, `enrollmentId`, `activityCode` (explicitly chosen for combined challenges!), and `configVersion`.
5. **Cached Rendering Snapshot:** Versioned JSON (`schemaVersion: 2`) written to `HomeWidget` (`App Group` on iOS, `SharedPreferences` on Android) with `accountId` + `sessionEpoch` guard.
6. **Dynamic Motivational Content:** State + time-of-day resolved message with bundled offline fallback.
7. **Mascot & Asset References:** Canonical bundled fallback asset IDs + optional validated remote asset paths.

---

## 2. Dynamic Text Placeholders & Formatting Rules

| Placeholder | Source | Canonical Unit / Type | Formatting & Safety Rule |
|---|---|---|---|
| `{challenge_name}` | `DiscoverChallenge.title` | `String` | Max 1 line ellipsis; fallback `'Run your way'` / `'KliK Your Meal'` |
| `{current_day}` | UCGE / `runDayIndex` | `int` (`>= 1`) | Clamped `1..totalDays` |
| `{completed_days}` | `RunDailyProgress` / UCGE | `int` (`>= 0`) | Never exceeds `totalDays` |
| `{total_days}` | Challenge config | `int` (`>= 1`) | Do not hardcode 10 or 30; read from config |
| `{remaining_days}` | `max(0, totalDays - completedDays)` | `int` | Never negative; singular/plural `'1 day'` vs `'$n days'` |
| `{progress_percent}` | `(current / target * 100).clamp(0, 100)` | `int` (`0..100`) | Guard `target <= 0`, `NaN`, `Infinity` -> `0` |
| `{distance}` | `RecordedRun.meters` / UCGE | `int` metres -> `km` | Display `m` if `< 1000 m`, else `km` (`(m/1000).toStringAsFixed(1)` or `2`) |
| `{target_distance}` | Challenge config | `int` metres -> `km` | Never hardcode `15 km`; display exact configured target |
| `{remaining_distance}` | `max(0, targetMeters - currentMeters)` | `int` metres | Must agree with `{target_distance} - {distance}` (`clamp >= 0`) |
| `{meals_logged}` | `LocalMealChallengeStore` / UCGE | `int` (`>= 0`) | Canonical KliK meal count; never duplicate records |
| `{meal_target}` | Challenge config | `int` (`>= 1`) | Support `1, 2, 3, 4, 5+` configurable meals (never assume 3) |
| `{remaining_meals}` | `max(0, mealTarget - mealsLogged)` | `int` | Singular/plural `'1 meal'` vs `'$n meals'` |
| `{next_meal}` / `{meal_type}` | Meal slot config | `String?` | Only show Breakfast/Lunch/Dinner when slot config exists |
| `{streak}` | Consecutive completed days | `int` (`>= 0`) | **Never** display `currentDay` as `{streak}`; hide flame if `streak == 0` |

---

## 3. Time-Based Content & Priority Rules

- **Progress Overrides Schedule:** If daily running or meal target is already met (e.g., at 7 AM), evening/dinner reminders are suppressed and replaced by celebratory completion copy (`Goal achieved!`, `All logged!`).
- **Quiet Hours (`21:00–07:00` device local):** Hold non-urgent wind-down state (`See you tomorrow`); no background network polling.
- **OS Refresh Reality:** Android `updatePeriodMillis` (`>= 30 min`) and iOS WidgetKit `TimelineProvider` budgets are best-effort; immediate updates happen via `HomeWidget.updateWidget` / `WidgetCenter.reloadTimelines` on local save, sync completion, and auth changes.

---

## 4. Multi-Instance Migration & Account Safety

- **Backward-Compatible Keys:** Keep `run_your_way_widget_v1`, `klik_meal_widget_v1`, and `challenge_streak_widget_v1` as default/legacy fallbacks while introducing per-instance keys `widget_instance_<id>_v2` (Android `appWidgetId` / iOS `WidgetConfiguration` ID).
- **Combined Challenges:** Challenges containing both `RUNNING_DISTANCE` and `NUTRITION_DIARY` must prompt explicit activity selection in `WidgetSetupScreen` instead of silently defaulting to meal-only (`step_challenge_widget.dart:84-90`).
- **Account & Privacy Safety:** On logout or account switch, increment `sessionEpoch` and clear all `widget_instance_*_v2` and legacy snapshots immediately. Never render raw GPS coordinates, routes, selfies, meal photos, or PII on home-screen widgets.
