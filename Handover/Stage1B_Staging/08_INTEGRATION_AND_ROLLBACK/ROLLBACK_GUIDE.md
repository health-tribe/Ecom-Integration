# Rollback Guide — Stage 1B

## 1. Safe Full Revert
If Stage 1B needs to be rolled back on the consolidated branch without touching Stage 1A or Agent 1:
```bash
git apply -R 01_SOURCE_AND_PATCHES/stage1b_baseline_to_final.patch
```
Or reset/revert the Stage 1B merge commit. Notice **zero database schema migrations** were added (`AppDatabase` v4 schema reused via `local_cache` JSON blobs + `SharedPreferences` keys), so rolling back leaves existing SQLite food diary records and Cognito/JWT sessions 100% intact!

## 2. Granular Feature Kill Switches & Partial Rollback
- **Disable Personalization / Pattern Suggestions Only:** Call `MealPatternEngine.setPersonalizationEnabled(accountId, false)` (or toggle proposed Admin `personalization_kill_switch` once backend binds `/api/config/klik`).
- **Keep Security Fix Even During Partial Rollback:** **DO NOT** revert `focusswitchpage.dart`, `klik_session_guard.dart`, or `nutrition_chat_local_store.dart` account-scoping, as doing so would re-introduce the hardcoded `AIzaSy...` Gemini credential and cross-account chat key collision.
