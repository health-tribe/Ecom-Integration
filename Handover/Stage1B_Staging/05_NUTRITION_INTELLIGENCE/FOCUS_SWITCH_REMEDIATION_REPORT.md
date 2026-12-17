# Focus Switch Remediation & Session Isolation Report

## 1. Original Issue Located
Inspecting `Health-Tribe-App-integration/lib/features/wellness/reset/focusswitchpage.dart` alongside the Existing App Discovery & Security audits revealed two severe issues:
1. **Embedded Hardcoded Gemini Credential + Direct Google API URL (Security Breach):**
   - `focusswitchpage.dart` contained `const String kApiKey = 'AIzaSy...'` and sent unauthenticated direct client HTTP POSTs to `https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-09-2025:generateContent?key=$kApiKey`—exposing a production/developer Gemini API key in client Dart bytecode and bypassing backend rate-limiting/canonical model pin (`gemini-flash-latest`).
2. **Focus-Switch & Async Stale-Session Mutation Breach:**
   - Async reflection handlers (`_send`, `_dialogSend`) awaited Gemini responses without verifying `mounted` or `KlikSessionGuard` ownership (`accountId`, `sessionEpoch`), risking state mutation across screen exit, logout, or account switch.
   - Related KliK async screens (`NutritionChatLocalStore`, `VoiceLoggingSheet`, `FullCameraScreen`, `NutritionCaptureResultScreen`) also lacked per-request epoch checks or account-prefixed SQLite chat keys (`nutrition_chat_active_session` was global!).

## 2. Verified Resolution
1. **Server-Side Proxy Migration (`focusswitchpage.dart`):**
   - Deleted hardcoded `kApiKey` and direct `generativelanguage.googleapis.com` call (`verified 0 occurrences of 'AIza' across lib/`).
   - Routed `FocusSwitchPage` AI calls through canonical authenticated middleware endpoint `POST /api/pattern-break/ai/chat` (`ApiService.authPost('api/pattern-break/ai/chat', body: ...)` matching `htt-flutter/routers/pattern_break.py:414`), which invokes `gemini-flash-latest` server-side using AWS Secrets Manager credentials.
   - Added `@visibleForTesting testPatternBreakAiPost` for isolated regression verification.
2. **Shared Session Fencing Utility (`lib/core/services/klik/klik_session_guard.dart`):**
   - `KlikSessionSnapshot` captures `(accountId, sessionEpoch)` at request start and `KlikSessionGuard.isStillValid(snapshot)` rejects late responses if user logs out, switches accounts, or resets session epoch.
3. **Hardened Screen Lifecycles & Account-Scoped Storage:**
   - Applied `KlikSessionGuard` + `mounted` checks in `focusswitchpage.dart`, `full_camera_screen.dart`, `nutrition_capture_result_screen.dart`, and `voice_logging_sheet.dart` (`_requestEpoch` + `"New Topic"` cancellation + `WidgetsBindingObserver`).
   - Updated `NutritionChatLocalStore` keys to `nutrition_chat_active_session:<accountId>` and `nutrition_chat_conversations_list:<accountId>` with legacy global key read cleanup on switch.
   - Verified in tests (`klik_stage1b_engines_and_security_test.dart` Section G + `klik_stage1b_widgets_and_goldens_test.dart` Flow G): logout/account switch during in-flight Pattern Break call drops the stale response without throwing or polluting the next account, and tapping `"New Topic"` suppresses late `sendChatMessage` replies.
