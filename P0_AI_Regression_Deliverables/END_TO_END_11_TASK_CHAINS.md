# END-TO-END 11 AI TASK CHAINS

For every original and newly introduced AI capability, this document documents the actual verified 8-stage execution chain in `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ `6f0deee`), `canonical_repositories/backend`, and `Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py` (`:8765`):

> **User input → ML validation → Task routing → Prompt / Engine selection → Inference → Structured response → Conversational UI → User confirmation & persistence**

---

### Task 1 — Image-Based Food Identification
1. **User input:** Meal photograph captured in `full_camera_screen.dart` or nutrition chat camera picker.
2. **ML validation:** `SharedMlHub.validateFoodImage` runs blank/blur check + on-device ML Kit image labeling + object detection (`0.50` confidence threshold) producing 3 outcomes: `clearlyNonFood` (rejected before upload), `ambiguousNeedClarification` (recapture prompt for empty plate/bowl/cup/blur), or `validFood`.
3. **Task routing:** Only `validFood` proceeds to `NutritionService` -> `POST /api/nutrition/scan-food`.
4. **Prompt / Engine:** Canonical `routers/nutrition.py` executes `SCAN_FOOD_PROMPT` (`AI_NUTRITION_PROMPT_VERSION = "scan-food-v1"`); local QA prepares `KlikPromptOptimizer.buildCanonicalRestoredPrompt` spec.
5. **Inference:** Canonical server calls `gemini-flash-latest`. Local QA (`:8765`) calls `gemini-flash-latest` when `GEMINI_API_KEY` is configured or returns honest `error="inference_unavailable"` (`requires_gemini_key: true`) without guessing food.
6. **Structured response:** JSON meal items, portion sizes, macros, `confidence`, `needs_clarification`, or `{"error":"not_food"}`.
7. **Conversational UI:** `VoiceLoggingSheet` / review sheet renders detected items, confidence, clarification prompt, or non-food rejection banner.
8. **User confirmation & persistence:** User edits/confirms items before explicit `saveMealBatch` persistence (`KlikSessionGuard` verified).

### Task 2 — Voice-Based Food Tracking
1. **User input:** Spoken audio in English, Hindi, or Hinglish (e.g., `"2 rotis and 1 bowl dal"`, `"aadhi katori poha"`).
2. **ML validation:** `AppSpeechService` / `HostSpeechToTextAdapter` checks microphone/speech permissions and enforces `en_IN` locale resolution; filters empty/noise transcripts before backend submission.
3. **Task routing:** `VoiceLoggingSheet` submits transcript to `POST /api/nutrition/parse-voice` (when not an edit/question/local-intent shortcut).
4. **Prompt / Engine:** Canonical `routers/nutrition.py:1351-1365` voice extraction prompt; local QA `qa_deterministic_parser` when `GEMINI_API_KEY` is unset.
5. **Inference:** Canonical `gemini-flash-latest` or QA deterministic parser handles multi-item Hindi/Hinglish/fractional quantities and rejects non-food utterances with `no_food_detected`.
6. **Structured response:** Array of structured `FoodItem` objects (`name`, `quantity`, `unit`, `calories`, macros) or explicit error/clarification.
7. **Conversational UI:** `VoiceLoggingSheet` displays parsed draft items with editable portions and clarification messages.
8. **User confirmation & persistence:** Explicitly logged only after user confirmation via idempotent `saveMealBatch` with YAP branding.

### Task 3 — Text-Based Food Tracking
1. **User input:** Typed food entry or specific nutrition question (e.g., `"How much protein is in 2 rotis and dal?"` or `"Suggest high-protein additions for my poha"`).
2. **ML validation:** `KlikPromptOptimizer.sanitizeUserInput` strips unsafe control characters / prompt injection markers.
3. **Task routing:** `KlikChatRouter.classifyIntent` preserves food-specific questions under `KlikChatIntent.mealTracking`; `VoiceLoggingSheet` `isQuestionOrCoaching` recognizes English & Hindi/Hinglish prefixes (`kya `, `kitn`, `batao`, `should i`, `can we`); food autocomplete uses `/api/nutrition/food-search`.
4. **Prompt / Engine:** `NUTRITION_CHAT_SYSTEM_PROMPT` (`routers/nutrition.py:1390-1405`, 20-message RDS history + `image_analysis`) or QA `qa_contextual_assistant` / `_DETERMINISTIC_FOOD_RULES` search.
5. **Inference:** Server `gemini-flash-latest` (when key available) or deterministic QA catalog/assistant response referencing the named foods.
6. **Structured response:** Contextual food breakdown, calorie/macro summary, and optional trackable items.
7. **Conversational UI:** Conversational message bubble + editable log preview / suggestion chips.
8. **User confirmation & persistence:** Loggable via explicit confirm tap; pure Q&A does not auto-log unwanted entries.

### Task 4 — Interactive Meal Corrections
1. **User input:** User corrects an analyzed meal (image re-analysis `"actually it is paneer not tofu"` or text/voice edit `"yes, make it 3 rotis"`).
2. **ML validation:** `KlikPromptOptimizer.sanitizeUserInput` + `hasEditMarker` guard in `VoiceLoggingSheet` (`isConfirmationOrCategory` requires `!hasEditMarker` so edits never confirm stale items).
3. **Task routing:** Image re-run routes to `POST /api/nutrition/inference/{id}/rerun`; text/voice refinement runs `KlikPromptOptimizer.tryLocalRefinement` or chat/voice refinement with `previous_items`.
4. **Prompt / Engine:** Canonical `scan-food-v1` + `rerun_prompt` (`routers/nutrition.py:1006-1016`) or local `NutritionTotalCalculator` deterministic macro rescaling.
5. **Inference:** Server re-evaluates original private S3 image + correction or updates `previous_items` deterministically (`no_food_detected` if unparseable).
6. **Structured response:** Updated item list preserving untouched items, recalculated `NutritionTotals`, updated inference ID.
7. **Conversational UI:** Draft meal card updates inline in `VoiceLoggingSheet` showing corrected quantities/calories.
8. **User confirmation & persistence:** User confirms corrected meal to persist via `saveMealBatch`.

### Task 5 — Additional Food & Portion Updates
1. **User input:** Follow-up utterance/message (`"add 1 boiled egg"`, `"make dal half"`, `"double it"`, `"remove curd"`).
2. **ML validation:** Sanitized text; verified against active `conversation_id` and `previous_items` (account/session scoped).
3. **Task routing:** Handled by `KlikPromptOptimizer.tryLocalRefinement` for arithmetic/removal/scaling or `POST /api/nutrition/chat` with `conversation_id` & prior items.
4. **Prompt / Engine:** Multi-turn context engine (canonical 20-turn RDS history; QA `conversation_id` + `last_items` + 16-turn history).
5. **Inference:** Adds new item macro lookup or scales target item without altering surviving items; zero hallucinated extra dishes.
6. **Structured response:** Updated itemized list + recalculated totals (`NutritionTotalCalculator`).
7. **Conversational UI:** Updated conversational confirmation bubble & editable portion rows in `VoiceLoggingSheet`.
8. **User confirmation & persistence:** Persisted only on explicit user confirmation; stale cross-account responses dropped.

### Task 6 — Saved Meals & Pattern-Based Intelligence
1. **User input:** User asks `"show my saved meals"`, `"add something to my regular meals"`, or taps a `Track <meal>` CTA chip.
2. **ML validation:** Input sanitized; `KlikSessionGuard` validates active authenticated `accountId` & `sessionEpoch` before local SQLite/cache read or write.
3. **Task routing:** `KlikChatRouter.classifyIntent` -> `KlikChatIntent.savedMeals`; tapping `Track <meal>` CTA triggers `VoiceLoggingSheet._openSavedMealTrackFromCta`.
4. **Prompt / Engine:** `SavedMealsService` + `MealPatternEngine` (frequency/day-of-week patterns such as weekday oats / Sunday omelette, honoring dismissals/staleness).
5. **Inference:** Deterministic local SQLite + pattern scoring with zero unintended LLM round-trips or auto-logging.
6. **Structured response:** Ranked `SavedMeal` / pattern suggestion payloads + clickable `Track <meal>` CTAs.
7. **Conversational UI:** `VoiceLoggingSheet` renders interactive saved-meal chips and opens `SavedMealDialogs.showTrackSavedMealSheet` on tap.
8. **User confirmation & persistence:** User picks portion scale (`0.5x`, `1x`, etc.) and confirms -> idempotent `SavedMealsService.saveMealBatch`.

### Task 7 — Nutrition & Health Trend Observations
1. **User input:** User asks `"Show my recent nutrition trends"` / `"What am I missing this week?"`.
2. **ML validation:** Longitudinal sufficiency guard checks minimum multi-day history (blocks clinical correlations from single-day snapshots).
3. **Task routing:** `KlikChatRouter.classifyIntent` -> `KlikChatIntent.nutritionTrends`.
4. **Prompt / Engine:** `NutritionTrendEngine` consuming diary window + `VoiceLoggingSheet._cachedHealthSummary` (`HealthSyncService.instance.fetchTodaySummary()`, 450ms timeout) + `diseaseProfile` (`routers/health.py` context).
5. **Inference:** Computes evidence-based macro/fibre/calorie gap observations and safe contextual CTAs.
6. **Structured response:** Structured trend summary + non-generic action CTAs (`Suggest a breakfast option`, `Suggest a lunch option`, `Suggest a dinner option`, `Suggest high-protein snacks`, `Add something to my regular meals`).
7. **Conversational UI:** Summary bubble + actionable CTA chips that route directly to their real engines.
8. **User confirmation & persistence:** Read-only observation; follow-up CTA opens suggestion or saved-meal tracking flow.

### Task 8 — Food Suggestions Based on Observed Gaps
1. **User input:** Tapping a trend CTA (`Suggest a lunch option`, `Suggest a dinner option`, `Suggest high-protein snacks`, `Suggest fibre-rich options`) or typing a gap query.
2. **ML validation:** Checks `KlikUserPreferencesService` (dietary preference e.g. `Vegetarian`, allergies/exclusions) under active `KlikSessionGuard`.
3. **Task routing:** `KlikChatRouter.classifyIntent` -> `KlikChatIntent.contextualFoodSuggestions`. If diet preference is missing, `VoiceLoggingSheet` sets `_pendingDietContinuation = contextualFoodSuggestions` and `_pendingSuggestionQuery`.
4. **Prompt / Engine:** `KlikChatRouter._buildContextualSuggestionsResponse` filters strictly by meal slot (`isBreakfast`, `isLunch`, `isDinner`, snack) and nutrient gap (`fibre`, `protein`) + user dietary exclusions.
5. **Inference:** Confirming `"Dietary pref: Vegetarian"` automatically resumes `pendingIntentAfterDiet` with `pendingSuggestionQuery` instead of hijacking into a 7-day plan, excluding non-veg options (e.g., excluding `Grilled chicken`, recommending `Dal tadka` / veg protein).
6. **Structured response:** Filtered meal/snack suggestions + follow-up plan/track CTAs.
7. **Conversational UI:** `VoiceLoggingSheet` displays tailored slot options without unrelated 7-day tables.
8. **User confirmation & persistence:** Selecting an option lets user log or add to saved meals/plan explicitly.

### Task 9 — Seven-Day Meal Planning
1. **User input:** `"Help me plan meals for 7-day routine"` or confirming `"Dietary pref: Vegetarian"` for planning.
2. **ML validation:** Validates `KlikSessionGuard` ownership + optimistic `planVersion` lock + allergy/diet exclusions before persistence.
3. **Task routing:** `KlikChatRouter.classifyIntent` -> `KlikChatIntent.mealPlanning`.
4. **Prompt / Engine:** `MealPlanningEngine` generates 7-day structured draft anchored to user dietary preferences and goals.
5. **Inference:** Deterministic planning engine + conflict-safe optimistic version checks for single-slot swap, confirm, and cancel.
6. **Structured response:** Versioned 7-day plan (`planId`, `version`, day/slot meals, status `draft`/`confirmed`).
7. **Conversational UI:** Plan viewer with historical CTAs bound to original `planId` and `version`, single-slot swap controls, and Confirm CTA.
8. **User confirmation & persistence:** Persisted transactionally in account-scoped storage upon explicit confirm; stale concurrent versions rejected cleanly.

### Task 10 — Grocery List Generation
1. **User input:** `"Build my grocery list"` or confirming pending dietary pref for grocery list generation.
2. **ML validation:** `KlikSessionGuard` validates active account owns target confirmed/active `planId`.
3. **Task routing:** `KlikChatRouter.classifyIntent` -> `KlikChatIntent.groceryList` (honouring `pendingIntentAfterDiet`).
4. **Prompt / Engine:** `MealPlanningEngine.buildGroceryList` consolidates ingredients and quantities across the 7-day plan.
5. **Inference:** Deterministic aggregation + automatic recalculation whenever a meal slot is swapped.
6. **Structured response:** Categorized grocery list grouped by produce, staples, dairy/protein with summed quantities.
7. **Conversational UI:** Interactive checklist bubble inside `VoiceLoggingSheet` / meal-plan sheet.
8. **User confirmation & persistence:** Synced to the active `planId` and re-derived automatically on slot edits.

### Task 11 — Focus Switch (`Pattern Break`)
1. **User input:** User message in `focusswitchpage.dart` during a focus/craving/reset scenario.
2. **ML validation:** Non-empty message validation + active authenticated session check.
3. **Task routing:** `focusswitchpage.dart` posts `{npc_role, category, history, user_msg}` -> `POST /api/pattern-break/ai/chat`.
4. **Prompt / Engine:** Canonical `routers/pattern_break.py` builds the role-specific Pattern Break system instruction (`npc_role`, `category`) over `history`.
5. **Inference:** Canonical & QA backends call `gemini-flash-latest` when `GEMINI_API_KEY` is configured (or QA returns structured deterministic coaching fallback flagged as QA mode when key is absent).
6. **Structured response:** `{response, zenChange, influenceChange, feedback, npcReply, action}` consumed directly by `focusswitchpage.dart`.
7. **Conversational UI:** Pattern Break chat UI updates NPC reply, zen/influence meters, and feedback banner.
8. **User confirmation & persistence:** Conversation turns append to `history` for stateful multi-turn Pattern Break progression.
