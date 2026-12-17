# API & QA STATE CHANGE REGISTRY (MAC UAT CLOSURE)

**QA Server Repo Commit:** `adaca5484c8f8900f162a8f9389c5fe27db5e456` (`main`)  
**Flutter Client Commit:** `04073b01103e14dba60c3db45a353168c9f317f6` (`fix/p0-ai-quality-regression`)

---

## 1. Local QA API Endpoints Updated / Mounted (`unified_qa_extensions.py` & `discover_health_qa.py`)

| Endpoint | Method | Change Summary | Purpose |
|---|---|---|---|
| `/api/nutrition/diary` | `POST` / `GET` | Accepts nested `food_item` envelopes cleanly; deduplicates retries using `client_entry_id` | Fixes Part C double-tap duplicates & calorie total updates |
| `/api/nutrition/saved-meals` | `GET` / `POST` / `DELETE` | Account-scoped reusable meal template persistence separated from diary logging | Fixes Part C `My Meals` saving without duplicating logged meals |
| `/api/food/voice` | `POST` | Preserves regional Indian items (`Besan ki Roti`, `Gavar Sabji (Cluster Beans)`, `Dahi (Curd)`, `Dal`) and Devanagari/Hinglish/negation rules | QA fallback validation for Part A (note: upstream Gemini `503`) |
| `/api/health/sync-hub` | `POST` / `GET` | Persists `hrv_sdnn`, `sleep_stages`, `sleep_session_count`, `source_name`, `is_manual` | Supports Part E Apple Health / Health Connect multi-metric sync & provenance |
| `/api/health/vitals` & `/api/health/vitals/{vital_id}` | `POST` / `DELETE` | Returns **HTTP `403`** when manual mutations attempt to overwrite or delete synced (`is_manual=False` / `apple_health` / `health_connect` / `gps`) records | Enforces server-side Part E health integrity |
| `/api/challenges-v2/official/{id}/check-in` | `POST` | Returns **HTTP `400`** when invoked directly on `step` / `run` / `walk` official challenges | Enforces Part F verified-source challenge integrity |

---

## 2. Client Local Storage & State Additions (`04073b0`)

- `HealthProvider`: Account-scoped `_disabledSources` key in `SharedPreferences` tracking toggled off/on connected health sources (`Apple Health`, `Health Connect`, wearables/apps).
- `MealPlanningEngine`: Versioned saved meal plan & consolidated grocery library persistence (`savePlanToLibrary`, `listSavedPlans`, `saveGroceryList`, `loadSavedGroceryList`), storing `targetDailyCalories` and slot `portionSize`.
- `NutritionService`: Observable `diaryRevision` & `pendingMealsRevision` notifiers for immediate cross-screen refresh.
- Protected QA databases/fixtures (`qa_device_uat.db`, `qa_commerce_state.json`, `qa_forme_demo.json`) untouched and SHA-256 verified.
