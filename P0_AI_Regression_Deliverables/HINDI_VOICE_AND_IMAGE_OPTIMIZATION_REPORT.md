# HINDI / HINGLISH VOICE RECOGNITION, MICROPHONE LIFECYCLE & IMAGE OPTIMIZATION REPORT

**Date:** 2026-12-17  
**App Checkpoint:** `canonical_repositories/app` (`fix/p0-ai-quality-regression` @ `741ef42a17e6b753ee594f220c463da8ea047a00`, atop `6f0deee`, preserving Stage 5 `7c053e9` / `bf5f4ce` UI)  
**Local QA Backend:** `Health-Tribe-App-device-qa/qa_server/unified_qa_extensions.py` (`:8765`, Mac LAN `192.168.1.16`)  

---

## A. Original vs Current Multilingual & Speech Architecture Audit

| Layer | Original Pre-Integration (`ecca6fa4`) | Stage 1B & P0 Checkpoint (`6f0deee`) | Hardened Restored State (`741ef42` + `:8765`) |
|---|---|---|---|
| **Native Speech Recognizer (`AppSpeechService`)** | `speech_to_text`, hardcoded `localeId = 'en_US'`. No `hi_IN`, no `en_IN`, no epoch guard. | Switched default to `en_IN` only. Could not recognize Devanagari Hindi sentences cleanly. | Resolves device locales via `_speechToText.locales()` into two explicit modes: **`SpeechLanguageMode.englishHinglish`** (`en_IN`) and **`SpeechLanguageMode.hindiMix`** (`hi_IN` / `hi-*`, falling back cleanly to `en_IN` -> `systemLocale` -> `en_US`). |
| **Apple `SFSpeechRecognizer` Limitation** | Bound single locale (`en_US`) per session (`SpeechToTextPlugin.swift:373`). | Same Apple OS constraint; `en_IN` alone fails pure Hindi sentences. | Single-pass dual-language recognition (`hi_IN` + `en_IN` simultaneously inside one `SFSpeechRecognizer`) is **not supported by iOS `SFSpeechRecognizer`**. Added minimal compact 2-pill toggle (`EN / Hinglish` ↔ `हिन्दी / Mix`, compact `EN` ↔ `हिन्दी` in chat header) in `VoiceLoggingSheet` (persisted via `SharedPreferences`) **for founder review/approval** without UI redesign. |
| **Hindi / Hinglish Normalization & Food/Qty Extraction** | English-focused; canonical backend relied on Gemini LLM prompt (`routers/nutrition.py`). | QA parser (`unified_qa_extensions.py`) had ASCII Hinglish only (`roti`, `dal`, `poha`, `do`, `ek`); zero Devanagari words, fractions, or negation rules. | Preserves Devanagari (`\u0900-\u097F`) & Hinglish untouched (`KlikPromptOptimizer.sanitizeUserInput`, `VoiceLoggingSheet`, QA server). Added Devanagari digits (`०`–`९`), numbers (`एक`–`छह`), fractions (`आधा`/`आधी`/`डेढ़`/`ढाई`), units (`कटोरी`/`कप`/`गिलास`), foods (`रोटी`, `दाल`, `पोहा`, `चाय`, `अंडा`/`अंडे`, `केला`, `ओट्स`, `चावल`, `दही`, `पनीर`, `पराठा`, `डोसा`, `इडली`, `दूध`, `सेब`, `सब्ज़ी`), conjunctions (`और`/`तथा`/`।`), Unicode-safe word boundary matching, and intra-sentence negation corrections (`"X नहीं, Y"`). |
| **ML Kit Language-Specific OCR** | `mlkit_text_recognition` via `SharedMlHub`. | `SharedMlHub.inspectPackagedFoodImage` passed `includeDevanagari: true`. | Preserved `MlKitTextRecognitionAdapter` dual script support (`TextRecognitionScript.latin` + `TextRecognitionScript.devanagiri`). |

---

## B. Microphone Pickup & Lifecycle Root Causes + Fixes

