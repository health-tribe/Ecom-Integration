## Running contract proposal · 2026-12-13

Flutter only. ApiRunningRepository is disabled and has no startup registration. RunningQueue checks account ownership before requests and after awaits. Keep ingestion, automatic retries and official enrollment disabled pending verification. Fixtures cannot acknowledge sync.

All paths use the authenticated ApiClient under /api/v1/activity/running.

- POST /start accepts client_session_id (UUID v4) and started_at (UTC ISO 8601). Make replay idempotent per authenticated account and client ID, including offline runs started retrospectively.
- POST /complete adds ended_at, total_paused_seconds and points. Each point has zero-based sequence_number and segment_index, latitude, longitude, accuracy_metres, optional altitude_metres and recorded_at (UTC). Never bridge segments.
- GET /history returns items. GET /{session_id} returns one session. Proposed receipt fields are client_session_id, session_id, status and distance_metres. Only a matching synced receipt with server ID and valid distance supersedes local metres. Rejected is terminal. Retry transient failures with the same UUID.

OfficialRunConfig consumes challenge_id, config_version_id, enrollment_id, target_distance, target_unit, duration_days, aggregation_type, completion_rules and backend_confirmed_progress. No promotional targets or local completion feed this progress.

Before rollout confirm server status and error codes, idempotency, point limits, history pagination, account binding through token refresh, route retention, official source identifiers, enrollment attribution, reconciliation and server-only rewards. Confirm whether promotional runs are eligible for upload before connecting the queue.
