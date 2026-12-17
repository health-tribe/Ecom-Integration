# Application Architecture

Health Tribe uses a hybrid **feature-first + shared core** Flutter architecture (`lib/core/` + `lib/features/` + `lib/app/`).

- **State Management:** `flutter_riverpod` (`ProviderScope` in `lib/main.dart:124`) bridged with legacy `ChangeNotifier` singletons (`lib/core/providers/app_providers.dart` wraps `AuthProvider`, `HealthProvider`, `HomeOrchestrator`, `StoryProvider`). Newer modules (`AuthController`, `CommerceController`, `OfficialChallengesNotifier`, `DiscoverChallengesNotifier`, `ClubProgressController`, `FeatureFlagsNotifier`) use Riverpod `Notifier` / `StateNotifier` / `AsyncNotifier`.
- **Networking:** Dual-client setup:
  - Primary: `DioClient.instance` (`lib/core/network/dio_client.dart`) and `ApiClient` (`lib/core/network/api_client.dart`) with `AuthInterceptor` (`QueuedInterceptor`), `ApiEnvironmentInterceptor` (origin check + no redirects), and `buildPinnedAdapter()` (`cert_pinning.dart`, SPKI SHA-256 pinning in `prod`).
  - Legacy: `ApiService` (`lib/core/services/api_service.dart`, `package:http`) used by `AuthProvider`, `OnboardingService`, `NutritionService`, `WorkoutSessionService`, `BugReportService`, `NotificationService`.
- **Feature Flags:** `FeatureFlagsNotifier` (`lib/core/config/feature_flags.dart`) fetches `GET /api/config/features` with `SharedPreferences` 5-minute TTL cache and compile-time `bool.fromEnvironment` fallbacks.
