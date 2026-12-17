# Health Tribe — Stage 1B Handover Package (`START HERE`)

**Workstream:** Stage 1B — KliK AI, Shared ML, Nutrition Intelligence & Personalization  
**Isolated Branch:** `feature/stage1b-klik-ai-optimization`  
**Worktree:** `/Users/nirmalapanchole/health-tribe-klik-optimization`  
**Baseline Commit:** `0b824e113605c03b35d07f55d443cb39cb192ebf`  
**Prior Stage 1B Checkpoint:** `4e08124d34f3a41c8943028e5dd051460eab5659`  
**Final Closure Commit:** `1d08992db2815880bd83a426647a0a2cbfea9536`

## Package Map
- `00_START_HERE/` — Executive summary, master handover, final acceptance classification report.
- `01_SOURCE_AND_PATCHES/` — Full baseline-to-final patch, 11 per-file portable integration patches, plus all new & modified files.
- `02_SHARED_ML_ARCHITECTURE/` — Capability ownership & reuse matrix, Shared ML consolidation (`SharedMlHub` + `HostSpeechToTextAdapter`), dependency inventory.
- `03_KLIK_AI_AND_PROMPTS/` — Retained `gemini-flash-latest` inference audit, Tasks A–G prompt registry, version history, JSON schemas, cost/latency benchmarks, 20-scenario synthetic accuracy report.
- `04_SAVED_MEALS_AND_PERSONALIZATION/` — Saved Meal functional spec & Personalized Meal Pattern Engine spec.
- `05_NUTRITION_INTELLIGENCE/` — 7/14/30d Nutrition Trend Engine spec, Bounded Contextual Chat intent CSV, 7-Day Meal Planning & Categorized Grocery List spec, Voice optimization & Focus-Switch remediation reports.
- `06_ADMIN_AND_API_CONTRACTS/` — Admin dynamic-vs-hardcoded matrix, Admin screen & RBAC specs, KliK API JSON registry, Windows backend contracts, Widget/Notification payload contract, Security review.
- `07_TESTS_AND_EVIDENCE/` — 4 machine-readable `.jsonl` suites (`239/239` passed), benchmark JSON, 20-scenario eval JSON, sanitized model examples, 4 rendered widget PNG screenshots.
- `08_INTEGRATION_AND_ROLLBACK/` — Shared file ownership matrix, Stage 1A Run compatibility notes, Consolidation Agent prompt, rollback guide.
- `09_VERIFICATION/` — Regression report, acceptance matrix, known gaps, release readiness checklist, updated `memory.md` & `PROJECT_MEMORY.md`.
