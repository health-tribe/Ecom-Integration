# Health Tribe — Startup Optimization & Stabilization Master Report (Phases 0–8D)

## 1. Master Verification Matrix

| Phase | Original Problem | Implemented Solution | Key Modified Files | Automated Tests | Status |
| :---: | :--- | :--- | :--- | :--- | :---: |
| **0** | Unknown startup bottlenecks | Read-only architecture, network, cache, and rendering audit | `phase0_startup_performance_audit.md` | N/A (Audit) | **PASS** |
| **0A** | Series Programs loaded unconditionally on `DiscoverPage` | Feature-flagged (`discoverSeriesProgramsEnabled`, default `false`) gating UI, Hive, and `GET /api/v1/series` | [feature_flags.dart](../../../lib/core/config/feature_flags.dart), [discover_page.dart](../../../lib/features/discover/presentation/screens/discover_page.dart) | `phase1b_story_gating_test.dart`, `discover_challenges_cache_test.dart` | **PASS** |
| **1A** | Duplicate challenge catalog calls + up to 16 overview prefetches | Synchronous single-flight `_activeFetch` + `_loadEpoch`; removed startup `prefetchOverviews` | [discover_challenges_provider.dart](../../../lib/features/challenges/providers/discover_challenges_provider.dart), [auth_controller.dart](../../../lib/features/auth/domain/auth_controller.dart) | `phase1a_challenges_startup_test.dart` (**7/7**) | **PASS** |
| **1B** | `StoryProvider` fetched 3 story feeds even when hidden by dynamic filters | Gated `StoryProvider.initIfNeeded()` on confirmed empty dynamic filters + enabled flag | [discover_page.dart](../../../lib/features/discover/presentation/screens/discover_page.dart) | `phase1b_story_gating_test.dart` (**10/10**) | **PASS** |
| **2** | URI-only `api_http_cache`, no logout wipe, unscoped health/rewards caches | SHA-256 account-scoped `v2:` keys, `_sessionEpoch`, `no-store` enforcement, logout clearing | [dio_client.dart](../../../lib/core/network/dio_client.dart), [health_provider.dart](../../../lib/core/services/health_provider.dart), [tribe_rewards_service.dart](../../../lib/features/rewards/services/tribe_rewards_service.dart) | `phase2_cache_security_test.dart` (**16/16**) | **PASS** |
| **3** | 3 blocking sequential onboarding APIs before `BottomNavShell` | `SecureStore` `OnboardingRoutingSnapshot` (7d TTL) + single-flight background revalidation + concurrent tribe check | [onboarding_routing_snapshot.dart](../../../lib/features/auth/domain/onboarding_routing_snapshot.dart), [auth_switch_gate.dart](../../../lib/features/auth/presentation/auth_switch_gate.dart), [onboarding_service.dart](../../../lib/core/services/onboarding_service.dart), [buddy_service.dart](../../../lib/core/services/buddy_service.dart) | `phase3_onboarding_fast_path_test.dart` (**13/13**) | **PASS** |
| **4** | Mandatory `2,250 ms` splash animation wait + splash-owned `restoreSession()` | Readiness-driven `AuthSwitchGate`, single-flight `restoreSession()`, `300ms` non-blocking splash + `250ms` cross-fade | [splash_screen.dart](../../../lib/splash_screen.dart), [auth_switch_gate.dart](../../../lib/features/auth/presentation/auth_switch_gate.dart), [auth_controller.dart](../../../lib/features/auth/domain/auth_controller.dart) | `phase4_readiness_splash_test.dart` (**7/7**) | **PASS** |
| **5** | Uncoordinated tab/page fetches & rapid filter switch races | Per-tab/page single-flight `_inFlightTabRequests`, `_sessionEpoch`, `_tabGeneration`, inactive `no-store` eviction | [discovery_provider.dart](../../../lib/features/discover/providers/discovery_provider.dart) | `phase5_dynamic_discovery_test.dart` (**11/11**), `dynamic_discovery_test.dart` (**7/7**) | **PASS** |
| **6** | Nested `shrinkWrap` lists, full-page rebuilds, `StoryCard` over-subscription | `CustomScrollView` + `SliverList.builder`, `.select(...)` section isolation, `StoryCard` decoupling, `320x320` image cache sizing | [discover_page.dart](../../../lib/features/discover/presentation/screens/discover_page.dart), [story_card.dart](../../../lib/features/stories/presentation/widgets/story_card.dart), [discover_challenge_card.dart](../../../lib/features/challenges/presentation/widgets/discover_challenge_card.dart) | `phase6_rendering_architecture_test.dart` (**4/4**) | **PASS** |
| **7** | Outgoing fade exposure on lock/logout, unbounded restore, permission race | Immediate `0ms` concealment on lock/logout, `8s` `restoreTimeout`, single-flight `AppPermissionService` | [auth_switch_gate.dart](../../../lib/features/auth/presentation/auth_switch_gate.dart), [auth_controller.dart](../../../lib/features/auth/domain/auth_controller.dart), [app_permission_service.dart](../../../lib/core/services/app_permission_service.dart) | `phase7_security_lifecycle_test.dart` (**4/4**) | **PASS** |
| **8A–8B** | 72 repo test failures (`RC-01..RC-11`) & cleartext/env fallback vulnerability | Audit inventory + fail-closed `Env.validateApiBaseUrl`, `api.healthtribe.co.in` default, `DioClient` routing, `usesCleartextTraffic="false"` | [env.dart](../../../lib/core/config/env.dart), [api_endpoints.dart](../../../lib/core/constants/api_endpoints.dart), [AndroidManifest.xml](../../../android/app/src/main/AndroidManifest.xml) | `api_environment_test.dart` (**17/17**) | **PASS** |
| **8C** | Moderation count drift (`RC-02`), missing report `clientRequestId` (`RC-03`), empty catalog test failures (`RC-04`) | `FollowNotifier.refreshAfterModeration`, UUID v4 `clientRequestId` persistence across retries, test-only `SeededChallengesRepository` | [follow_provider.dart](../../../lib/core/providers/follow_provider.dart), [report_content_dialog.dart](../../../lib/features/profile/presentation/widgets/report_content_dialog.dart), [seeded_challenges_repository.dart](../../../test/helpers/seeded_challenges_repository.dart) | `phase8c_moderation_p1_test.dart` (**3/3**), 7 core challenge suites (**65/65**) | **PASS** |
| **8D** | 29 remaining failures (`RC-05..RC-11`), mock story fallback, Hive/async teardown races, residual P0 security gaps | Removed `StoryProvider._defaultChallengePosts`; fixed `HiveService.closeAll()` pending-open barrier & moderation account scoping; `Env.approvedProdHosts`; profile-only HTTP config; onboarding/storage write barriers; reconciled all 72 CSV rows | [story_provider.dart](../../../lib/features/stories/providers/story_provider.dart), [hive_service.dart](../../../lib/core/services/hive_service.dart), [blocked_accounts_page.dart](../../../lib/features/settings/account/blocked_accounts_page.dart), [profile_challenges_tab.dart](../../../lib/features/profile/tabs/profile_challenges_tab.dart), [phase8d_security_closure_test.dart](../../../test/phase8d_security_closure_test.dart) | **60 / 60 suites (`478 / 478` PASS)**, `flutter analyze` **0 issues** | **PASS** |