### Root Causes Identified in Code & Native iOS Plugin
1. **Silent rejection on rapid restart / busy native task (`SpeechToTextPlugin.swift:488-490`):** Native Swift plugin immediately returns `false` if `currentTask != nil || listening` when `listen()` is called. Previously `AppSpeechService.listen()` never cancelled or waited for active task teardown and returned `Future<void>`.
2. **Missing first words:** `VoiceLoggingSheet` painted `'Listening...'` **before** `AVAudioSession` setup, permission checks, async `locales()` resolution, and `AVAudioEngine.start()` completed (~150–400ms startup gap).
3. **Premature pause cutoff:** `SpeechListenOptions` never specified `listenFor`, `pauseFor`, or `ListenMode.dictation`, causing short silence pauses between multi-dish items to terminate recognition mid-sentence.
4. **Stale callback & post-locale race:** `AppSpeechService.listen()` awaited `preferredLocaleId()` without rechecking `_activeListenEpoch` or `isSessionStillValid()` afterwards, and `HostSpeechToTextAdapter` completed with `candidates: []` on `notListening`/`done` even when `latestTranscript` held recognized words.
5. **Transcript replacement:** `VoiceLoggingSheet._startSpeechListening()` called `_textController.clear()` and overwrote `_textController.text = recognizedWords` on every partial callback, discarding prior utterances or typed context.
6. **Cross-screen session overlap:** `VoiceLoggingSheet`, `BurnItScreen`, and `HostSpeechToTextAdapter` shared one `AppSpeechService` singleton without single-owner cancellation on handover.

### Fixes & Instrumentation Applied
- **`AppSpeechService` (`lib/core/services/app_speech_service.dart`):**
  - Serializes listen calls (`_listenOperationInFlight`), cancels any running session + waits 90ms (with `140ms` retry once on contention), suppresses stale cleanup `notListening` events during controlled transitions (`_suppressNextCleanupStatus`), and awaits native `onStatus('listening')` readiness before returning `Future<bool>`.
  - Sets `SpeechListenOptions(localeId: resolvedLocale, listenMode: stt.ListenMode.dictation, listenFor: Duration(seconds: 60), pauseFor: Duration(seconds: 6), cancelOnError: false, partialResults: true, autoPunctuation: true)`.
  - Enforces single `sessionOwner` (`yap_nutrition`, `burnit`, `care:<session>`) and revalidates `listenEpoch` + `isSessionStillValid()` **after** `await preferredLocaleId()` and on every partial/final result.
  - Captures `SpeechCaptureTelemetry` (`tap_to_init_ms`, `tap_to_native_ready_ms`, `tap_to_first_partial_ms`, `partial_count`, `end_reason`, `resolved_locale`, `supported_locales_count`).
  - *Note:* Hardware microphone latency timings (`tapToNativeReadyMs`, `tapToFirstPartialMs`) must be measured interactively on **`Admin’s iPhone`** during founder UAT (`PENDING_FOUNDER_UAT`).
- **`HostSpeechToTextAdapter` & `BurnItScreen`:** Wired `sessionOwner`, `isSessionStillValid`, `hi_IN`/`en_IN` mode lookup, and a `180ms` trailing final-result grace window in `HostSpeechToTextAdapter.transcribeOnce` so partial transcripts are never discarded.
- **`VoiceLoggingSheet`:** Displays `'Starting mic...'` until native readiness (`started == true`), preserves `_speechBasePrefix` across restarts, uses a 200ms `done` settle guard before marking `'Speech recognized!'`, cancels mic cleanly on submit/close/new-topic/background/dispose, and never auto-submits unconfirmed speech.

---

## C. Multilingual Speech Benchmark Matrix (Server + Pipeline Verification)

