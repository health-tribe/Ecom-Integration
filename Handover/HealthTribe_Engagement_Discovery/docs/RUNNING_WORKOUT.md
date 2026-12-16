# Running, Workout & Other Health Activities

- **Running (`lib/features/challenges/services/run_tracker.dart`, `run_challenge_store.dart`, `running_repository.dart`, `running_sync_coordinator.dart`):**
  - **Local Persistence:** Hive box `running_v1` (`<accountId>:session:<runId>` + `<accountId>:fix:<runId>:<index>`).
  - **Local Completion vs Server Ack:** `RunTracker._finish()` writes `RunState.completed` -> `RunState.pendingSync` locally. **Authoritative server ack** occurs only in `RunningQueue._syncOne` (`running_repository.dart:382-400`) when `POST /api/v1/activity/running/complete` (or `409` reconcile via `detail`/`history`) returns `RunReceipt.isCompleted` (`status == 'COMPLETED' && validationStatus == 'ACCEPTED'`) with non-empty `session_id` -> transitions to `RunState.synced`.
  - **Idempotency:** `client_session_id` UUID v4; exponential backoff retry (30s..3600s).
- **Workouts (`WorkoutSessionService`, `lib/core/services/workout_session_service.dart`):**
  - `POST /api/workout/start`, `GET /api/workout/{sessionId}`, `POST /api/workout/progress`, `POST /api/workout/pause`, `POST /api/workout/resume`, `GET /api/workout/session/{sessionId}`, `POST /api/workout/complete`, `POST /api/workout/challenge-update`.
  - Statuses: `WorkoutSessionStatus` (`ACTIVE`, `PAUSED`, `COMPLETED`, `ABORTED`).
- **Meditation / Mindfulness:** `SessionService` (`lib/core/services/mm_session_service.dart`) tracks playback via `POST /api/user/history` + `MindMirrorLocalStore` offline queue.
- **Sleep:** Read from HealthKit / Health Connect (`SLEEP_SESSION`) and synced via `POST /api/health/sync-hub` or `POST /api/health/vitals` (`metric_type: 'sleep'`).
- **Water Intake:** **Not implemented** as a standalone service/endpoint (only target calculation `weightKg * 35 ml` in `CaloriePlanCalculator` and UI label in `NutritionActionStrategy`).
