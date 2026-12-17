# MEAL PLAN, GROCERY PERSISTENCE & EXPORT HARDENING REPORT

**Commits:** Flutter `8f0eb6da1c2a5f5403f096730bc0d07d8146ab72` · QA `b4fa7424a00a10f19e70ed72fe31ac953ef763ca`

---

## 1. Elimination of Silent Sync Failures & Cross-Device Reconciliation

Previously, `VoiceLoggingSheet._saveMealPlanToLibrary` and `_saveGroceryListToAccount` wrapped `ApiService.authPost(...)` inside `try { ... } catch (_) {}`, showing green confirmation SnackBars even when the server failed or was offline.

### Hardened Architecture (`meal_planning_engine.dart`, `voice_logging_sheet.dart`)
- **Explicit States (`PlanSyncState`):**
  1. `localSaved` without server confirmation -> `PlanSyncState.localPendingSync` (or `syncFailed` on repeated failure), enqueued under account-scoped `_pendingPlanSyncPrefix:$accountId` / `_pendingGrocerySyncPrefix:$accountId`.
  2. Remote confirmation -> `PlanSyncState.synced` with pending marker cleared.
  3. UI displays green confirmation ONLY when `serverSynced == true`; when `serverSynced == false`, displays warning SnackBar with error context and an interactive **`Retry Sync`** action, plus per-plan `Synced` / `Pending sync` / `Sync failed` pills and a sheet-level **`Retry Sync`** button in `My Meal Plans`.
- **Retry, Reconciliation & Cross-Device Restore:**
  - `MealPlanningEngine.syncAndReconcileSavedPlans(accountId: ...)` pushes queued pending local plans and fetches remote `/api/nutrition/meal-plans`, merging by `planId` and preserving higher `version` edits cleanly without overwriting newer server state (`409` conflict protection added in QA server `uqa_upsert_meal_plan`).
  - `MealPlanningEngine.syncAndReconcileGroceryList` & `loadSavedGroceryList` strictly key storage & queries by **`(plan_id, plan_version)`** (`$_groceryPrefix:$accountId:$planId:v$planVersion` and `/api/nutrition/grocery-lists?plan_id=...&plan_version=...`), preventing grocery lists from mismatched plan versions from leaking across edits.
- **Safety Targets (`validateTargetCalories`, `retargetPlanCalories`):**
  - Replaced blind `clamp(800, 5000)` scaling with clinical safety bounds (`minSafeDailyCalories = 1200`, `maxSafeDailyCalories = 4000`). Unsafe targets like `600 kcal` or `750 kcal` are explicitly rejected (`ArgumentError` / inline dialog validation / chat refusal) and reconciled with the user's authoritative saved goal (`NutritionService.getGoals()`).
- **Zero Side Effects:** Saving a meal plan or grocery list never logs consumption into the nutrition diary or triggers challenge XP/rewards.

---

## 2. Hindi & Regional Food Names in Exported Documents (`klik_plan_export_service.dart`, `AppDelegate.swift`, `Info.plist`)

- **iOS Native Unicode PDF Renderer (`AppDelegate.swift`):** Registered `MethodChannel("health_tribe_app/plan_pdf_export")` (`renderHtmlToPdf`) converting UTF-8 HTML styled with `"Kohinoor Devanagari", "Helvetica Neue"` via `NSAttributedString` + `CTFramesetterCreateWithAttributedString` + `UIGraphicsPDFRenderer` so Hindi Devanagari (`बेसन की रोटी`, `दही`, `गवार सब्जी`) renders crisp vector glyphs across multi-page A4 PDFs.
- **Devanagari-Safe Pure-Dart Fallback (`generatePdfBytes`):** Replaced `.replaceAll(RegExp(r'[^\x20-\x7E]'), ' ')` (which previously erased Devanagari into spaces!) with `_transliterateDevanagariToAscii` so headless/fallback PDFs remain legible (`besan kee rotee`, `dahee`, `gavar sabjee`).
- **Native Share & WhatsApp Verification:** Added `whatsapp` under `LSApplicationQueriesSchemes` in `ios/Runner/Info.plist` and `KlikPlanExportService.isWhatsAppAvailable()`. Actual iOS Share Sheet & WhatsApp visual inspection stays `PENDING_FOUNDER_UAT`.