---

## 2. Startup Architecture Overview

```mermaid
flowchart LR
    subgraph Before["Before (Phase 0 Baseline)"]
        B1["Splash (2,250ms fixed wait)"] --> B2["3 Sequential Onboarding APIs"]
        B2 --> B3["DiscoverPage (15-22+ APIs: 2x Catalog, 16x Overview, 3x Stories, Series, Discovery)"]
        B3 --> B4["SingleChildScrollView + 4x shrinkWrap Lists"]
    end
    subgraph After["After (Phases 0A-8D)"]
        A1["AuthSwitchGate (0ms mandatory wait, 8s bounded restore, 0ms lock concealment)"] --> A2["Trusted Snapshot Fast Path (7d TTL, 0 blocking onboarding APIs)"]
        A2 --> A3["DiscoverPage (1x Catalog, 0 Overviews, 0 Series, 0 Mock Stories, no-store Dynamic Filters)"]
        A3 --> A4["CustomScrollView + Lazy Slivers + Isolated Selectors"]
    end
```

---

## 3. Baseline & Hardware Benchmarking Status

- **Historical Pre-Phase 7A Measurement (`24116RNC1I`, unauthenticated profile build, `sample_size: 1`):** `1,169.9 ms` first frame, `1,188.8 ms` rasterized (not re-measured post-Phase 8D; unauthenticated only).
- **Remaining External Verification (Outside Repository Control):**
  - Authenticated returning-user physical-device cold/warm 10-run benchmark and DevTools scroll/memory capture ([authenticated_device_benchmark_guide.md](./authenticated_device_benchmark_guide.md)) — **BLOCKED** pending authorized signed-in credentials.
  - iOS release archive (`flutter build ipa --release`) & physical iOS profiling — **BLOCKED** on Windows host (requires macOS + Xcode).
