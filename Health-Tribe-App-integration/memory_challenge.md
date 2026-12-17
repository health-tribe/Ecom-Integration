## Running contract proposal · 2026-12-13

Flutter only. ApiRunningRepository is disabled and has no startup registration. RunningQueue checks account ownership before requests and after awaits. Keep ingestion, automatic retries and official enrollment disabled pending verification. Fixtures cannot acknowledge sync.

All paths use the authenticated ApiClient under /api/v1/activity/running.

- POST /start accepts client_session_id (UUID v4) and started_at (UTC ISO 8601). Make replay idempotent per authenticated account and client ID, including offline runs started retrospectively.
- POST /complete adds ended_at, total_paused_seconds and points. Each point has zero-based sequence_number and segment_index, latitude, longitude, accuracy_metres, optional altitude_metres and recorded_at (UTC). Never bridge segments.
- GET /history returns items. GET /{session_id} returns one session. Proposed receipt fields are client_session_id, session_id, status and distance_metres. Only a matching synced receipt with server ID and valid distance supersedes local metres. Rejected is terminal. Retry transient failures with the same UUID.

OfficialRunConfig consumes challenge_id, config_version_id, enrollment_id, target_distance, target_unit, duration_days, aggregation_type, completion_rules and backend_confirmed_progress. No promotional targets or local completion feed this progress.

Before rollout confirm server status and error codes, idempotency, point limits, history pagination, account binding through token refresh, route retention, official source identifiers, enrollment attribution, reconciliation and server-only rewards. Confirm whether promotional runs are eligible for upload before connecting the queue.

## Stage 1A Final Hardening · 2026-12-17

Canonical middleware reconciliation (`htt-flutter` / `health-tribe-middleware-reference`, branch `local-testing`) confirms existing live endpoints are `POST /api/v1/activity/running/start`, `POST /api/v1/activity/running/{session_id}/complete`, `GET /api/v1/activity/running/history`, `GET /api/v1/activity/running/{session_id}`, `POST /api/v1/activity/running/{session_id}/abort`, and `POST /api/v1/activity/running/admin/sessions/{session_id}/invalidate`. Live validator parity uses WGS-84 mean radius `6371008.8` m, max speed `10.0` m/s, max accuracy `30.0` m, min step `3.0` m, max signal gap `30` s, clock skew tolerance `300` s, and `points` max length `20000` per `/complete`. `is_running_rewards_enabled()` remains `false` by default in `activity_adapters.py`.

Client runs exceeding `20,000` GPS points are preserved locally as `permanentOversizedPayload` without truncation or infinite retries; `RunningRepository.buildChunkedPointBatches(maxPointsPerChunk: 5000)` prepares the proposed chunked upload path pending backend support for `POST /api/v1/activity/running/{session_id}/points`. Admin master queue endpoints (`GET /admin/sessions`, `GET /admin/stats`, `POST /admin/sessions/{session_id}/reconcile`) remain proposed contracts (not yet implemented in middleware or Admin host).

RunChallengeStore legacy migration no longer assumes `RunState.synced` without server receipt (`RunState.unverifiedLegacy` is used when legacy sync proof is missing), verifies Hive route segment + point count completeness (`verifyHiveRouteComplete`) before legacy compaction, strips `publicRoute` from `SharedPreferences` summaries (hydrating from Hive `:public_route:<id>`), and supports restart-safe recovery. RunHealthDeduplication replaces naive overlap with source/session/activity/timing-aware matching wired into `HealthSyncService` (`configureGpsRunWindowLoader`).
