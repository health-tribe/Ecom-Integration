# GIT CHECKPOINTS & FOUNDER VERIFICATION INSTRUCTIONS

- **Preserved Stage 5 Consolidated Flutter Checkpoint:** `canonical_repositories/app` `integrate/stage5-final-app` @ `7c053e9` (atop `bf5f4ce`)
- **P0 AI Fix Branch Installed on `Admin’s iPhone`:** `canonical_repositories/app` `fix/p0-ai-quality-regression` @ `741ef42a17e6b753ee594f220c463da8ea047a00` (atop `6f0deee` & `97c77a9`)
- **Canonical Backend:** `canonical_repositories/backend` `integrate/stage5-final-backend` @ `e3af7e2`
- **Canonical Web Admin:** `canonical_repositories/admin` `integrate/stage5-final-admin` @ `4644516`
- **Live Services:**
  - Local QA Backend: `http://192.168.1.16:8765` (with `GEMINI_API_KEY` loaded from `canonical_repositories/backend/.env`)
  - Web Admin: `http://127.0.0.1:4175/support-admin/dashboard`

## Founder Physical Verification Cases (Re-test Previously Failing Examples)
1. **Non-food photo & Food Cropping (`cropFoodRegion: true`):** Opening KliK camera or YAP photo picker crops plated food regions cleanly preserving aspect ratio, while shoes/laptop/empty bowls never invent `Masala Oats Bowl` or `Boiled Eggs`.
2. **Food vision availability check:** Authentic `GEMINI_API_KEY` is configured in `canonical_repositories/backend/.env`; `:8765` dynamically reads it and falls back honestly (`inference_unavailable`) during any upstream Google `503 UNAVAILABLE` spike rather than guessing food.
3. **YAP Voice Pickup & Hindi/Hinglish/English Benchmark:**
   - Observe `'Starting mic...'` -> `'Listening (...)'`, speak with pauses & repeat taps:
   - Toggle `हिन्दी / Mix` (`hi_IN`) for: `"आज मैंने दो रोटी और एक कटोरी दाल खाई।"`, `"आधी कटोरी पोहा और एक कप चाय।"`, `"दो अंडे और आधा केला।"`, `"मैंने सुबह one bowl oats खाया था।"`, `"Actually दो रोटी नहीं, एक रोटी खाई थी।"`.
   - Toggle `EN / Hinglish` (`en_IN`) for: `"Two rotis and one bowl of dal."`, `"Half a banana and black coffee"`, and non-food noise (`"Hello testing microphone"`).
4. **Contextual Chat & Edits:** Track `"2 rotis and 1 bowl of dal"`, reply `"yes, make it 3 rotis"`, `"I ate half"` / `"आधा"`, `"remove dal"` / `"दाल हटाओ"`, or `"how much protein is in that?"` / `"Suggest high-protein additions for my poha"` — meal context persists across turns without triggering unrelated trend templates or auto-logging stale items.
5. **Contextual CTAs, Dietary Continuation & Saved Meals:** From Trend Observations tap `Suggest a lunch option` -> confirm `Dietary pref: Vegetarian` and verify tailored vegetarian lunch options appear (not a hijacked 7-day meal plan); tap `Track <meal>` CTA to open the saved-meal tracking sheet.
6. **Focus Switch:** Open Focus Switch (`focusswitchpage.dart`) and send a craving/reset message to verify `/api/pattern-break/ai/chat` snake_case integration responds cleanly.