| # | Spoken Phrase | Required Native Locale Mode | Pipeline Text / Sanitization (`6f0deee` -> `741ef42`) | QA Backend `parse-voice` (`test_ai_quality_regression.py`) | Hardware iPhone Capture Status |
|---|---|---|---|---|---|
| 1 | `आज मैंने दो रोटी और एक कटोरी दाल खाई।` | `हिन्दी / Mix` (`hi_IN`) | Devanagari preserved (`PASS`) | `Whole Wheat Roti` (2.0 pieces) + `Dal` (1.0 katori) (`PASS`) | `PENDING_FOUNDER_UAT` |
| 2 | `आधी कटोरी पोहा और एक कप चाय।` | `हिन्दी / Mix` (`hi_IN`) | Devanagari preserved (`PASS`) | `Vegetable Poha` (0.5 katori) + `Tea / Chai` (1.0 cup) (`PASS`) | `PENDING_FOUNDER_UAT` |
| 3 | `दो अंडे और आधा केला।` | `हिन्दी / Mix` (`hi_IN`) | Devanagari preserved (`PASS`) | `Boiled Eggs` (2.0 eggs) + `Banana` (0.5 piece) (`PASS`) | `PENDING_FOUNDER_UAT` |
| 4 | `मैंने सुबह one bowl oats खाया था।` | `हिन्दी / Mix` (`hi_IN`) | Mixed Devanagari + Latin preserved (`PASS`) | `Masala Oats Bowl` (1.0 bowl) (`PASS`) | `PENDING_FOUNDER_UAT` |
| 5 | `Actually दो रोटी नहीं, एक रोटी खाई थी।` | `हिन्दी / Mix` (`hi_IN`) | Mixed script + edit marker `नहीं` detected (`PASS`) | `Whole Wheat Roti` (1.0 piece); replaces prior `2.0` Roti cleanly (`PASS`) | `PENDING_FOUNDER_UAT` |
| 6 | `Two rotis and one bowl of dal.` | `EN / Hinglish` (`en_IN`) | Clean English (`PASS`) | `Whole Wheat Roti` (2.0 pieces) + `Dal` (1.0 bowl) (`PASS`) | `PENDING_FOUNDER_UAT` |

---

## D. Intelligent Food Cropping & Compression Audit

### Defects Resolved
1. **`voice_logging_sheet.dart:975`:** Passed `cropFoodRegion: false`, uploading uncropped full-table images from YAP chat picker/camera. Changed to `cropFoodRegion: true`.
2. **`image_compression_service.dart` (`detectAndCropFood`):** Previously passed `targetWidth: maxDimension, targetHeight: maxDimension` (`800x800`) to `FlutterNativeImage.compressImage`, distorting rectangular cropped food plates into squares and upscaling small crops; Skia fallback resized to `512px` before cropping. Fixed via `computeAspectPreservingBounds()` (never distorts aspect ratio or upscales below `maxDimension`), and raised Skia fallback pre-crop working size to `1024px`.
3. **`full_camera_screen.dart:846`:** `validateFoodImage` ran ML Kit `ImageLabeler` + blank check on raw `rawImageFile` (up to 48MP) after `detectAndCropFood` had already produced bounded `imageFile`. Switched to bounded `imageFile` (`ImageCompressionService.lastMlKitFoodFound` still carried over).

### Measured Image Benchmark (Synthetic `2400x1800` Q92 Tabletop + Rectangular Center Food Plate)
| Pipeline Mode | Output Dimensions | Aspect Ratio | File Size (Bytes) | Size vs Raw | Processing Time |
|---|---|---|---|---|---|
| Raw Capture (`Q92`) | `2400x1800` | `1.33` | `1,661,231 B` (`1,622 KB`) | Baseline | — |
| Previous YAP (`cropFoodRegion: false`, `Q70`) | `800x600` | `1.33` (full table noise) | `74,374 B` (`72.6 KB`) | `-95.5%` | `218 ms` |
| Legacy Camera Bug (`crop: true`, `800x800` squash) | `800x800` | `1.00` *(distorted from 1.65)* | `94,207 B` (`92.0 KB`) | `-94.3%` | `224 ms` |
| **Fixed (`cropFoodRegion: true`, aspect-preserved `Q70`)** | **`597x363`** | **`1.64` *(preserved)*** | **`35,808 B` (`35.0 KB`)** | **`-97.8%`** (`-51.9%` vs uncropped) | **`174 ms`** (`-20.2%`) |

*(Note on Live Gemini Vision: `GEMINI_API_KEY` saved in `canonical_repositories/backend/.env` authenticates cleanly against `/v1beta/models` (`HTTP 200`, `0.27s`) and `:countTokens` (`HTTP 200`, `0.23s`); live `:generateContent` upstream calls were encountering temporary Google `HTTP 503 UNAVAILABLE` high-demand spikes during testing, so live Gemini image evaluation remains `PENDING_LIVE_GEMINI_API_AVAILABILITY` while local QA honesty & deterministic voice/chat parsing are verified.)*
