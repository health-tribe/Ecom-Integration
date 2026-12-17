# HINDI, HINGLISH & DEVANAGARI FOOD RECOGNITION RESULTS

**Files Verified:**
- `canonical_repositories/app/lib/core/services/klik/klik_prompt_optimizer.dart`
- `canonical_repositories/app/test/founder_uat_closure_test.dart`
- `canonical_repositories/app/test/p0_ai_quality_regression_test.dart`
- `Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py`
- `qa_tools/tests/test_founder_uat_closure.py`
- `qa_tools/tests/test_ai_quality_regression.py`

---

## 1. Mandatory Founder Meal & Multilingual Normalization Cases

All automated cases below were verified after the final code edit inside `founder_uat_closure_test.dart` (`91/91` combined Flutter run) and `test_founder_uat_closure.py` / `test_ai_quality_regression.py` (`6/6` targeted QA E2E run).

| Case ID | Spoken / Input Text | Expected Preservation Behaviour | Automated QA Result | Live Gemini / iPhone Hardware Status |
|---|---|---|---|---|
| `FOOD-REG-01` | `Besan ki roti, dahi, 1 katori daal, and gavar sabji` | Preserve 4 distinct items: `Besan ki Roti`, `Dahi (Curd)`, `Dal` (1 katori), `Gavar Sabji (Cluster Beans)`; zero substitution to `Whole wheat roti` / `Mixed vegetable sabji`; zero omission of `Dahi` | **PASS** (Flutter & QA backend) | `PENDING_LIVE_GEMINI_API_AVAILABILITY` (`503`) / `PENDING_FOUNDER_UAT` |
| `FOOD-DEV-01` | `आज मैंने 2 बेसन की रोटी, 1 कटोरी दाल, गवार सब्जी और दही खाया` | Devanagari characters preserved cleanly; 4 items extracted with quantities intact | **PASS** (Flutter & QA backend) | `PENDING_LIVE_GEMINI_API_AVAILABILITY` (`503`) / `PENDING_FOUNDER_UAT` |
| `FOOD-NEG-01` | `Actually 2 besan ki roti नहीं, 1 besan ki roti और dahi` | Negation/edit marker preserved (`1` qty retained, `dahi` retained) | **PASS** (Flutter speech normalization + QA E2E) | `PENDING_FOUNDER_UAT` |
| `FOOD-AMBIG-01` | Unrecognized / uncertain regional dish phrase or blurry non-food context | Prompt instructs clarification instead of hallucinating nutrition | **PASS** (`KlikPromptOptimizer` + P0 suite) | `PENDING_LIVE_GEMINI_API_AVAILABILITY` |

---

## 2. Safeguards Applied

- Prompt generation explicitly states `"English, Hindi, and Hinglish (including Devanagari)"` (`klik_prompt_optimizer.dart`).
- Regional food rules preserve grain type (`Besan`, `Jowar`, `Bajra`, `Ragi`) and specific vegetable names (`Gavar`, `Bhindi`, `Lauki`, `Tinda`) separately from generic wheat/mixed-veg fallback entries.
- No fake clinical claims or fabricated macros when live Gemini inference is unavailable.
