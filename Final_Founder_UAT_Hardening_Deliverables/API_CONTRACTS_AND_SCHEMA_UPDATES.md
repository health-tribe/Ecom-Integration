# API CONTRACTS & QA PARITY UPDATES

**QA Commit:** `b4fa7424a00a10f19e70ed72fe31ac953ef763ca` (`main`)  
**Flutter Commit:** `8f0eb6da1c2a5f5403f096730bc0d07d8146ab72` (`fix/p0-ai-quality-regression`)

---

## 1. Local QA Endpoints Updated (`unified_qa_extensions.py` & `discover_health_qa.py`)

| Endpoint | Method | Hardened Contract Behavior |
|---|---|---|
| `/api/nutrition/meal-plans` | `POST` / `GET` | Enforces HTTP `409` on stale incoming `version < existing.version`; stamps `"sync_state": "synced"` & `"updated_at"` for cross-device reconciliation. |
| `/api/nutrition/grocery-lists` | `POST` / `GET` | Storage key changed from `plan_id` to `f"{plan_id}:v{plan_version}"`; `GET` supports `?plan_id=...&plan_version=...` filtering so edited plan versions (`v1` vs `v2`) remain strictly isolated. |
| `/api/nutrition/parse-voice` | `POST` | Live Gemini errors return `"error": "live_gemini_unavailable", "retryable": true, "simulated_qa_inference": false` (no silent regex fallback); offline deterministic mode returns `"simulated_qa_inference": true, "source_mode": "qa_deterministic_parser"`. |
| `/api/nutrition/inference/{id}/rerun` | `POST` | Supports live Gemini correction rerun preserving `previous_items` + regional dish names when key present, or explicit `live_gemini_unavailable` retryable failure on upstream error. |
| `/api/nutrition/chat` & `/api/pattern-break/ai/chat` | `POST` | Preserves conversation context; live Gemini failure surfaces `"error": "live_gemini_unavailable", "retryable": true, "simulated_qa_inference": false`. |
| `/api/health/sync-hub` | `POST` | Preserves meaningful zeros (`0.0` calories/distance/steps/minutes/sleep when `has_*` true); keeps full `"source_apps"`, `"is_multi_source"`, joined `"source_name"` (`"Apple Watch + iPhone"`), `"contributions"`, `"day_key"`, and per-metric `is_manual`. |
| `/api/health/vitals` | `POST` | Accepts/preserves optional `recording_method`, `device_model`, `source_apps` alongside HTTP `403` immutability lock against manual edits of synced metrics. |
