# AI Cost & Performance Report (Measured Local Benchmarks & Pipeline Optimizations)

## 1. Honest Measurement Boundaries
- **No Unverified Live-Model Claims:** Because local verification runs against synthetic fixtures and mocked HTTP/Dio responses (preserving production credentials and zero real customer image egress), **live production Gemini API latency/cost savings cannot be claimed as live-measured here**. Live billing telemetry awaits deployment with AWS-managed staging credentials (`PENDING_LIVE_MODEL_EVALUATION`).
- What **IS** deterministically measured and reported below comes directly from executing `test/klik_stage1b_engines_and_security_test.dart` on `KlikPromptOptimizer` and inspecting actual media pipelines in Flutter code.

## 2. Measured Prompt Token & Character Reduction (Benchmark Run Output)
Captured from `KLIK_PROMPT_BENCHMARK_JSON` during `klik_stage1b_engines_and_security_test.dart`:
- **Model identifier retained:** `gemini-flash-latest`
- **Before (`scan-food-v1` canonical backend prompt length):** `1,495` chars (~`374` estimated prompt tokens @ ~4 chars/token)
- **After (`scan-food-v2` Stage 1B optimized prompt length):** `447` chars (~`112` estimated prompt tokens)
- **Measured Prompt Reduction:** **`70.1%`** character & estimated prompt-token reduction (`before_scan_prompt_tokens_est = 374`, `after_scan_prompt_tokens_est = 112`).
- **Output Token Elimination for Totals:** Removing redundant `"total"` synthesis from Tasks A/B/C shifts macro summation 100% to `NutritionTotalCalculator.sumItems` in Dart.

## 3. Inference Call Avoidance & Image Payload Optimization
1. **Zero Redundant Double Image Compression:**
   - **Before:** `VoiceLoggingSheet._processPickedImage` compressed picked images at `1280px / q75`, then `NutritionService.scanFood` re-compressed the already JPEG-compressed file at `800px / q70`.
   - **After:** `VoiceLoggingSheet` uses a single `800px / q70` pass via `SharedMlHub.compressImage`, cutting CPU encode time and preventing double-quantization artifacts while keeping image payloads small (`<= 800px`).
   - **24MP Header Guard:** `ImageCompressionService._nativeResizeAndSave` inspects headers via `SharedImagePreprocessor.inspectHeaderDimensions` before decoding to prevent OOM crashes on corrupted/huge images.
2. **Local Bypass Eliminating Unnecessary Gemini Calls (`local_quantity_refinement_calls_saved = 1` per scaling edit):**
   - Quantity scaling edits (`"half"`, `"2x"`, `"1.5 servings"`) resolve deterministically in `< 1 ms` via `KlikPromptOptimizer.tryLocalRefinement`.
   - Non-food camera frames are filtered locally by singleton `SharedMlHub._foodLabeler` (`containsFoodLocally`) before uploading image bytes to `POST /api/nutrition/scan-food`.
   - Saved meals repeat tracking (`SavedMealsService`), recurring meal patterns (`MealPatternEngine`), 7/14/30-day observations (`NutritionTrendEngine`), 7-day meal planning & single-slot swaps (`MealPlanningEngine`), grocery list consolidation, and bounded contextual chat queries (`KlikChatRouter`) execute locally with **0 Gemini API calls**.
   - Conversation history window compacted via `KlikPromptOptimizer.compactHistory` (`maxTurns = 6`, per-turn char cap) to prevent unbounded token growth across long chat threads.
