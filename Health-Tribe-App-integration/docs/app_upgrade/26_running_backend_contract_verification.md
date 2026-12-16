# Running Backend Contract Verification (Phase 1)

**Date:** 2026-12-15  
**Gateway Reference (READ-ONLY):** `C:\Project\HealthTribe\htt-flutter` (`local-testing` @ `6d4a6630ec161ef9bab9c22e124548d4839e5d92`)

## 1. Verified Endpoints

Mounted under `/api/v1/activity` (`main.py`) + `/running` (`routers/running.py`):

| Method & Path | Auth | Request Model | Response Model |
|---|---|---|---|
| `POST /api/v1/activity/running/start` | `get_current_user` | `RunningStartRequest` (`extra="forbid"`): `client_session_id: UUID`, `started_at: AwareDatetime` | `RunningSessionResponse` |
| `POST /api/v1/activity/running/complete` | `get_current_user` | `RunningCompleteRequest` (`extra="forbid"`): `client_session_id: UUID`, `started_at: AwareDatetime`, `ended_at: AwareDatetime`, `total_paused_seconds: int >= 0`, `points: list[GPSPoint]` (`min_length=2`, `max_length=20000`) | `RunningSessionResponse` |
| `GET /api/v1/activity/running/history` | `get_current_user` | Query: `limit` (`1..100`, default `20`), `offset` (`>= 0`, default `0`) | `list[RunningSessionResponse]` |
| `GET /api/v1/activity/running/{session_id}` | `get_current_user` | Path: `session_id: UUID` | `RunningSessionDetailsResponse` (`session`, `points`) |

## 2. Idempotency & Conflict Semantics (Verified in `services/running_service.py` & `repositories/running.py`)

- **`POST /start`:** Uses `INSERT ... ON CONFLICT (user_id, client_session_id) DO NOTHING` + `SELECT ... FOR UPDATE`.
  - If `session["started_at"] == started_at`, returns existing `RunningSessionResponse` idempotently.
  - If `started_at` differs, raises `RunningSessionConflictError` → **HTTP 409**.
  - If `existing is None` and `started_at` is older than `MAX_BACKDATE_DAYS = 7` or in the future beyond `CLOCK_SKEW_SECONDS = 300`, raises `ValueError` → **HTTP 422**.
- **`POST /complete`:** Computes `submission_hash` (SHA-256 of canonicalized UTC JSON payload).
  - If `existing["status"] == "COMPLETED"` and `existing["submission_hash"] == submission_hash`, returns existing `RunningSessionResponse` idempotently (**HTTP 200**).
  - If `existing["status"] == "COMPLETED"` with a different `submission_hash`, or `existing["status"] != "ACTIVE"`, raises `RunningSessionConflictError` → **HTTP 409**.
- **`POST /abort`:** Not present in `routers/running.py`; client must not call it.

## 3. Validation Constraints (`services/gps_validator.py`)

- `MAX_BACKDATE_DAYS = 7` (runs older than 7 days fail with HTTP 422 `"Running session is too old"`).
- `MAX_SESSION_DURATION_SECONDS = 43200` (12 hours).
- `points` length: `2 <= len(points) <= 20000`.
- `challenge_sync_status` currently returns `"NOT_IMPLEMENTED"` in `_build_response()`.

## 4. Pending Backend Decisions

1. **Runs > 20,000 points (e.g., 5+ hour runs at 2s intervals):** Client currently preserves the full local recording and marks it `permanentOversizedPayload` without truncating or splitting. Server-side downsampling/chunked upload contract is needed if > 20,000 point runs must sync.
2. **Offline runs older than 7 days:** `MAX_BACKDATE_DAYS = 7` rejects uploads after 7 days offline with HTTP 422.
3. **UCGE challenge attribution:** `challenge_sync_status` is `"NOT_IMPLEMENTED"`; deferred to Phase 3.
