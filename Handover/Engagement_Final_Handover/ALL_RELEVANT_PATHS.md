# Master Path Registry (`ALL_RELEVANT_PATHS.md`)

Legend: `RO` = Read-Only / Do Not Modify | `EDITABLE_HOST` = Engagement host adapter/test scope | `PRESERVE_SHARED` = Shared host file with concurrent work | `PORTABLE` = Repository-relative path inside ZIP/repo.

## 1. Root Workspaces, Archives & Environments
| Purpose | Mac Absolute Path | Windows Equivalent / Source | Portable / Relative Path | Ownership | Exists | Mode |
|---|---|---|---|---|---|---|
| **Original Untouched Flutter Repo** | `/Users/nirmalapanchole/Documents/Health-Tribe-App` | N/A (Mac local clone) | `.` (at `c9d403f`) | Upstream App Team | Verified (`True`) | `RO` |
| **Pre-Integration Repo Backup Archive** | `/Users/nirmalapanchole/health-tribe-integrations/backups/Health-Tribe-App_c9d403f_pre_integration_20261216_145758.tar.gz` | N/A | `backups/Health-Tribe-App_c9d403f_pre_integration_20261216_145758.tar.gz` | Release Backup | Verified (`True`) | `RO` |
| **Integration Worktree (`feat/engagement-v042-integration`)** | `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration` | N/A | `.` (base `148e1ac`) | Engagement Integration | Verified (`True`) | `EDITABLE_HOST` |
| **Final Handover Destination** | `/Users/nirmalapanchole/health-tribe-integrations/Handover/Engagement_Final_Handover` | N/A | `Handover/Engagement_Final_Handover/` | Handover Bundle | Verified (`True`) | `RO` (Output) |
| **Frozen Standalone Archive** | `/Users/nirmalapanchole/health-tribe-integrations/Handover/HealthTribe_Engagement_V0.4.2.zip` | N/A | `Handover/HealthTribe_Engagement_V0.4.2.zip` | Engagement Core Team | Verified (`True`) | `RO` |
| **Prior Integration Review Folder** | `/Users/nirmalapanchole/health-tribe-integrations/Handover/HealthTribe_Engagement_Integration_Review` | N/A | `Handover/HealthTribe_Engagement_Integration_Review/` | Audit Reference | Verified (`True`) | `RO` |
| **Canonical Backend Extraction** | `/Users/nirmalapanchole/health-tribe-integrations/reference/backend_extraction/Customer_Support_Canonical_Backend_Extraction` | `c:\aws_Local_testing\backend` (`89a457f3`) | `reference/backend_extraction/Customer_Support_Canonical_Backend_Extraction/` | Backend Team | Verified (`True`) | `RO` |
| **Local Backend Base URL** | `http://192.168.1.15:8000` (local Postgres `healthtribe`) | `http://192.168.1.15:8000` | Configured in local `api_endpoints.dart` | Backend Local Server | Unreachable at packaging | `RO` |

## 2. Frozen Standalone Package & Host Integration Module (`EDITABLE_HOST` vs `RO`)
| Path (Portable Repo-Relative) | Mac Absolute Path (`.../Health-Tribe-App-integration/...`) | Purpose & Ownership | Verified | Mode |
|---|---|---|---|---|
| `packages/healthtribe_engagement/` | `/Users/nirmalapanchole/health-tribe-integrations/Health-Tribe-App-integration/packages/healthtribe_engagement` | Frozen V0.4.2 pure Dart core (`93/93`), flutter_bridge, contracts, fixtures, tests, excluded `example/` | `True` | `RO` (Frozen) |
| `lib/core/services/engagement/engagement_coordinator.dart` | `.../lib/core/services/engagement/engagement_coordinator.dart` | Single authoritative coordinator, kill switch (`false`), `_sessionEpoch`, tap & revalidation orchestration | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/engagement_hooks.dart` | `.../lib/core/services/engagement/engagement_hooks.dart` | Safe post-success hooks from app domain services | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/engagement_identity.dart` | `.../lib/core/services/engagement/engagement_identity.dart` | Canonical `public.profiles.id` UUID validation (rejects email/phone/Cognito aliases) | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/engagement_kv_store.dart` | `.../lib/core/services/engagement/engagement_kv_store.dart` | `LocalCacheStore` SQLite KV bridge (`engagement_v1_` prefix) + in-memory test store | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/host_external_notification_inventory.dart` | `.../lib/core/services/engagement/host_external_notification_inventory.dart` | Reserves `[900000..999000]`; enumerates Meal (`[0..20000]`, `999999`) & Challenge (`[800000..899999]`) | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/host_read_adapters.dart` | `.../lib/core/services/engagement/host_read_adapters.dart` | `HostDioReadTransport`, `HostContractNormalizer` (`INT-01..03`, `INT-07`), `HostDomainSnapshotAdapter` | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/host_reward_context.dart` | `.../lib/core/services/engagement/host_reward_context.dart` | `HostRewardContextStore` + `HostPayloadEnrichingDriver` (`INT-08` `challengeId != eligibilityId`) | `True` | `EDITABLE_HOST` |
| `lib/core/services/engagement/host_navigation_adapter.dart` | `.../lib/core/services/engagement/host_navigation_adapter.dart` | `buildHostNavigationAdapter` mapping 11 `HostDestination` routes strictly to existing screens | `True` | `EDITABLE_HOST` |

