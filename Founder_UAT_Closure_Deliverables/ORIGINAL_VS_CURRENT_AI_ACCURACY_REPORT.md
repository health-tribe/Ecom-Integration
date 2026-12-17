# ORIGINAL VS CURRENT AI ACCURACY REPORT (PART A)

**Flutter Commit:** `04073b01103e14dba60c3db45a353168c9f317f6` (`fix/p0-ai-quality-regression`)  
**QA Server Commit:** `adaca5484c8f8900f162a8f9389c5fe27db5e456` (`main`)

---

## 1. Root Cause of Founder-Observed Meal Regression

Founder real-device input:
> `"Besan ki roti, dahi, 1 katori daal, and gavar sabji"`

Observed defective output prior to closure:
- `Besan ki roti` -> silently substituted with `Whole wheat roti`
- `Gavar sabji` -> silently substituted with `Mixed vegetable sabji`
- `Dahi` -> omitted completely from logged items
- `1 katori daal` -> kept as generic `Dal`

Root causes traced across the end-to-end chain (`AppSpeechService` -> `KlikPromptOptimizer` -> `/api/food/voice` or QA parser -> catalogue lookup -> nutrition calculation):
1. **Over-aggressive prompt token compression in Stage 1B:** `KlikPromptOptimizer` stripped explicit **anti-substitution** (never map bespoke Indian flours/vegetables such as `besan ki roti`, `gavar sabji`, `jowar bhakri` to generic wheat roti / mixed veg) and **anti-omission** (every explicitly stated accompaniment such as `dahi`, `raita`, `chutney`, `buttermilk` must remain an itemized food entry or trigger clarification).
2. **Regional Indian dish vocabulary gap in QA extraction/catalogue (`unified_qa_extensions.py`):** The local QA fallback parser/catalogue matched coarse keywords (`roti`, `sabji`, `dal`) before specific regional compounds (`besan ki roti`, `gavar sabji` / cluster beans) and skipped standalone dairy sides (`dahi`).

---

## 2. Three-Stage Architectural Comparison

| Dimension | Stage 1B Prompt State | Closure State (`04073b0` / `adaca54`) | Classification |
|---|---|---|---|
| **Anti-Substitution Rule** | Dropped during token minimization | Explicitly restored in `buildCanonicalRestoredPrompt()` & `buildOptimizedPrompt()`: preserve flour/grain & regional sabzi identity (`Besan ki Roti != Whole wheat roti`, `Gavar Sabji != Mixed vegetable sabji`) | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| **Anti-Omission Rule** | Missing explicit accompaniment retention | Every user-named dish/side (`Dahi`, `Curd`, `Dal`) is retained or surfaced for clarification rather than dropped | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| **Language Scope** | Prompt text varied across callers | Standardized to `"English, Hindi, and Hinglish (including Devanagari)"` across client & QA rules | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| **Model Configuration** | `gemini-flash-latest` | Retained `gemini-flash-latest` (zero unapproved model upgrades, zero embedded keys in Flutter) | `IMPLEMENTED_AND_AUTOMATED_TESTS_PASSED` |
| **Live Upstream Gemini** | Tested against mocked/offline or older run | Direct `:generateContent` check (`task-4397`, key len `39`) returned HTTP `503 Service Unavailable` | `PENDING_LIVE_GEMINI_API_AVAILABILITY` |

---

## 3. Canonical Backend Gaps Queued for Windows Team

1. **`canonical_repositories/backend/routers/nutrition.py` (`/parse-voice`, `/scan-food`):** Ensure canonical Gemini system prompt mirrors the anti-substitution and anti-omission constraints and catalogue normalization does not downgrade regional Indian items into generic wheat/mixed-veg items (`PENDING_CANONICAL_BACKEND`).
2. **Live Gemini Health Verification:** Re-run the physical iPhone voice/camera test once Google's `generativelanguage` endpoint recovers from `503 Service Unavailable` (`PENDING_LIVE_GEMINI_API_AVAILABILITY` + `PENDING_FOUNDER_UAT`).
