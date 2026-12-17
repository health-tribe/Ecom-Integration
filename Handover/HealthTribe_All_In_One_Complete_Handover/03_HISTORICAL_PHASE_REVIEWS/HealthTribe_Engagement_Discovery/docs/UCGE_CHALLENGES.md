# Unified Challenge & Gamification Engine (UCGE)

- **Primary Service:** `OfficialChallengesService.instance` (`lib/features/challenges/services/official_challenges_service.dart`) + `DiscoverChallengesNotifier` (`lib/features/challenges/providers/discover_challenges_provider.dart`).
- **Endpoints:**
  - `GET /api/challenges-v2/official/available` (Hive cache 30m)
  - `GET /api/challenges-v2/official/{id}/overview` (Hive cache 12h)
  - `POST /api/challenges-v2/official/{id}/join`
  - `GET /api/challenges-v2/official/enrollments`
  - `GET /api/challenges-v2/official/{id}/progress`
  - `GET /api/challenges-v2/official/{id}/rewards`
  - `POST /api/challenges-v2/official/{id}/check-in`
  - `POST /api/challenges-v2/official/{id}/quit`
- **Activity Sources:** `NUTRITION_DIARY`, `NUTRITION_SCAN`, `STEP_COUNT`, `STORY`, `MANUAL` (and `RUNNING` / `GPS_RUNNING` / `RUNNING_DISTANCE` currently gated off in official service).
- **Status Values (`official_challenge_models.dart`):**
  - Challenge `status`: `ONGOING`, `COMPLETED`, `ABORTED`, `EXPIRED`
  - `enrollmentStatus`: `ACTIVE`, `COMPLETED`, `ABORTED`
  - Day `status`: `COMPLETED`, `MISSED`, `CURRENT`, `UPCOMING`
  - Activity `status`: `PENDING`, `COMPLETED`
  - Reward `reversalStatus`: `NONE`, `PENDING`, `REVERSED`, `PARTIAL`
- **Legacy V1:** `RemoteChallengesRepository` (`/api/v1/challenges*`) and `BuddyService` (`/api/challenges-v2/buddy*`) coexist for legacy flows.
