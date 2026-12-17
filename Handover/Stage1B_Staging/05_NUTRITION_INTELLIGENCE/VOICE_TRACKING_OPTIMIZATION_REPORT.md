# Voice Tracking Optimization Report

**Primary Engine Preserved:** `speech_to_text: ^7.4.0` via `AppSpeechService.instance` (`lib/core/services/app_speech_service.dart`), wrapped into `HostSpeechToTextAdapter` (`lib/core/services/ml/host_speech_to_text_adapter.dart`) for shared Care + KliK reuse without adding any second speech recognizer.

## Improvements Implemented & Verified
1. **Listen-Epoch Callback Fencing (`AppSpeechService`):**
   - Added `_activeListenEpoch` and `clearActiveCallbacks()` so late partial/final STT callbacks from a dismissed or paused sheet are dropped before mutating state.
2. **Focus-Loss & App-Background Cancellation (`VoiceLoggingSheet`):**
   - Added `with WidgetsBindingObserver` to `_VoiceLoggingSheetState`; `AppLifecycleState.paused`, `inactive`, and `detached` immediately cancel timers and invoke `SharedMlHub.cancelActiveSpeech()`.
3. **Consolidated Single-Pass Image Attachments:**
   - Removed duplicate `1280px/q75` compression inside `_processPickedImage`, standardizing on a single `800px/q70` pass via `SharedMlHub.compressImage`.
4. **Contextual Scope & Safe Confirmation:**
   - Preserves voice logging, spoken portion corrections (`KlikPromptOptimizer.tryLocalRefinement` for `"half"`, `"2x"`), ingredient additions (`NutritionService.correctFood`), contextual trend/food suggestion CTAs, 7-day meal planning, and `"Save as meal"` post-log opt-in.
   - Uncertain transcripts or `"no_food_detected"` responses never auto-create diary records; user must review and confirm.
   - Fixed UTF-8 `'???'` corrupted strings in interactive messages.
5. **Privacy Hygiene:** Raw audio blobs are never stored or logged by KliK; speech transcripts are sanitized prior to inference calls and never persisted to debug log files (`PerfLogger` logs timings/step names, not raw meal speech).
6. **iOS Simulator Safety Preserved:** `AppSpeechService.isSimulator` guard prevents audio engine `EXC_BAD_INSTRUCTION` crash while gracefully falling back to text/UI flow.