## 3. Existing Application Integration Touchpoints & Config
| Repo-Relative Path | Purpose | Concurrent Work Note | Exists | Mode |
|---|---|---|---|---|
| `pubspec.yaml` / `pubspec.lock` / `analysis_options.yaml` | Local package deps (`healthtribe_engagement`, `_flutter`) & `packages/**` lint exclude | Engagement dependency patch | `True` | `PRESERVE_SHARED` |
| `lib/core/constants/api_endpoints.dart` | Local backend URL (`192.168.1.15:8000`) | Excluded from Developer Source ZIP by design | `True` | `RO` / Local |
| `lib/main.dart` | Non-blocking `initializeAsync()` + `didChangeAppLifecycleState` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/auth/domain/auth_controller.dart` | `onAuthenticated(t.userId)` / `onLoggedOut` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/auth/presentation/account_lifecycle_gate.dart` | `onAccountLifecycleStatus` (`/api/v1/account/status`) | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/core/services/reminder_preferences_service.dart` | `syncPreferences(preferences)` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/core/services/notification_action_coordinator.dart` | `[900000..999000]` tap routing (`engagement_open`) | **SHARED WITH CUSTOMER SUPPORT** (`open_support_*`) — use 3-hunk merge | `True` | `PRESERVE_SHARED` |
| `lib/core/services/onboarding_service.dart` | `onOnboardingProgress` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/core/services/nutrition_service.dart` | `onMealSaved` (`addDiaryEntry`/`saveMealBatch` only) | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/core/services/activity_steps_service.dart` | `onStepsSynced` (HTTP 200 confirmation) | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/core/services/health_sync_service.dart` | `onHealthDeviceConnected` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/core/services/workout_session_service.dart` | `onWorkoutCompleted` (`completeSession`) | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/challenges/providers/running_sync_coordinator.dart` | `onRunsSynced` (`syncedCount > 0`) | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/challenges/services/official_challenges_service.dart` | `onChallengeJoined` & `onChallengeProgressUpdated` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/rewards/services/tribe_rewards_service.dart` | `onRewardClaimed` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/rewards/services/wallet_conversion_service.dart` | `onWalletUpdated` | Pure Engagement hook | `True` | `PRESERVE_SHARED` |
| `lib/features/commerce/providers/commerce_controller.dart` | `onCommerceObserved` (cart refresh/edit, checkout, payment, order) | Pure Engagement hook | `True` | `PRESERVE_SHARED` |

## 4. Reference Backend Extraction Paths (Mac Read-Only Mirror of Windows `c:\aws_Local_testing\backend`)
Prefix below on Mac: `{EXT_ROOT}/source/backend/` (Windows: `c:\aws_Local_testing\backend\`). Every file below verified `True`:
- `core/auth_deps.py`, `core/canonical_identity.py`, `core/auth_utils.py`
- `routers/commerce_checkout.py`, `routers/commerce_orders.py`, `routers/activity.py`, `routers/nutrition.py`, `routers/challenges.py`, `routers/wallet.py`, `routers/onboarding.py`
- `services/wallet_service.py`, `services/commerce_orders.py`
- `integrations/payment.py`, `integrations/notification_delivery.py`, `integrations/onesignal.py`

## 5. Tests, Existing Destinations, Notification Assets & Figma References
- **Host Engagement Tests:** `test/engagement_integration/{contract_verification_test.dart, notification_and_navigation_test.dart, e2e_regression_i8_i9_test.dart}`
- **Standalone V0.4.2 Tests:** `packages/healthtribe_engagement/test/*.dart` (`7` files, `80` tests) + `flutter_bridge/test/timezone_test.dart` (`4`) + `example/test/widget_test.dart` (`1`)
- **Existing Baseline Regression Tests Referenced:** `test/{phase1_real_cart_test.dart, phase1_real_cart_repo_test.dart, prd047_checkout_reservation_test.dart, account_lifecycle_gate_test.dart, meal_logging_widget_and_reminder_test.dart, challenge_reminder_service_test.dart}`
- **Existing Navigation Destination Screens (`RO`):** `goals_onboarding_page.dart`, `auth_switch_gate.dart`, `profile_page.dart`, `health_dashboard_screen.dart`, `nutritionpage.dart`, `full_camera_screen.dart`, `challenge_hub_page.dart`, `run_challenge_page.dart`, `local_meal_challenge_page.dart`, `discover_page.dart`, `wallet_activity_screen.dart`, `tribe_rewards_screen.dart`, `product_screen.dart`, `cart_screen.dart`, `order_screens.dart`, `razorpay_checkout_page.dart`, `contact_support_page.dart`, `meal_reminder_settings_page.dart`, `friends_share_page.dart`
- **Existing Reused Notification Assets (`RO`):** `assets/images/reminders/{breakfast,lunch,dinner}-reminder.jpg`, `android/app/src/main/res/drawable-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_stat_healthtribe.png`, `android/app/src/main/res/drawable/{ic_stat_onesignal_default.xml,ic_widget_mic.xml,shutter.webp}`
- **Verified Figma Files (`RO`):** `G4mbhkDGnL0x50vlNR5MmI` (`9015:1547`, `12016:10600` Discover/M01 — from `docs/app_upgrade/migration_memory.md:24`), `G4mbrcayN2kY27PsqtDaqO` (`Break-the-Loop` — from `lib/shared/widgets/invite_friend_dialog.dart:10`)
