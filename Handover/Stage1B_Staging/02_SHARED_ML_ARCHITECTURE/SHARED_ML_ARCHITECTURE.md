# Shared ML Architecture

## Layered Dependency Graph

```text
+-------------------------------------------------------------------------+
| Layer 3: Isolated Feature Products & Policies                           |
|  - KliK Nutrition (KlikChatRouter, MealPatternEngine, Trend/Planning)   |
|  - Customer Care (CareOrchestrator, Top-5 CTAs, Safety Escalation)      |
|  - Focus Switch Wellness (POST /api/pattern-break/ai/chat)              |
|  - Future Feature Consumers                                             |
+-----------------------------------+-------------------------------------+
                                    |
                                    v  (strict account/epoch fencing)
+-------------------------------------------------------------------------+
| Layer 2: Feature-Scoped Intelligence Gateways & Guards                  |
|  - KlikSessionGuard (accountId + sessionEpoch + mounted)                |
|  - CareSessionScope + CareCancellationToken                             |
|  - KlikPromptOptimizer (Tasks A-G templates, local totals, JSON guard)  |
+-----------------------------------+-------------------------------------+
                                    |
                                    v  (no cross-feature PII access)
+-------------------------------------------------------------------------+
| Layer 1: Shared Device ML & Media Processing Capabilities               |
|  - SharedMlHub (lazy singleton food ImageLabeler, lifecycle disposal)   |
|  - SharedMlService (ML Kit Language ID 0.11.1, OCR 0.13.1, Barcode)     |
|  - HostSpeechToTextAdapter -> AppSpeechService (speech_to_text 7.4.0)   |
|  - ImageCompressionService + SharedImagePreprocessor (24MP / 8192px)    |
+-------------------------------------------------------------------------+
```

## Guardrails Enforced
1. **No Duplicate Plugins:** CocoaPods constraint `GoogleMLKit ~> 6.0.0` & `google_mlkit_commons: 0.8.1` preserved; `pubspec.yaml` adds zero duplicate ML Kit, camera, or STT packages.
2. **Lifecycle & Session Isolation:** Logout (`AuthController`) and focus transitions call `NutritionService.resetSessionState()` -> `SharedMlHub.disposeFoodDetectors()`, and `WidgetsBindingObserver` + `KlikSessionGuard` cancel active speech & fence stale responses.
3. **Zero Uncalibrated Confidence Fabrication:** Native ML Kit text/barcode detectors returning `null` confidence never synthesize fake confidence floats; AI meal inferences map explicit `"high" | "medium" | "low"` bands and surface clarification prompts when `"low"` or ambiguous.
