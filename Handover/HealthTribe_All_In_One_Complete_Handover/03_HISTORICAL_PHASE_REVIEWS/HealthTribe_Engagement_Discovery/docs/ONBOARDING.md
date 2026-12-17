# Onboarding & Activation

- **Stages (`OnboardingStage`, `lib/features/auth/presentation/auth_switch_gate.dart:27-31`):** `goals` -> `tribeSelection` -> `home`.
- **Backend Endpoints (`OnboardingService`, `lib/core/services/onboarding_service.dart`):**
  - `GET /api/v1/me/onboarding` -> `OnboardingProgress` (`ver`, `answered_count`, `total_count`, `missing_fields`, `remaining_fields`, `completed`, `done_at`) + `tribe_matches`.
  - `PATCH /api/v1/me/onboarding` -> partial step save (resumable).
  - `POST /api/v1/me/onboarding/complete` -> marks `completed = true`.
  - `GET /api/v1/me/tribe-matches` -> recommended tribes.
- **Fast-Path Snapshot (`OnboardingSnapshotStore`, `lib/features/auth/domain/onboarding_routing_snapshot.dart`):**
  - Stored in `SecureStore` under `ht.onboarding_snapshot_v1.<accountId>` with 7-day TTL (`defaultTtl`). Revalidates in background on startup.
- **Completion Conditions:** `AuthProvider.hasProfileName` (non-placeholder name) + `OnboardingProgress.completed == true` + official tribe membership (`OnboardingService.checkOfficialTribeMembership`).
- **First-Activity Flags:** No dedicated `first_meal_logged` or `first_steps_synced` flags exist in `OnboardingService`; however, Silver Club tasks (`lib/features/rewards/providers/silver_club_rewards_provider.dart`) track `complete_profile`, `log_first_meal`, `connect_health`, and `meal_challenge`.
