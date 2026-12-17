# Flutter working tree audit • 14 December 2026

Read [the decision brief](20_flutter_audit_findings_and_decisions.md) first. Evidence comes from the working tree including uncommitted files. Line numbers reflect that snapshot. The branch alone cannot reproduce it.

## Baseline

- C:\Project\HealthTribe\Health-Tribe-App • aws-production-migration • cafa427ecc609de739ee10ba3010250b0ec1a9e8 • Challenge and rewards
- 20 modified and three untracked items before documentation. Backup status unknown. In particular, running_repository.dart is untracked while tracked files import it.
- pubspec.yaml declares 1.0.16+19 and Dart ^3.9.2. Installed C:\flutter cache metadata reports Flutter 3.47.6 and bundled Dart 3.13.5. No SDK startup, dependency resolution, analysis, test, build, server or deployment commands. **Build and current test status UNKNOWN.**
- Android and iOS details in [16](16_native_platform_audit.md). All 14 expected reference files were available in Health_Tribe_App_Upgrade_Audit_v4.zip. The checkout had no docs/app_upgrade before this audit. Use the original archive as the source of 01–10 and registries. No root README or AGENTS.md located. Historical performance and release reports cover earlier conditions.

```text
 M android/app/build.gradle.kts
 M ios/Runner/Info.plist
 M lib/features/challenges/domain/models/challenge_widget_config.dart
 M lib/features/challenges/domain/models/official_challenge_overview.dart
 M lib/features/challenges/presentation/screens/local_meal_challenge_page.dart
 M lib/features/challenges/presentation/screens/run_challenge_page.dart
 M lib/features/challenges/presentation/screens/run_tracking_page.dart
 M lib/features/challenges/presentation/widgets/run_challenge_ui.dart
 M lib/features/challenges/presentation/widgets/run_route_preview.dart
 M lib/features/challenges/providers/discover_challenges_provider.dart
 M lib/features/challenges/services/local_meal_challenge_store.dart
 M lib/features/challenges/services/official_challenges_service.dart
 M lib/features/challenges/services/run_challenge_store.dart
 M lib/features/challenges/services/run_tracker.dart
 M lib/features/challenges/services/run_your_way_widget.dart
 M lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart
 M pubspec.lock
 M pubspec.yaml
 M test/local_meal_challenge_test.dart
 M test/run_challenge_test.dart
?? lib/features/challenges/services/running_repository.dart
?? memory_challenge.md
?? memory_challenge_frontend.md
```

## Entry, navigation and ownership

1. lib/main.dart:33–108 main initializes services including Hive and launches ProviderScope. MyApp places AuthSwitchGate under HealthTribeUpgradeGate at 192–196. Firebase analytics observer and fatal error handlers at 114–117, 200 are initialization-dependent. Preserve startup order and PerfProbe boundaries. Measure time to usable content after changes, including a cold offline launch.
2. lib/features/auth/presentation/auth_switch_gate.dart:281–298 restores the session. Lines 365–396 separate splash, PhoneLoginPage, biometric and profile readiness. Preserve unresolved, retry and cached-profile branches. lib/core/providers/app_providers.dart:15–35 binds orchestrators and legacy ChangeNotifiers beside lib/features/auth/domain/auth_controller.dart:414. Overriding only one changes which identity downstream widgets see.
3. lib/app/scaffold/bottomnavigation.dart:64–82 has separate page and navigation indices. Camera, KliK, Discover, stories and profile cannot be reordered by replacing numeric indices in one widget. lib/features/commerce/presentation/commerce_routes.dart:26–64 pushes/replaces MaterialPageRoute. lib/core/services/deep_link_service.dart:31–44 handles initial and stream links. lib/core/services/widget_navigation_coordinator.dart:106–114 selects local challenge destinations by ID. Test restoration, stale links, nested sheets, platform back and tab reselection. CSV 12 records constructor edges, including embedded views.
4. lib/core/constants/api_endpoints.dart:9–24 and lib/core/config/env.dart are separate configuration references. lib/core/network/api_client.dart:11–38 normalizes /api, unwraps data and supports skipAuth. Lines 145–187 wire environment interception, the pinned adapter, AuthInterceptor and raw refresh client. lib/core/network/dio_client.dart:146–175 builds a separate Dio stack. lib/core/services/api_service.dart:14–18,86–180,590–665 uses HTTP, request headers, three-attempt setting, 25-second timeout, envelope handling and 401 retry. Reconcile actual environment overrides before moving any consumer. Never log payloads to correlate retries. See 19 for guard differences.
5. lib/core/database/app_database.dart:5–37,115–145 opens SQLite schema v4. lib/core/database/nutrition_local_store.dart:101–125,203–235 manages transactional records. lib/core/database/sync_queue_store.dart:19–46 scopes pending work and excludes unassigned legacy rows in the shown fallback. Hive overview, preferences, secure vault, file caches and SQLite have different lifetimes. Preserve per-account partition and queue identity. No schema or retention changes are implied.

## Challenges and KliK

- lib/features/challenges/providers/challenges_provider.dart:8–16 chooses RemoteChallengesRepository with LocalChallengesRepository fallback and a coordinator. lib/features/challenges/services/challenges_repository.dart:299–483 covers /api/v1/challenges, enrollment, evidence and award calls. lib/features/challenges/services/challenges_coordinator.dart:960–990 projects state to ChallengeMockService. This legacy compatibility surface does not establish which backend rules ran.
- lib/features/challenges/providers/discover_challenges_provider.dart:107–110,272–311,419–427 reads a paged official catalog. lib/features/challenges/services/official_challenges_service.dart:150–180 checks session around Hive reads. Overview 283, join 414, enrollments 559, progress 651, rewards 736, check-in 779 and quit 853 use /api/challenges-v2/official. lib/features/challenges/presentation/screens/challenge_hub_page.dart:99–102,231–255,1558 consumes cached data, refreshes earned claims and handles quit. Preserve lib/features/challenges/presentation/widgets/challenge_progress_calendar.dart and lib/features/challenges/presentation/screens/challenge_history_summary_page.dart separately from the active detail route.
- lib/features/challenges/domain/models/official_challenge_models.dart:5–96,105–198,280–353 parses enrollment, configVersionId, activity target/aggregation, day and streak fields. lib/features/challenges/domain/models/official_challenge_overview.dart:87,191–248 parses running definitions including completion_rules. A version ID is evidence of transport only. Verify published immutability, pinned enrollments, instance attribution, timezone boundaries and historical replay in the backend. No second evaluator is warranted.
- lib/features/challenges/presentation/actions/activity_action_strategy.dart:226–230 registers diary, scan, steps, story and manual actions. The literal trace below separates labels from actual rule evaluation. STREAK is exercised in test/ucge_dynamic_challenge_test.dart:54–70. Generic ALL, ANY and ACTIVITY strings cannot establish rule semantics. Verify water, meditation, workout and sleep adapters before adding routes. Check unknown sources stay read-only and optional activities never block required completion.
- lib/features/nutrition/presentation/screens/nutritionpage.dart:142–160 defines NutritionScannerScreen with a fallback calorie goal. lib/features/nutrition/presentation/screens/full_camera_screen.dart:641,827–877 connects gallery and scanFood to review with inference IDs. lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart:141–182 handles quantities. lib/features/nutrition/presentation/screens/voice_logging_sheet.dart:120–167,418–473,1293–1326 uses cached conversation/history, simulated speech on simulator and chat messages. lib/core/services/app_speech_service.dart:20–47 gates simulator and microphone. A recognized transcript is not evidence of diary persistence.
- _handleAddToDiary at lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart:1181–1323 prevents concurrent submission. The normal path freezes IDs, submits one batch with optional enrollment and checks account before recordConfirmedMealSave. The +50 TP copy at 1302 needs a receipt check. lib/core/services/nutrition_service.dart:908–960 calls saveCompleteMeal and tolerates a four-second sync timeout. Local acceptance can precede server credit. Diary reads at 152–153, queue at 730–784, image scan at 1086 and chat at 1243 should remain integrated.
- lib/features/challenges/services/challenges_coordinator.dart:391–466 filters ai_scan, checks enrollment, optionally requires Breakfast/Lunch/Dinner, and keys credit by account, enrollment and date. lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart:1274 ties the triplet flag to returnOnMealLogged. This can suppress further same-day credits in that path. Preserve existing deduplication until the backend separates event eligibility, required daily count and payout cap.
- lib/features/challenges/presentation/screens/local_meal_challenge_page.dart:151–200 passes _saveMeal. The callback at lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart:1188–1206 returns early. lib/features/challenges/services/local_meal_challenge_store.dart:79–105,139–193 uses 30 days, 2 meal coins, 3 selfie coins, local cashback, one log per date and copied photos. The local path does not establish a canonical server meal. Test 7/14/30 days, one/two required meals, three eligible events, later post qualification, replay, revocation, daily cap and multiple enrollments against one diary group. Treat all numbers as cases, never policy.
- lib/features/challenges/presentation/screens/challenge_experience.dart:14–26 separates hub and local cards. lib/features/discover/presentation/screens/discover_page.dart:1539–1553 defaults both SHOW_LOCAL flags to !kReleaseMode. lib/features/challenges/domain/models/challenge_widget_config.dart:70–94 guards some official fallbacks but target defaults 15/3/6000 remain when explicit target and parseable goal are absent. lib/features/challenges/domain/models/challenge_task_config.dart:256,401 also exposes a 10000 step fallback. Check actual inputs before declaring user impact.

## Profile, commerce and discovery

- lib/features/profile/presentation/screens/profile_page.dart:183,337–342,600–611 composes MembershipProfileHeader, claim and wallet refresh, posts, challenges, health and victory. lib/features/profile/widgets/profile_header_section.dart:910 and lib/features/profile/presentation/widgets/silver_activation_sheet.dart:24 exist. lib/features/profile/user_profile_page.dart is a separate profile candidate. Verify brand permissions before mapping 12246:5637. No generic tier equivalence follows from color or rank.
- lib/features/profile/domain/membership_state.dart:4–16 models standard/silver/gold and task destinations. lib/features/profile/providers/membership_provider.dart:11,35–53,113–155,219–222 stores a tier and applies a 500 lifetime points threshold. claimSilverBadge defaults its override to success locally. Crucially lib/features/profile/presentation/widgets/basic_membership_claim_sheet.dart:65–101 first checks wallet identity and confirms rewards sync. lib/features/profile/presentation/screens/health_tribe_club_page.dart:187–207 also checks confirmation. Preserve these guards. lib/features/rewards/providers/silver_club_rewards_provider.dart:22 calls /api/wallet/silver-club/sync. lib/features/rewards/services/wallet_service.dart:11–39 loads balances, ledger and progress. lib/features/rewards/services/wallet_conversion_service.dart:27–79 separates options, preview and execution. See 19 for incompatible display rates.
- lib/features/discover/data/discovery_api_service.dart:24–61 calls discovery filters, content and stories. Published campaign order, referral attribution, sponsor eligibility, placement rights and notification art require admin evidence. lib/notification/notification.dart:41–66,632–681 reads, marks and acts on notifications via lib/core/services/notification_service.dart:79–107 with v2 and fallback reads.
- lib/features/commerce/providers/commerce_provider.dart:258–308 selects Hive addresses for unresolved accounts and API addresses for signed-in accounts. ApiCommerceRepository is wired and payment navigation builds RazorpayCheckoutPage. DemoCommerceRepository and demo_payment_sheet are separate artifacts. test/commerce_flow_test.dart:258 explicitly exercises demo data. Never infer production payment success from those fixtures.
- lib/features/commerce/data/repositories/commerce_repository.dart:158–167,252–298 loads products and details. lib/features/commerce/presentation/screens/shop_screen.dart:130–233 filters by supplied IDs and exposes search and inline product rows. lib/features/commerce/presentation/screens/product_screen.dart:114,389–403,460–473 selects listing and SKU details. Separate server category facets, saved filters, brands and seller policies remain unverified. Avoid a product model per example.
- lib/features/commerce/data/repositories/commerce_repository.dart:218–225 handles 409 quote replacement, 470–519 handles cart and wallet, 701–780 covers edits/coupons/checkout, 804–935 covers recovery, cancellation and payment, 1038–1059 maps shipments, 1099–1139 covers history, return options and submission. Reconcile eligibility, refund state, exchange restrictions and collection serviceability by listing and partner. A form alone cannot establish approval.

## Reading the inventories

All paths are repository-relative. ? means unresolved. Static extraction used declarations, strings and imports, without a Dart analyzer. File-level evidence applies to a candidate, not every transition or instance.

- 12 includes screen-like widgets, sheets, gates and embedded tabs. Constructor references within the file or direct importers can include declarations. Destination names are other known widgets in that file. Indirect builders, dynamic routes, private overlays and upstream auth/permissions need tracing. Figma candidates inherit file scope.
- 13 hashes local assets and selected platform resources. Filename matches include aliases and may collide. No hit does not imply unused. Dynamic server URLs and generated resources cannot be enumerated as local binaries. 14 includes private widgets, repeated class names, lexical family matches and DS families. Recommendations are review dispositions. NEW means no family match only.
- 15 contains HTTP call sites, helpers, manual multipart entries and repeated wrappers. EXISTING_PARTIAL identifies client evidence. It is not a unique endpoint count. Path expressions expand simple constants only. Inspect scope, alternate bases, fallback loops and nested interpolations. Async signatures are nearest candidates, request hints and error tokens are lexical. Import relationships up to two levels are possible consumers. Shared high fan-out clients suppress that expansion. Server permission and status remain unknown.
- 18 includes Dev Handoff, separate profile variants, INT/BIND, proposed operations and asset IDs. File/API candidates are contextual. NOT_VERIFIED preserves ambiguous samples, hidden journeys and admin-only operations. PENDING_API asks for confirmation. No backend absence is inferred. No independent Figma rendering or edge replay was performed.

## Declared asset paths and resolved direct packages

assets/images/ | assets/images/commerce/ | assets/images/buddy_matching/ | assets/images/reminders/ | assets/images/Reset/ | assets/music/ | assets/glb/ | assets/animations/ | cody-bot.json | shutter-lens.json

Package | Scope | Lock version
--- | --- | ---
app_links | main | 6.4.1
audio_session | main | 0.2.3
auto_size_text | main | 3.0.0
cached_network_image | main | 3.4.1
camera | main | 0.12.0+1
chewie | main | 1.13.1
country_flags | main | 4.1.2
crypto | main | 3.0.7
dio | main | 5.11.0
file_picker | main | 8.3.7
firebase_analytics | main | 11.6.0
firebase_core | main | 3.15.2
firebase_crashlytics | main | 4.3.10
flame | main | 1.35.1
flame_audio | main | 2.11.14
flutter | main | 0.0.0
flutter_image_compress | main | 2.4.0
flutter_launcher_icons | dev | 0.14.4
flutter_lints | dev | 5.0.0
flutter_local_notifications | main | 22.3.3
flutter_native_image_v2 | main | 1.1.5+1
flutter_native_splash | dev | 2.4.7
flutter_riverpod | main | 2.6.1
flutter_secure_storage | main | 8.1.0
flutter_svg | main | 2.2.4
flutter_test | dev | 0.0.0
font_awesome_flutter | main | 11.0.0
geocoding | main | 5.0.0
geolocator | main | 14.0.2
google_fonts | main | 8.1.0
google_mlkit_image_labeling | main | 0.12.1
google_mlkit_object_detection | main | 0.13.1
google_mlkit_pose_detection | main | 0.12.1
health | main | 13.3.1
hive | main | 2.2.3
hive_flutter | main | 1.1.0
home_widget | main | 0.10.0
http | main | 1.6.0
http_parser | main | 4.1.2
image | main | 4.8.0
image_gallery_saver_plus | main | 4.0.1
image_picker | main | 1.2.2
intl | main | 0.20.2
just_audio | main | 0.10.5
jwt_decoder | main | 2.0.1
local_auth | main | 2.3.0
local_auth_darwin | main | 1.6.1
lottie | main | 3.3.3
model_viewer_plus | main | 1.9.3
onesignal_flutter | main | 5.5.2
palette_generator | main | 0.3.3+7
path | main | 1.9.1
path_provider | main | 2.1.5
pedometer | main | 4.2.0
permission_handler | main | 12.0.1
pinput | main | 6.0.2
share_plus | main | 12.0.2
shared_preferences | main | 2.5.5
shimmer | main | 3.0.0
sign_in_with_apple | main | 6.1.4
smart_auth | main | 3.2.0
speech_to_text | main | 7.4.0
sqflite | main | 2.4.2
sqflite_common_ffi | dev | 2.4.7
timezone | main | 0.11.2
upgrader | main | 13.7.0
url_launcher | main | 6.3.2
uuid | main | 4.5.3
vibration | main | 3.1.8
video_player | main | 2.10.1
video_trimmer | main | 6.0.0
webview_flutter | main | 4.13.1
zo_collection_animation | main | 0.0.1

## UCGE literal cross-check

Exact uppercase symbols, first hit per challenge file, including comments. No hit only describes this client scope.

Symbol | Location
--- | ---
ALL | lib/features/challenges/presentation/screens/challenges_page.dart:32
ANY | unverified
AT_LEAST | unverified
ACTIVITY | unverified
PERIOD_COUNT | unverified
STREAK | lib/features/challenges/domain/models/official_challenge_models.dart:88
STEP_COUNT | lib/features/challenges/providers/step_day_state.dart:67  /  lib/features/challenges/domain/models/challenge_task_config.dart:231  /  lib/features/challenges/presentation/actions/activity_action_strategy.dart:228
NUTRITION_DIARY | lib/features/challenges/domain/models/challenge_task_config.dart:136  /  lib/features/challenges/presentation/actions/activity_action_strategy.dart:32
NUTRITION_SCAN | lib/features/challenges/presentation/actions/activity_action_strategy.dart:32
WATER_INTAKE | unverified
MEDITATION_MINUTES | unverified
WORKOUT_MINUTES | unverified
SLEEP_MINUTES | unverified

## Theme and assets

Two AppColors definitions coexist. lib/core/theme/app_colors.dart:7–12 uses bright and dark green and translucent primary. lib/core/theme/app_theme.dart:5–7 uses #2D6A4F. lib/core/theme/app_text_styles.dart:33–78 uses GoogleFonts.dmSans. The example font declarations in pubspec are commented. Compare computed styles and fallback fonts before changing tokens. Exact text matches below ignore opacity and semantic role. Duplicate files can serve different packaging targets.

Figma token | Color | Dart files with RGB substring
--- | --- | ---
Colors/Primary Color/100 | #8ef2bd | 1
Colors/Primary Color/200 | #55eb9b | 3
Colors/Primary Color/300 | #1ce57a | 2
Colors/Primary Color/400 | #14ae5c | 72
Colors/Primary Color/500 | #0b6234 | 7
Colors/Secondary Color/100 | #9dc3ff | 1
Colors/Secondary Color/200 | #3a86ff | 2
Colors/Secondary Color/300 | #0063ff | 5
Colors/Secondary Color/400 | #004cc6 | 1
Colors/Secondary Color/500 | #00368d | 2
Colors/Tertiary Color/100 | #ffd1a1 | 1
Colors/Tertiary Color/200 | #ffa343 | 1
Colors/Tertiary Color/300 | #ff8608 | 4
Colors/Tertiary Color/400 | #cb6800 | 1
Colors/Tertiary Color/500 | #904a00 | 1
Colors/Quaternary colors/100 | #fff4ae | 3
Colors/Quaternary colors/200 | #ffe95c | 1
Colors/Quaternary colors/300 | #ffe01c | 4
Colors/Quaternary colors/400 | #dabd00 | 1
Colors/Quaternary colors/500 | #9a8500 | 1
Colors/Neutral/100 | #ffffff | 10
Colors/Neutral/200 | #ebebeb | 6
Colors/Neutral/300 | #d2d2d2 | 1
Colors/Neutral/400 | #bbbbbb | 2
Colors/Neutral/500 | #a4a4a4 | 1
Colors/Neutral/600 | #8e8e8e | 2
Colors/Neutral/700 | #777777 | 6
Colors/Neutral/800 | #606060 | 1
Colors/Neutral/900 | #4a4a4a | 4
Colors/Neutral/1000 | #333333 | 10
Colors/Line Greys/100 | #d7d7d7 | 1
Colors/Line Greys/200 | #b5b5b5 | 1
Colors/Line Greys/300 | #949494 | 1
Colors/Line Greys/400 | #727272 | 1
Colors/Line Greys/500 | #505050 | 2
Colors/Grey/100 | #d5d5d5 | 1
Colors/Grey/200 | #aaaaaa | 4
Colors/Grey/300 | #808080 | 1
Colors/Grey/400 | #636363 | 1
Colors/Grey/500 | #464646 | 1
Colors/Grey20/100 | #f5f5f5 | 10
Colors/Grey20/200 | #cecece | 1
Colors/Grey20/300 | #a8a8a8 | 1
Colors/Grey20/400 | #818181 | 2
Colors/Grey20/500 | #5a5a5a | 1
Colors/P Black/100 | #aeaeae | 1
Colors/P Black/200 | #858585 | 2
Colors/P Black/300 | #5d5d5d | 5
Colors/P Black/400 | #343434 | 3
Colors/P Black/500 | #202020 | 9
Colors/Red/100 | #fb3748 | 7
Colors/Red/200 | #d00416 | 2
Colors/Yellow/100 | #ffdb43 | 1
Colors/Yellow/200 | #dfb400 | 1
Colors/Green/100 | #84ebb4 | 1
Colors/Green/200 | #1fc16b | 3
Colors/Quinary Color/100 | #9658ff | 1
Colors/Primary Color/Alpha/10 | #14ae5c1a | 72
Colors/Primary Color/Alpha/50 | #14ae5c80 | 72
Colors/Secondary Color/Alpha/10 | #3a86ff1a | 2
Colors/Secondary Color/Alpha/50 | #3a86ff80 | 2
Colors/Tertiary Color/Alpha/10 | #ffa3431a | 1
Colors/Tertiary Color/Alpha/50 | #ffa34380 | 1
Colors/Quaternary colors/Alpha/10 | #ffe95c1a | 1
Colors/Quaternary colors/Alpha/50 | #ffe95c80 | 1
Colors/Quinery Color/Alpha/10 | #9658ff1a | 1
Colors/Quinery Color/Alpha/50 | #9658ff80 | 1
Colors/Neutral/Alpha/10 | #3333331a | 10
Colors/Line Greys/Alpha/10 | #d7d7d71a | 1
Colors/Line Greys/Alpha/50 | #d7d7d780 | 1
Colors/Grey/Alpha/10 | #8080801a | 1
Colors/Grey/Alpha/50 | #80808080 | 1
Colors/Grey20/Alpha/10 | #f5f5f51a | 10
Colors/Grey20/Alpha/50 | #f5f5f580 | 10
Colors/P Black/Alpha/10 | #3434341a | 3
Colors/P Black/Alpha/50 | #34343480 | 3
Colors/Red/Alpha/10 | #fb37481a | 7
Colors/Yellow/Alpha/10 | #ffdb431a | 1
Colors/Green/Alpha/10 | #1fc16b1a | 3
Color Scheme 1/Background | #05050b | 0

Style marker | Files | First examples
--- | --- | ---
quicksand | 1 | lib/core/theme/app_text_styles.dart:125
dmSans | 83 | lib/app/scaffold/homepage.dart:366  /  lib/app/widgets/home_action_drawer.dart:152  /  lib/core/theme/app_text_styles.dart:32
EdgeInsets | 249 | lib/notification/notification.dart:125  /  lib/app/scaffold/bottomnavigation.dart:465  /  lib/app/scaffold/homepage.dart:257
BorderRadius | 231 | lib/notification/notification.dart:148  /  lib/app/scaffold/bottomnavigation.dart:473  /  lib/app/scaffold/homepage.dart:439
BoxShadow | 81 | lib/notification/notification.dart:242  /  lib/app/scaffold/bottomnavigation.dart:619  /  lib/features/mind_mirror/mind_mirror_player_page.dart:1463
Gradient | 78 | lib/splash_screen.dart:103  /  lib/features/mind_mirror/mind_mirror_player_page.dart:1378  /  lib/features/mind_mirror/mind_mirror_preview_page.dart:448
BorderSide | 86 | lib/app/scaffold/bottomnavigation.dart:897  /  lib/core/theme/app_theme.dart:123  /  lib/features/transformation/finishpage.dart:71
Icons\. | 222 | lib/notification/notification.dart:87  /  lib/app/scaffold/bottomnavigation.dart:1089  /  lib/app/scaffold/homepage.dart:394
FontAwesome | 3 | lib/features/community/presentation/screens/mybuddy/friends_share_page.dart:102  /  lib/features/wellness/reset/breaktheloopscreen.dart:324  /  lib/shared/widgets/invite_friend_dialog.dart:119
Lottie | 37 | lib/app/scaffold/bottomnavigation.dart:20  /  lib/core/database/mind_mirror_local_store.dart:135  /  lib/core/models/thought_model.dart:36
SvgPicture | 98 | lib/splash_screen.dart:162  /  lib/app/scaffold/bottomnavigation.dart:512  /  lib/app/scaffold/homepage.dart:733

## Tests and historical documents

- test/account_lifecycle_gate_test.dart
- test/api_environment_test.dart
- test/board_model_test.dart
- test/bottomnavigation_test.dart
- test/challenge_day_check_in_test.dart
- test/challenge_discovery_acceptance_test.dart
- test/challenge_hub_dynamic_test.dart
- test/challenge_hub_unified_layout_test.dart
- test/challenge_progress_ui_test.dart
- test/challenge_story_mapping_test.dart
- test/challenge_video_submission_ui_test.dart
- test/challenge_widget_service_test.dart
- test/challenges_coordinator_test.dart
- test/challenges_integration_regression_test.dart
- test/challenges_p0_session_isolation_test.dart
- test/challenges_p1_reactive_owner_test.dart
- test/commerce_flow_test.dart
- test/compliance_test.dart
- test/contact_support_page_test.dart
- test/discover_challenges_cache_test.dart
- test/discover_trending_highlights_test.dart
- test/dynamic_discovery_test.dart
- test/features/challenges/activity_action_strategy_test.dart
- test/features/challenges/widget_setup_test.dart
- test/features/profile/profile_top_bar_silver_badge_test.dart
- test/features/rewards/club_dynamic_system_test.dart
- test/features/rewards/wallet_conversion_test.dart
- test/health_sync_test.dart
- test/insight_card_resolver_test.dart
- test/issue_reporting_settings_test.dart
- test/klik_camera_capture_flow_test.dart
- test/klik_challenge_integration_test.dart
- test/klik_challenge_persistence_test.dart
- test/local_meal_challenge_test.dart
- test/login_otp_autofill_test.dart
- test/map_inner_state_screen_test.dart
- test/meal_logging_share_rewards_test.dart
- test/meal_logging_widget_and_reminder_test.dart
- test/mind_mirror_session_test.dart
- test/moderation_mute_management_test.dart
- test/moderation_relationship_api_mapping_test.dart
- test/offer_delivery_address_test.dart
- test/official_challenge_hub_flow_test.dart
- test/official_challenge_hub_widget_test.dart
- test/official_challenge_join_test.dart
- test/official_challenge_overview_test.dart
- test/onboarding_unification_test.dart
- test/phase1_real_cart_repo_test.dart
- test/phase1_real_cart_test.dart
- test/phase1a_challenges_startup_test.dart
- test/phase1b_story_gating_test.dart
- test/phase2_cache_security_test.dart
- test/phase3_onboarding_fast_path_test.dart
- test/phase4_readiness_splash_test.dart
- test/phase5_dynamic_discovery_test.dart
- test/phase6_rendering_architecture_test.dart
- test/phase7_security_lifecycle_test.dart
- test/phase8c_moderation_p1_test.dart
- test/phase8d_security_closure_test.dart
- test/phase9a_push_registration_test.dart
- test/prd042_delivery_address_repo_test.dart
- test/prd044_gold_coin_redemption_test.dart
- test/prd045_coupons_extra_discounts_test.dart
- test/prd046_purchase_rewards_test.dart
- test/prd047_checkout_reservation_test.dart
- test/prd048_payment_settlement_test.dart
- test/privacy_policy_page_test.dart
- test/profile_challenges_dynamic_test.dart
- test/profile_challenges_screenshot_match_test.dart
- test/profile_series_rewards_ui_test.dart
- test/rewards_challenges_mapping_test.dart
- test/run_challenge_test.dart
- test/stage3b_moderation_visibility_test.dart
- test/stage3c_management_test.dart
- test/startup_dedupe_and_clock_drift_test.dart
- test/story_draft_test.dart
- test/story_post_test.dart
- test/story_publishing_test.dart
- test/terms_conditions_page_test.dart
- test/tribe_matching_onboarding_test.dart
- test/tribe_model_test.dart
- test/tribe_rewards_test.dart
- test/ucge_dynamic_challenge_test.dart
- test/user_profile_private_unfollow_race_test.dart
- test/widget_test.dart

Source | First heading | Heading count
--- | --- | ---
API.md | HealthTribe API Documentation | 200
FLUTTER_API_NAVIGATION_GUIDE.md | Flutter API Integration & Navigation Flow Guide | 109
memory_challenge.md | Running contract proposal · 2026-12-13 | 1
memory_challenge_frontend.md | Running · 2026-12-13 | 1
TODO.md | Bottom Navigation Active Highlighting Task | 3
docs/legal/health_tribe_community_guidelines_v1.md | Health Tribe — Community Rules & Guidelines | 20
docs/legal/health_tribe_eula_v1.md | Health Tribe End-User Licence Agreement (EULA) | 19
docs/engineering/startup_optimization/authenticated_device_benchmark_guide.md | Health Tribe — Authenticated Physical-Device Benchmark & Profiling Guide | 11
docs/engineering/startup_optimization/engineering_freeze_checkpoint.md | Health Tribe — Phase 8D Engineering Freeze Checkpoint | 6
docs/engineering/startup_optimization/final_regression_test_inventory.md | Health Tribe — Final Regression Test Inventory (Phase 8D) | 4
docs/engineering/startup_optimization/phase8d_final_regression_stabilization_report.md | Phase 8D — Final Regression Stabilization, P2/P3 Remediation & Engineering Freeze Report | 13
docs/engineering/startup_optimization/production_release_checklist.md | Health Tribe — Production Release Checklist (Phase 8D) | 1
docs/engineering/startup_optimization/startup_optimization_master_report.md | Health Tribe — Startup Optimization & Stabilization Master Report (Phases 0–8D) | 4
docs/engineering/startup_optimization/phase10/phase10_package_optimization_report.md | Health Tribe — Phase 10 Package-Size Optimization & Verification Report | 4
docs/engineering/startup_optimization/phase9/phase9_device_performance_report.md | Health Tribe — Phase 9 Physical-Device Performance Report | 7
docs/engineering/startup_optimization/phase9/phase9_performance_bottlenecks.md | Health Tribe — Phase 9 Confirmed Performance Bottlenecks | 4
docs/engineering/startup_optimization/phase9/phase9_release_readiness_summary.md | Health Tribe — Phase 9 Release Readiness Summary | 3
docs/engineering/startup_optimization/phase9a/phase9a_push_registration_report.md | Health Tribe — Phase 9A Push Registration Deduplication Report | 4
docs/engineering/startup_optimization/phase9a/phase9a_raster_bottleneck_report.md | Health Tribe — Phase 9A `DiscoverPage` Raster Bottleneck Report | 4
docs/engineering/startup_optimization/phase9a/phase9a_targeted_performance_report.md | Health Tribe — Phase 9A Targeted Performance Report | 7
ios/Runner/Assets.xcassets/LaunchImage.imageset/README.md | Launch Screen Assets | 1

## Source index

All lib Dart units. Direct imports and reverse consumers include exports. Symbols show declarations and a sample of async methods. File names identify roles where classes are private. See 19 for the limits of functional review.

### account_lifecycle

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/account_lifecycle/models/account_lifecycle_status.dart | AccountLifecycleStatus | — | account_lifecycle_service
lib/features/account_lifecycle/services/account_lifecycle_service.dart | AccountLifecycleService  /  OtpRequestResult  /  getStatus  /  requestOtp  /  deactivate  /  reactivate  /  requestDeletion | api_client  /  account_lifecycle_status | account_management_page  /  delete_account_page

### app

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/app/scaffold/bottomnavigation.dart | ShellPageIndex  /  VisibleTabIndex  /  BottomNavShell  /  _BottomNavShellState  /  _BottomNavScope  /  Bottomnavigation  /  KlikNavIcon  /  _KlikNavIconState  /  AndroidM3NavItem  /  NavItem  /  GlassmorphicContainer  /  BottomNavSafeBody  /  BottomNavSwipeContainer  /  KeepAliveWrapper  /  _KeepAliveWrapperState  /  CustomFloatingNavBar  /  _FloatingNavItemData  /  _triggerAndroidNavHaptic | homepage  /  app_permission_service  /  notification_action_coordinator  /  widget_navigation_coordinator  /  perf_probe  /  discover_page  /  klik_insight_page  /  full_camera_screen  /  profile_page  /  stories_page | homepage  /  home_action_drawer  /  auth_switch_gate  /  login_page  /  otp_page  /  signup_page  /  challenge_history_summary_page  /  ongoing_challenge_page  /  discover_page  /  goals_onboarding_page  /  health_dashboard_screen  /  klik_insight_page  /  lens_screen  /  buddy_matching_screen  /  tribe_welcome_screen  /  my_board_page  /  full_camera_screen  /  nutritionpage  /  profile_page  /  profile_challenges_tab  /  profile_victory_tab  /  profile_header_section  /  transformation_page  /  gaminghub  /  explorepage1
lib/app/scaffold/homepage.dart | Homepage  /  _HomepageState  /  _HeaderActionButton  /  _ResetSubtitle  /  _ResetHomeCard  /  _HomeNutritionCard  /  _MacroCircularGauge  /  _CircularGaugePainter  /  _VerticalTextRotator  /  _VerticalTextRotatorState  /  _FeatureTile  /  _SectionHeading  /  _SocialTile  /  _InviteFriendBanner  /  HomeCard  /  _loadSuggestedPeople  /  _refreshTransformSignal  /  _refreshPage  /  _loadHomeSections  /  _openTransformationPage | bottomnavigation  /  home_action_drawer  /  nutrition_local_store  /  dashboard_summary_model  /  follow_model  /  nutrition_model  /  tribe_model  /  app_providers  /  follow_provider  /  auth_provider  /  buddy_service  /  dashboard_service  /  follow_service  /  nutrition_service  /  step_challenge_widget  /  app_colors  /  app_text_styles  /  challenge_task_config  /  try_klik_reward_sheet  /  challenges_provider  /  discover_challenges_provider  /  find_your_people_page  /  followers_following_page  /  tribes_list_page  /  healthsummarypanel  /  mind_mirror_page  /  full_camera_screen  /  nutritionpage  /  search_meals_page  /  nutritionpanel  /  user_profile_page  /  tribe_points_header_widget  /  create_story_page  /  transformation_page  /  breakloopscreen  /  reset_page_route  /  resumecard  /  main  /  notification  /  invite_friend_dialog  /  sectionlabel | bottomnavigation
lib/app/widgets/home_action_drawer.dart | HomeActionDrawer | bottomnavigation  /  search_meals_page  /  create_story_page | homepage  /  user_profile_page  /  profile_header_section

### auth

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/auth/data/auth_api.dart | AuthApi  /  signInWithPassword  /  signInWithApple  /  logout | api_client  /  token_vault | auth_controller  /  apple_sign_in
lib/features/auth/domain/auth_controller.dart | AuthController  /  restoreSession  /  _performRestoreSession  /  _clearUserLocalData  /  loginWithPassword  /  completeAppleSignIn | nutrition_chat_local_store  /  nutrition_local_store  /  api_client  /  dio_client  /  app_providers  /  app_permission_service  /  buddy_service  /  health_provider  /  meal_reminder_service  /  notification_action_coordinator  /  nutrition_service  /  push_notification_service  /  widget_navigation_coordinator  /  secure_store  /  token_vault  /  perf_probe  /  auth_api  /  auth_state  /  onboarding_routing_snapshot  /  auth_switch_gate  /  try_klik_reward_sheet  /  challenges_provider  /  discover_challenges_provider  /  official_challenges_provider  /  challenge_mock_service  /  challenge_video_mock_service  /  official_challenges_service  /  discovery_provider  /  tribe_rewards_service  /  series_service | api_client  /  auth_provider  /  compliance_providers  /  account_lifecycle_gate  /  apple_sign_in  /  auth_switch_gate  /  biometric_lock_screen  /  commerce_provider  /  wallet_provider
lib/features/auth/domain/auth_state.dart | AuthState  /  AuthUnknown  /  Unauthenticated  /  LockedBiometric  /  Authenticated  /  Refreshing | — | auth_provider  /  compliance_providers  /  auth_controller  /  auth_switch_gate  /  commerce_provider  /  wallet_provider
lib/features/auth/domain/onboarding_routing_snapshot.dart | OnboardingRoutingSnapshot  /  SnapshotKeyValueAdapter  /  _SecureStoreSnapshotAdapter  /  OnboardingSnapshotStore  /  read  /  write  /  delete | secure_store | auth_provider  /  onboarding_service  /  tribe_service  /  auth_controller  /  auth_switch_gate
lib/features/auth/presentation/account_lifecycle_gate.dart | AccountLifecycleGate  /  _AccountLifecycleGateState  /  _cancelDeletion | account_deletion_signal  /  api_client  /  auth_controller | discovery_provider
lib/features/auth/presentation/apple_sign_in.dart | AppleSignInService  /  signIn | token_vault  /  auth_api  /  auth_controller | —
lib/features/auth/presentation/auth_switch_gate.dart | OnboardingStageData  /  OnboardingRevalidationCoordinator  /  AuthSwitchGate  /  _AuthSwitchGateState  /  Function | bottomnavigation  /  tribe_match_model  /  app_providers  /  api_service  /  auth_provider  /  onboarding_service  /  perf_probe  /  auth_controller  /  auth_state  /  onboarding_routing_snapshot  /  biometric_lock_screen  /  phone_login_page  /  usernamepage  /  discovery_provider  /  goals_onboarding_page  /  tribe_selection_screen  /  splash_screen | auth_controller  /  login_page  /  otp_page  /  goals_onboarding_page  /  tribe_selection_sheet  /  main
lib/features/auth/presentation/biometric_service.dart | BiometricService  /  availableKind  /  authenticate | — | biometric_lock_screen  /  settings_page
lib/features/auth/screens/biometric_lock_screen.dart | BiometricLockScreen  /  _BiometricLockScreenState  /  _authenticate | token_vault  /  auth_controller  /  biometric_service | auth_switch_gate
lib/features/auth/screens/change_password_otp_page.dart | ChangePasswordOtpPage  /  _ChangePasswordOtpPageState  /  _sendOtp  /  _resend  /  _confirm | user_alias_service | editprofilepage
lib/features/auth/screens/forgot_password_page.dart | ForgotPasswordPage  /  _ForgotPasswordPageState  /  _submit | app_providers | login_page
lib/features/auth/screens/legal_document_page.dart | HealthTribeLegalDocuments  /  LegalDocumentPage | — | phone_login_page
lib/features/auth/screens/login_page.dart | LoginPage  /  _LoginPageState  /  _login | bottomnavigation  /  app_entry_route  /  app_providers  /  auth_switch_gate  /  forgot_password_page  /  phone_login_page  /  signup_page  /  usernamepage  /  goals_onboarding_page | —
lib/features/auth/screens/otp_page.dart | OtpPage  /  _OtpPageState  /  _startOtpAutofill  /  _stopOtpAutofill  /  _handleOtpAutofillCall  /  _verifyOtp  /  _resendOtp | bottomnavigation  /  app_providers  /  auth_provider  /  app_colors  /  auth_switch_gate  /  usernamepage  /  goals_onboarding_page | phone_login_page
lib/features/auth/screens/phone_login_page.dart | PhoneLoginPage  /  _PhoneLoginPageState  /  _requestPhoneNumberHint  /  _openPolicySheet  /  _sendOtp | app_providers  /  compliance_providers  /  app_colors  /  phone_number_formatter  /  legal_document_page  /  otp_page  /  community_guidelines_page  /  privacy_policy_page  /  terms_conditions_page | auth_switch_gate  /  login_page  /  signup_page  /  terms_acceptance_page  /  account_management_page  /  delete_account_page  /  settings_page
lib/features/auth/screens/signup_page.dart | SignUpPage  /  _SignUpPageState  /  _showPasswordLengthPopup | bottomnavigation  /  app_providers  /  compliance_providers  /  phone_login_page  /  community_guidelines_page  /  privacy_policy_page  /  terms_conditions_page | login_page
lib/features/auth/screens/terms_acceptance_page.dart | TermsAcceptancePage  /  _TermsAcceptancePageState  /  _handleContinue | compliance_providers  /  app_colors  /  phone_login_page  /  community_guidelines_page  /  privacy_policy_page  /  terms_conditions_page | —
lib/features/auth/screens/usernamepage.dart | UsernamePage  /  _UsernamePageState  /  _handleConfirm | — | auth_switch_gate  /  login_page  /  otp_page

### challenges

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/challenges/models/challenge_model.dart | UnifiedChallenge  /  DailyProgressRecord  /  ChallengeEvidence  /  ChallengeRewardTransaction  /  ChallengeEnrollment | — | challenge_acceptance_page  /  challenge_hub_page  /  ongoing_challenge_page  /  challenge_progress_calendar  /  challenges_provider  /  challenge_mock_service  /  challenges_coordinator  /  challenges_repository  /  nutrition_capture_result_screen  /  profile_challenges_tab  /  tribe_rewards_screen  /  challenge_details_drawer
lib/features/challenges/providers/challenges_provider.dart | — | challenge_model  /  challenges_coordinator  /  challenges_repository | homepage  /  step_challenge_widget  /  auth_controller  /  challenge_acceptance_page  /  challenge_day_check_in_page  /  challenge_hub_page  /  challenge_template_detail_page  /  challenges_page  /  ongoing_challenge_page  /  discover_challenges_provider  /  official_challenges_provider  /  step_day_state  /  nutrition_capture_result_screen  /  meal_share_sheet  /  profile_page  /  profile_challenges_tab  /  tribe_rewards_screen  /  post_video_page  /  challenge_details_drawer
lib/features/challenges/providers/discover_challenges_provider.dart | DiscoverChallengesState  /  DiscoverChallengesNotifier  /  _readCachedCatalog  /  loadChallenges  /  _runLoadChallenges  /  _fetchAndCacheCatalog  /  joinOfficialChallenge | dio_client  /  buddy_service  /  challenge_widget_service  /  hive_service  /  challenge_task_config  /  discover_challenge_model  /  official_challenge_overview  /  challenges_provider  /  official_challenges_provider  /  challenges_coordinator  /  klik_meal_widget  /  official_challenges_service  /  run_your_way_widget | homepage  /  step_challenge_widget  /  widget_navigation_coordinator  /  auth_controller  /  challenge_hub_page  /  discover_page  /  health_tribe_club_page  /  profile_page  /  profile_challenges_tab  /  tribe_rewards_screen  /  post_video_page  /  challenge_details_drawer
lib/features/challenges/providers/official_challenges_provider.dart | OfficialChallengesState  /  OfficialChallengesNotifier  /  Function  /  run  /  loadOverview  /  loadProgress  /  loadRewards | dio_client  /  activity_steps_service  /  nutrition_service  /  official_challenge_models  /  official_challenge_overview  /  challenges_provider  /  official_challenges_service | step_challenge_widget  /  auth_controller  /  challenge_day_check_in_page  /  challenge_hub_page  /  discover_challenges_provider  /  step_day_state  /  discovery_provider
lib/features/challenges/providers/step_day_state.dart | — | dio_client  /  app_providers  /  official_challenge_models  /  challenges_provider  /  official_challenges_provider | step_challenge_widget  /  challenge_hub_page
lib/features/challenges/providers/widget_setup_provider.dart | WidgetSetupArgs  /  WidgetSetupState  /  WidgetSetupNotifier  /  WidgetSetupPromptStore  /  requestAddWidget  /  isInstalled  /  hasPrompted  /  markPrompted | challenge_widget_config  /  discover_challenge_model | challenge_hub_page  /  widget_setup_screen
lib/features/challenges/services/challenges_coordinator.dart | ChallengesCoordinator  /  ensureInitialized  /  Function  /  setAuthState  /  _loadState  /  enrollInChallenge | nutrition_local_store  /  buddy_model  /  nutrition_model  /  challenge_task_config  /  challenge_model  /  challenge_mock_service  /  challenges_repository  /  tribe_rewards_coordinator | ongoing_challenge_page  /  challenges_provider  /  discover_challenges_provider  /  profile_page
lib/features/challenges/services/challenges_repository.dart | ChallengesRepository  /  LocalChallengesRepository  /  RemoteChallengesRepository  /  setAccount  /  getCatalog  /  getChallengeById  /  getEnrollments  /  getActiveEnrollment | dio_client  /  challenge_model | challenges_provider  /  challenges_coordinator
lib/features/challenges/services/challenge_mock_service.dart | ChallengeMockService  /  HistoricalChallengeRecord  /  ChallengeDayProgress  /  ChallengeProgressSummary | buddy_model  /  challenge_model  /  tribe_rewards_model  /  series_program | auth_controller  /  challenge_acceptance_page  /  challenge_history_summary_page  /  challenge_template_detail_page  /  ongoing_challenge_page  /  challenge_progress_calendar  /  first_time_challenge_prompt  /  challenges_coordinator  /  profile_page  /  profile_challenges_tab  /  post_video_page
lib/features/challenges/services/challenge_video_mock_service.dart | MockChallengeVideo  /  ChallengeVideoDraft  /  SubmittedChallengeStory  /  ChallengeVideoMockService | — | auth_controller  /  challenge_video_editor_page  /  challenge_video_review_page  /  challenge_video_selection_page  /  challenge_video_success_page  /  profile_challenges_tab
lib/features/challenges/services/klik_meal_widget.dart | KlikMealWidget  /  setAccount  /  update  /  _write | local_meal_challenge_store | challenge_widget_config  /  local_meal_challenge_page  /  discover_challenges_provider
lib/features/challenges/services/local_meal_challenge_store.dart | LocalMealDay  /  LocalMealChallengeProgress  /  LocalMealChallengeStore  /  Function  /  load  /  join  /  saveMeal | — | local_meal_challenge_page  /  klik_meal_widget
lib/features/challenges/services/official_challenges_service.dart | OfficialChallengeJoinResult  /  OfficialChallengesService  /  getPersistedOverview  /  fetchOverview  /  _performFetchOverview  /  _fetchAndPersistOverview  /  prefetchOverviews | dio_client  /  hive_service  /  official_challenge_models  /  official_challenge_overview | activity_steps_service  /  deep_link_service  /  nutrition_service  /  auth_controller  /  challenge_day_check_in_page  /  challenge_hub_page  /  discover_challenges_provider  /  official_challenges_provider  /  notification
lib/features/challenges/services/running_repository.dart | RunSubmission  /  RunReceipt  /  RunningRepository  /  ApiRunningRepository  /  RunningQueue  /  start  /  complete  /  history  /  detail | api_client  /  run_challenge_store | run_challenge_page
lib/features/challenges/services/run_challenge_store.dart | RunCoordinate  /  RunPlace  /  RunPrivacyZone  /  RecordedRun  /  RunDailyProgress  /  RunChallengeStore  /  load  /  save  /  record  /  sessions  /  restore | hive_service | run_challenge_page  /  run_tracking_page  /  run_route_preview  /  run_tracker  /  run_your_way_widget  /  running_repository
lib/features/challenges/services/run_tracker.dart | RunTracker  /  checkRunLocation  /  resume  /  pause  /  checkpoint  /  finish | run_challenge_store | run_challenge_page  /  run_tracking_page
lib/features/challenges/services/run_your_way_widget.dart | RunYourWayWidget  /  setAccount  /  refresh  /  _write | run_challenge_store | challenge_widget_config  /  run_challenge_page  /  discover_challenges_provider
lib/features/challenges/domain/models/challenge_task_config.dart | ChallengeTaskSlot  /  ChallengeTaskConfig | nutrition_model  /  discover_challenge_model | homepage  /  step_challenge_widget  /  challenge_widget_config  /  challenge_acceptance_page  /  challenge_day_check_in_page  /  challenge_hub_page  /  challenge_template_detail_page  /  ongoing_challenge_page  /  discover_challenges_provider  /  challenges_coordinator  /  discover_page  /  nutrition_capture_result_screen  /  meal_share_sheet  /  profile_challenges_tab
lib/features/challenges/domain/models/challenge_widget_config.dart | ChallengeWidgetConfig | challenge_task_config  /  discover_challenge_model  /  klik_meal_widget  /  run_your_way_widget | widget_setup_screen  /  challenge_streak_widget_preview  /  phone_preview_stage  /  widget_setup_provider
lib/features/challenges/domain/models/discover_challenge_model.dart | DiscoverChallenge | api_endpoints  /  official_challenge_overview | deep_link_service  /  step_challenge_widget  /  challenge_task_config  /  challenge_widget_config  /  challenge_day_check_in_page  /  challenge_experience  /  challenge_hub_page  /  local_meal_challenge_page  /  run_challenge_page  /  widget_setup_screen  /  challenge_detail_sheet  /  discover_challenge_card  /  discover_challenges_provider  /  widget_setup_provider  /  discovery_models  /  discover_page  /  discovery_provider  /  health_tribe_club_page  /  profile_page  /  profile_challenges_tab  /  tribe_rewards_screen  /  notification
lib/features/challenges/domain/models/official_challenge_models.dart | OfficialChallengeEnrollment  /  OfficialChallengeActivityProgress  /  OfficialChallengeDayProgress  /  OfficialChallengeProgress  /  OfficialChallengeQuitResult  /  OfficialChallengeRewardRule  /  OfficialChallengeRewardClaim  /  OfficialChallengeRewards | api_endpoints | step_challenge_widget  /  activity_action_strategy  /  challenge_day_check_in_page  /  challenge_hub_page  /  official_challenges_provider  /  step_day_state  /  official_challenges_service
lib/features/challenges/domain/models/official_challenge_overview.dart | OfficialChallengeOverview  /  OfficialRunConfig | api_endpoints | discover_challenge_model  /  challenge_hub_page  /  discover_challenges_provider  /  official_challenges_provider  /  official_challenges_service  /  discovery_provider
lib/features/challenges/presentation/actions/activity_action_strategy.dart | ActivityActionContext  /  ActivityActionStrategy  /  NutritionActionStrategy  /  StepCountActionStrategy  /  StoryActionStrategy  /  ManualCheckInStrategy  /  DefaultRefreshStrategy  /  ActivityPartitionResult  /  ActivityActionRegistry  /  Function  /  execute | nutrition_model  /  official_challenge_models  /  full_camera_screen  /  create_story_page | challenge_day_check_in_page
lib/features/challenges/presentation/screens/challenges_page.dart | ChallengesPage  /  _ChallengesPageState  /  _loadSeriesData  /  _loadData  /  _onStartChallengeTap  /  _openChallengeDetails | buddy_model  /  workout_model  /  buddy_service  /  challenge_acceptance_page  /  challenge_template_detail_page  /  first_time_challenge_prompt  /  try_klik_reward_sheet  /  challenges_provider  /  series_program  /  series_service  /  series_program_card  /  transformpage  /  api_error_state  /  app_mascot_image  /  horizontal_filter_bar | widget_navigation_coordinator
lib/features/challenges/presentation/screens/challenge_acceptance_page.dart | ChallengeAcceptancePage  /  _ChallengeAcceptancePageState  /  _confirmAcceptance | buddy_model  /  buddy_service  /  challenge_task_config  /  challenge_model  /  ongoing_challenge_page  /  challenges_provider  /  challenge_mock_service | challenge_template_detail_page  /  challenges_page
lib/features/challenges/presentation/screens/challenge_day_check_in_page.dart | ChallengeDayCheckInSheet  /  _ChallengeDayCheckInSheetState  /  _BiometricStats  /  _MealSheetTile  /  Function | nutrition_local_store  /  nutrition_model  /  app_providers  /  health_provider  /  story_media_pipeline  /  challenge_task_config  /  discover_challenge_model  /  official_challenge_models  /  activity_action_strategy  /  challenges_provider  /  official_challenges_provider  /  official_challenges_service  /  full_camera_screen  /  create_story_page  /  story_editor_page | challenge_hub_page  /  profile_challenges_tab
lib/features/challenges/presentation/screens/challenge_experience.dart | — | discover_challenge_model  /  challenge_hub_page  /  local_meal_challenge_page  /  run_challenge_page  /  wallet_provider | deep_link_service  /  widget_navigation_coordinator  /  challenge_detail_sheet  /  discover_page  /  health_tribe_club_page  /  profile_page  /  profile_challenges_tab  /  tribe_rewards_screen  /  challenge_details_drawer  /  notification
lib/features/challenges/presentation/screens/challenge_finished_page.dart | ChallengeFinishedPage  /  _ChallengeFinishedPageState  /  _BottomButton  /  _loadData | buddy_model  /  buddy_service  /  share_link_service  /  api_error_state  /  metric_summary_cell | deep_link_service  /  ongoing_challenge_page
lib/features/challenges/presentation/screens/challenge_history_summary_page.dart | ChallengeHistorySummaryPage | bottomnavigation  /  ongoing_challenge_page  /  challenge_progress_calendar  /  challenge_mock_service  /  tribe_rewards_screen | —
lib/features/challenges/presentation/screens/challenge_hub_page.dart | ChallengeHubPage  /  _ChallengeHubPageState  /  _SealedFullScreenPage  /  _SealedFullScreenPageState  /  _loadOfficialOverview  /  _loadOfficialProgress  /  _maybeShowChallengeCompletedPopup  /  _syncFromHealthApp  /  _syncMealChallengeFromRealLife | nutrition_local_store  /  nutrition_model  /  dio_client  /  app_providers  /  activity_steps_service  /  buddy_service  /  health_provider  /  health_sync_service  /  app_colors  /  challenge_task_config  /  discover_challenge_model  /  official_challenge_models  /  official_challenge_overview  /  challenge_model  /  challenge_day_check_in_page  /  widget_setup_screen  /  challenge_shared_widgets  /  congratulation_commitment_screen  /  challenges_provider  /  discover_challenges_provider  /  official_challenges_provider  /  step_day_state  /  widget_setup_provider  /  official_challenges_service  /  wallet_provider  /  create_story_page | challenge_experience
lib/features/challenges/presentation/screens/challenge_template_detail_page.dart | ChallengeTemplateDetailPage  /  _ChallengeTemplateDetailPageState  /  _loadData | buddy_model  /  buddy_service  /  challenge_task_config  /  challenge_acceptance_page  /  ongoing_challenge_page  /  challenges_provider  /  challenge_mock_service  /  api_error_state | challenges_page
lib/features/challenges/presentation/screens/challenge_video_editor_page.dart | ChallengeVideoEditorPage  /  _ChallengeVideoEditorPageState | challenge_video_review_page  /  challenge_video_mock_service | challenge_video_selection_page
lib/features/challenges/presentation/screens/challenge_video_review_page.dart | ChallengeVideoReviewPage  /  _ChallengeVideoReviewPageState | app_providers  /  challenge_video_success_page  /  challenge_video_mock_service  /  story_post | challenge_video_editor_page
lib/features/challenges/presentation/screens/challenge_video_selection_page.dart | ChallengeVideoSelectionPage  /  _ChallengeVideoSelectionPageState | challenge_video_editor_page  /  challenge_video_mock_service | profile_challenges_tab
lib/features/challenges/presentation/screens/challenge_video_success_page.dart | ChallengeVideoSuccessPage | challenge_video_mock_service  /  stories_page | challenge_video_review_page
lib/features/challenges/presentation/screens/local_meal_challenge_page.dart | LocalMealChallengePage  /  _LocalMealChallengePageState  /  _DayCell  /  _HoldToStart  /  _HoldToStartState  /  _SelfiePage  /  _SelfiePageState  /  _MealDayPage  /  _RewardsPage  /  _MealHistoryMacros  /  _GreenCard  /  _Amount  /  _load  /  _offerWidget  /  _join  /  _saveMeal  /  _openMeal | nutrition_model  /  discover_challenge_model  /  widget_setup_screen  /  challenge_shared_widgets  /  klik_meal_widget  /  local_meal_challenge_store  /  full_camera_screen  /  nutrition_capture_result_screen  /  wallet_provider  /  post_video_page | widget_navigation_coordinator  /  challenge_experience  /  discover_page
lib/features/challenges/presentation/screens/ongoing_challenge_page.dart | OngoingChallengePage  /  _OngoingChallengePageState  /  _loadChallenge  /  _finishChallenge | bottomnavigation  /  buddy_model  /  buddy_service  /  challenge_task_config  /  challenge_model  /  challenge_finished_page  /  challenge_progress_calendar  /  challenges_provider  /  challenge_mock_service  /  challenges_coordinator  /  tribe_rewards_coordinator  /  create_story_page  /  api_error_state | deep_link_service  /  challenge_acceptance_page  /  challenge_history_summary_page  /  challenge_template_detail_page  /  challenge_detail_sheet  /  challenge_details_drawer  /  notification
lib/features/challenges/presentation/screens/run_challenge_page.dart | RunChallengePage  /  _RunChallengePageState  /  _RunPhoto  /  _ReadyPage  /  _ReadyPageState  /  _RunPermissionPage  /  _PrivacyPage  /  _PrivacyPageState  /  _RunPlacePicker  /  _RunPlacePickerState  /  _RunPhotoReview  /  _RunPhotoReviewState  /  _RunSharePage  /  _RunSharePageState  /  _RunFeed  /  _RunFeedState  /  _load  /  _syncPendingRuns  /  _offerWidget  /  _save  /  _saveRun | api_client  /  authenticated_cached_image  /  app_providers  /  story_service  /  discover_challenge_model  /  run_tracking_page  /  widget_setup_screen  /  challenge_shared_widgets  /  run_challenge_ui  /  run_route_preview  /  run_challenge_store  /  run_tracker  /  run_your_way_widget  /  running_repository  /  delivery_address  /  commerce_provider  /  wallet_provider | widget_navigation_coordinator  /  challenge_experience  /  discover_page
lib/features/challenges/presentation/screens/run_tracking_page.dart | RunTrackingPage  /  _RunTrackingPageState  /  _end | run_challenge_ui  /  run_route_preview  /  run_challenge_store  /  run_tracker  /  wallet_provider | run_challenge_page
lib/features/challenges/presentation/screens/widget_setup_screen.dart | WidgetSetupScreen  /  _StepCopy  /  AddChallengeWidgetPopup  /  open  /  showAfterLocalJoin  /  show | challenge_widget_config  /  discover_challenge_model  /  challenge_streak_widget_preview  /  phone_preview_stage  /  widget_setup_provider | challenge_hub_page  /  local_meal_challenge_page  /  run_challenge_page
lib/features/challenges/presentation/widgets/challenge_detail_sheet.dart | ChallengeDetailSheet  /  show | app_colors  /  discover_challenge_model  /  challenge_experience  /  ongoing_challenge_page  /  challenge_shared_widgets | —
lib/features/challenges/presentation/widgets/challenge_progress_calendar.dart | ChallengeProgressCalendar  /  _LegendItem  /  _CalendarDayCell  /  ChallengeDayDetailsSheet | app_colors  /  challenge_model  /  challenge_shared_widgets  /  challenge_mock_service | challenge_history_summary_page  /  ongoing_challenge_page
lib/features/challenges/presentation/widgets/challenge_shared_widgets.dart | TribePointsBadge  /  ParticipantAvatarStack  /  ChallengeJoinButton  /  LocalChallengeHero  /  _LocalChallengeHeroBadge | reward_coin_image | challenge_hub_page  /  local_meal_challenge_page  /  run_challenge_page  /  challenge_detail_sheet  /  challenge_progress_calendar  /  discover_challenge_card  /  profile_challenges_tab
lib/features/challenges/presentation/widgets/congratulation_commitment_screen.dart | CongratulationCommitmentScreen  /  _CongratulationCommitmentScreenState  /  _RoundedCheckmarkPainter | — | challenge_hub_page
lib/features/challenges/presentation/widgets/discover_challenge_card.dart | DiscoverChallengeCard | app_colors  /  discover_challenge_model  /  challenge_shared_widgets | discover_page  /  tribe_rewards_screen
lib/features/challenges/presentation/widgets/first_time_challenge_prompt.dart | FirstTimeChallengePrompt  /  showIfNeeded | challenge_mock_service | challenges_page
lib/features/challenges/presentation/widgets/run_challenge_ui.dart | RunPage  /  RunPanel  /  RunButton  /  RunHeading  /  RunMetric | run_route_preview | run_challenge_page  /  run_tracking_page
lib/features/challenges/presentation/widgets/run_route_preview.dart | RunRoutePreview  /  _NativeMap  /  _NativeMapState  /  LiveRunMap  /  _LiveRunMapState  /  RunRoutePainter  /  _load  /  renderRunPost | run_challenge_store | run_challenge_page  /  run_tracking_page  /  run_challenge_ui
lib/features/challenges/presentation/widgets/try_klik_reward_sheet.dart | TryKlikRewardSheet  /  resetDailyPrompt  /  show  /  showDailyMealReminderIfNeeded | app_colors  /  app_text_styles  /  full_camera_screen  /  reward_coin_image | homepage  /  auth_controller  /  challenges_page  /  tribe_rewards_screen
lib/features/challenges/presentation/widgets/widget_setup/challenge_streak_widget_preview.dart | ChallengeStreakWidgetPreview  /  _DayPillProgressBar | challenge_widget_config | widget_setup_screen  /  phone_preview_stage
lib/features/challenges/presentation/widgets/widget_setup/phone_preview_stage.dart | PhonePreviewStage | challenge_widget_config  /  challenge_streak_widget_preview | widget_setup_screen

### commerce

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/commerce/presentation/commerce_routes.dart | — | commerce_models  /  cart_screen  /  order_screens  /  product_screen  /  shop_screen  /  commerce_ui  /  commerce_provider | discover_page  /  offer_detail_page  /  settings_page
lib/features/commerce/providers/commerce_controller.dart | CommerceController  /  initialize  /  loadCatalog  /  refreshCart  /  setListingQuantity  /  setOfferQuantity | cart_quote  /  commerce_models  /  delivery_address  /  commerce_repository  /  offer_product_model | commerce_provider
lib/features/commerce/providers/commerce_provider.dart | DeliveryAddressNotifier  /  HiveDeliveryAddressRepository  /  _hydrate  /  _loadCached  /  save  /  clear  /  _ensureLoaded | hive_service  /  auth_controller  /  auth_state  /  cart_quote  /  commerce_models  /  delivery_address  /  commerce_repository  /  delivery_address_repository  /  razorpay_checkout_page  /  commerce_controller  /  offer_product_model | run_challenge_page  /  commerce_routes  /  cart_screen  /  delivery_address_screen  /  order_screens  /  product_screen  /  return_screen  /  shop_screen  /  discover_page  /  offer_detail_page
lib/features/commerce/data/models/cart_quote.dart | CartLine  /  CartOffer  /  CartAmount  /  CartPaymentMethod  /  CartQuote  /  CartAction | — | commerce_models  /  commerce_repository  /  delivery_address_repository  /  demo_commerce_repository  /  demo_quote  /  cart_screen  /  commerce_controller  /  commerce_provider
lib/features/commerce/data/models/commerce_models.dart | PurchaseRewardInfo  /  Listing  /  ApplicableOffer  /  Product  /  ChallengeLink  /  OrderPage  /  OrderSummary  /  OrderLine  /  OrderDetails  /  Shipment  /  OrderStep  /  CheckoutSession  /  RazorpayCheckoutOutcome  /  PaymentInitiationResult  /  PaymentVerificationResult  /  PaymentRecoveryResult  /  Reason  /  ReturnOption  /  ReturnDraft  /  ReturnReceipt | cart_quote | commerce_repository  /  demo_commerce_repository  /  commerce_routes  /  cart_screen  /  order_screens  /  product_screen  /  return_screen  /  shop_screen  /  commerce_ui  /  demo_payment_sheet  /  razorpay_checkout_page  /  commerce_controller  /  commerce_provider
lib/features/commerce/data/models/delivery_address.dart | DeliveryPlace  /  DeliveryAddress  /  DeliveryAddressBook  /  DeliveryAddressRepository  /  DeliveryPinResult  /  DeliveryLocationOptions  /  DeliveryAddressFailure  /  load  /  save  /  select  /  delete  /  Function | — | run_challenge_page  /  commerce_repository  /  delivery_address_repository  /  demo_commerce_repository  /  cart_screen  /  delivery_address_screen  /  checkout_address_picker  /  commerce_controller  /  commerce_provider
lib/features/commerce/data/repositories/commerce_repository.dart | CommerceRepository  /  CommerceResponse  /  CommerceError  /  CartChanged  /  ActiveCheckoutConflict  /  ApiCommerceRepository  /  catalog  /  product  /  cart  /  updateCart  /  startCheckout | env  /  dio_client  /  cart_quote  /  commerce_models  /  delivery_address | delivery_address_repository  /  demo_commerce_repository  /  demo_quote  /  order_screens  /  return_screen  /  commerce_controller  /  commerce_provider
lib/features/commerce/data/repositories/delivery_address_repository.dart | ApiDeliveryAddressRepository  /  Function  /  _call  /  load  /  save  /  select | cart_quote  /  delivery_address  /  commerce_repository | commerce_provider
lib/features/commerce/data/repositories/demo_commerce_repository.dart | DemoCommerceRepository  /  catalog  /  product  /  cart  /  updateCart  /  startCheckout | env  /  dio_client  /  cart_quote  /  commerce_models  /  delivery_address  /  commerce_repository  /  demo_quote | demo_payment_sheet
lib/features/commerce/data/repositories/demo_quote.dart | DemoQuoteBook  /  load  /  update  /  checkout | cart_quote  /  commerce_repository  /  commerce_format | demo_commerce_repository
lib/features/commerce/presentation/screens/cart_screen.dart | HealthTribeCart  /  _HealthTribeCartState  /  _Label  /  _update  /  _choosePayment  /  _enterCoupon  /  _lookupIndianPinCode  /  _onAddressSelected | app_providers  /  current_location_service  /  cart_quote  /  commerce_models  /  delivery_address  /  checkout_address_picker  /  commerce_format  /  commerce_ui  /  commerce_provider  /  reward_coin_image | commerce_routes  /  shop_screen
lib/features/commerce/presentation/screens/delivery_address_screen.dart | CommerceDeliveryAddressScreen  /  _CommerceDeliveryAddressScreenState  /  Function  /  _fillFromLocation  /  _submit | current_location_service  /  delivery_address  /  commerce_ui  /  commerce_provider | —
lib/features/commerce/presentation/screens/order_screens.dart | CheckoutScreen  /  _CheckoutScreenState  /  OrderItems  /  OrderHistoryScreen  /  _OrderHistoryScreenState  /  OrderDetailScreen  /  _OrderDetailScreenState  /  ShipmentPanel  /  Timeline  /  _TimelineRow  /  _refresh  /  _recover  /  _payNow  /  _cancelAndReturn  /  _backToCart | commerce_models  /  commerce_repository  /  return_screen  /  commerce_format  /  commerce_ui  /  commerce_provider  /  reward_coin_image | commerce_routes  /  shop_screen
lib/features/commerce/presentation/screens/product_screen.dart | ProductScreen  /  _ProductScreenState  /  Function  /  _load  /  _share | commerce_models  /  commerce_format  /  commerce_ui  /  commerce_provider  /  reward_coin_image | commerce_routes  /  shop_screen
lib/features/commerce/presentation/screens/return_screen.dart | ReturnScreen  /  _ReturnScreenState  /  _load  /  _submit | commerce_models  /  commerce_repository  /  commerce_ui  /  commerce_provider | order_screens
lib/features/commerce/presentation/screens/shop_screen.dart | CommerceShopScreen  /  _CommerceShopScreenState | commerce_models  /  cart_screen  /  order_screens  /  product_screen  /  commerce_format  /  commerce_ui  /  commerce_provider | commerce_routes
lib/features/commerce/presentation/widgets/checkout_address_picker.dart | AddressTheme  /  CheckoutAddressTile  /  _AddressPicker  /  _AddressPickerState  /  _LocationRow  /  _SavedAddressCard  /  DeliveryAddressForm  /  _DeliveryAddressFormState  /  _FormCard  /  _Heading  /  _Tag  /  _Hint  /  _Footer  /  MemoryDeliveryAddressRepository  /  _openPicker  /  showDeliveryAddressPicker  /  _checkPincode  /  _load  /  _edit | delivery_address | cart_screen
lib/features/commerce/presentation/widgets/commerce_format.dart | — | — | demo_quote  /  cart_screen  /  order_screens  /  product_screen  /  shop_screen  /  commerce_ui
lib/features/commerce/presentation/widgets/commerce_ui.dart | ShopPage  /  Panel  /  Label  /  StatusPill  /  ShopImage  /  ItemRow  /  Failure  /  WishlistHeartButton  /  _WishlistHeartButtonState  /  Function | commerce_models  /  commerce_format | commerce_routes  /  cart_screen  /  delivery_address_screen  /  order_screens  /  product_screen  /  return_screen  /  shop_screen  /  offer_detail_page
lib/features/commerce/presentation/widgets/demo_payment_sheet.dart | showDemoPaymentSheet | commerce_models  /  demo_commerce_repository | —
lib/features/commerce/presentation/widgets/razorpay_checkout_page.dart | RazorpayCheckoutPage  /  _RazorpayCheckoutPageState | commerce_models | commerce_provider

### community

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/community/snapshot.dart | TakePictureScreen  /  _FeedState  /  _TakePictureScreenState  /  _FeedHeader  /  _SourceButton  /  _MessageState  /  _RetryState  /  _ComposerSheet  /  _ComposerSheetState  /  _TargetChip  /  _SnapshotCard  /  _SnapshotDetailScreen  /  _SnapshotDetailScreenState  /  _AvatarBubble  /  _TargetBadge  /  _loadInitial  /  _loadTribes  /  _loadFeed  /  _showSourceSheet  /  _pickImage | snapshot_model  /  tribe_model  /  api_service  /  app_permission_service  /  perf_logger  /  snapshot_service  /  tribe_service  /  app_theme  /  api_error_state | —
lib/features/community/presentation/screens/community_detail_page.dart | CommunityDetailPage  /  _CommunityDetailPageState  /  _refreshTribe  /  _joinTribe  /  _leaveTribe  /  _openEditScreen | tribe_model  /  tribe_service  /  activity_tab  /  edit_community_screen  /  members_tab  /  overview_tab  /  invite_friend_dialog | community_step6  /  my_tribe_list_page  /  tribes_list_page
lib/features/community/presentation/screens/find_your_people_page.dart | FindYourPeoplePage  /  _FindYourPeoplePageState  /  _loadUsers | follow_model  /  tribe_model  /  app_providers  /  buddy_service  /  user_profile_page | homepage  /  my_buddy_page  /  profile_suggested_people_section
lib/features/community/presentation/screens/followers_following_page.dart | FollowersFollowingPage  /  _FollowersFollowingPageState  /  Function  /  _loadData | follow_model  /  moderation_refresh_provider  /  api_service  /  compliance_providers  /  follow_service  /  user_profile_page | homepage  /  user_profile_page  /  profile_header_section  /  stories_page
lib/features/community/presentation/screens/communityprofile/activity_tab.dart | ActivityTab  /  _ActivityTabState  /  _loadPosts  /  _pickMedia  /  _loadCurrentUserId  /  _post  /  _onPostActionSelected | tribe_model  /  api_service  /  app_permission_service  /  snapshot_service  /  tribe_activity_service | community_detail_page
lib/features/community/presentation/screens/communityprofile/community_screen.dart | CommunityScreen | my_tribe_list_page | —
lib/features/community/presentation/screens/communityprofile/edit_community_screen.dart | EditCommunityScreen  /  _EditCommunityScreenState  /  _pickImage  /  _chooseImageSource  /  _save  /  _confirmDeleteTribe | tribe_model  /  tribe_service  /  tribe_image_editor | community_detail_page
lib/features/community/presentation/screens/communityprofile/invite_members_screen.dart | InviteMembersScreen  /  _InviteMembersScreenState  /  _loadSuggestions  /  _inviteSelected | tribe_model  /  tribe_service  /  api_error_state | members_tab
lib/features/community/presentation/screens/communityprofile/members_tab.dart | MembersTab  /  _MembersTabState  /  _loadMembers  /  _makeAdmin  /  _removeMember | tribe_model  /  content_report_service  /  tribe_service  /  invite_members_screen  /  block_user_dialog  /  report_content_dialog  /  api_error_state | community_detail_page
lib/features/community/presentation/screens/communityprofile/overview_tab.dart | OverviewTab | tribe_model  /  chips_widget | community_detail_page
lib/features/community/presentation/screens/createcommunity/community_slide_route.dart | — | — | community_step1  /  my_tribe_list_page  /  tribe_page  /  tribes_list_page  /  my_board_page
lib/features/community/presentation/screens/createcommunity/community_step1.dart | CommunityStep1  /  CommunityStep1State  /  _openTribes | community_draft  /  community_slide_route  /  community_step2  /  tribes_list_page | my_tribe_list_page  /  tribe_page  /  tribes_list_page
lib/features/community/presentation/screens/createcommunity/community_step2.dart | CommunityStep2  /  CommunityStep2State  /  _GoalData | community_draft  /  tribe_model  /  community_step3 | community_step1
lib/features/community/presentation/screens/createcommunity/community_step3.dart | CommunityStep3  /  CommunityStep3State  /  _PrivacyOption | community_draft  /  tribe_model  /  community_step4 | community_step2
lib/features/community/presentation/screens/createcommunity/community_step4.dart | CommunityStep4  /  CommunityStep4State  /  _DashedOutline  /  _DashedRectPainter  /  _showAddRuleDialog | community_draft  /  community_step5 | community_step3
lib/features/community/presentation/screens/createcommunity/community_step5.dart | CommunityStep5  /  CommunityStep5State  /  _DashedRoundedRectPainter  /  _loadSuggestions | community_draft  /  tribe_model  /  tribe_service  /  community_step6  /  api_error_state | community_step4
lib/features/community/presentation/screens/createcommunity/community_step6.dart | CommunityStep6  /  _CommunityStep6State  /  _pickImage  /  _chooseImageSource  /  _finish | community_draft  /  tribe_model  /  tribe_service  /  community_detail_page  /  tribe_image_editor | community_step5
lib/features/community/presentation/screens/mybuddy/friends_share_page.dart | FriendsSharePage  /  _ShareBottomNav  /  _ShareNavButton | share_link_service | deep_link_service  /  my_buddy_page
lib/features/community/presentation/screens/mybuddy/my_buddy_page.dart | MyBuddyPage  /  _MyBuddyPageState  /  _BuddyCard  /  _StatTile  /  _loadData  /  _removeBuddy  /  _decodeDotLottie | buddy_model  /  buddy_service  /  find_your_people_page  /  friends_share_page  /  discover_page  /  my_board_page  /  api_error_state | my_board_page
lib/features/community/presentation/screens/tribe/my_tribe_list_page.dart | MyTribeListPage  /  _MyTribeListPageState  /  _loadMyTribes  /  _openTribes  /  _openCreate | tribe_model  /  tribe_service  /  community_detail_page  /  community_slide_route  /  community_step1  /  tribes_list_page  /  api_error_state | community_screen  /  tribe_page  /  tribes_list_page
lib/features/community/presentation/screens/tribe/tribepreviewsheet.dart | TribePreviewSheet  /  TribePreviewSheetState  /  _loadPreview  /  _joinTribe  /  _leaveTribe | tribe_model  /  tribe_service  /  api_error_state  /  invite_friend_dialog | tribes_list_page
lib/features/community/presentation/screens/tribe/tribes_list_page.dart | TribesListPage  /  _TribesListPageState  /  _loadTribes  /  _joinTribe  /  _showTribePreview  /  _openTribeDetail  /  _openMyTribe | tribe_model  /  api_service  /  tribe_service  /  community_detail_page  /  community_slide_route  /  community_step1  /  my_tribe_list_page  /  tribepreviewsheet  /  api_error_state  /  invite_friend_dialog | homepage  /  community_step1  /  my_tribe_list_page  /  tribe_page
lib/features/community/presentation/screens/tribe/tribe_page.dart | TribePage  /  _TribePageState  /  _loadTribeAvailability | tribe_service  /  community_slide_route  /  community_step1  /  my_tribe_list_page  /  tribes_list_page  /  api_error_state | my_board_page
lib/features/community/presentation/widgets/communityprofile/chips_widget.dart | ChipsWidget | — | overview_tab
lib/features/community/presentation/widgets/communityprofile/header_widget.dart | HeaderWidget | — | —
lib/features/community/presentation/widgets/communityprofile/member_tile.dart | MemberTile | content_report_service  /  block_user_dialog  /  report_content_dialog | —
lib/features/community/presentation/widgets/communityprofile/post_card.dart | PostCard | — | —
lib/features/community/presentation/widgets/communityprofile/share_bottom_sheet.dart | ShareBottomSheet | — | —
lib/features/community/presentation/widgets/communityprofile/tribe_image_editor.dart | TribeImageEditor | — | edit_community_screen  /  community_step6

### core

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/core/config/env.dart | Env | api_endpoints | feature_flags  /  api_client  /  api_environment_interceptor  /  auth_interceptor  /  cert_pinning  /  dio_client  /  api_service  /  token_vault  /  commerce_repository  /  demo_commerce_repository  /  offer_product_model
lib/core/config/feature_flags.dart | FeatureFlagKeys  /  FeatureFlagsState  /  FeatureFlagsNotifier  /  Function  /  initIfNeeded  /  _runInit  /  _loadCachedState | env  /  api_service | discover_page
lib/core/constants/api_endpoints.dart | ApiConstants | — | env  /  board_model  /  follow_model  /  tribe_model  /  authenticated_cached_image  /  authenticated_media  /  api_service  /  auth_provider  /  board_service  /  follow_service  /  api_user_block_service  /  api_user_mute_service  /  notification_service  /  push_notification_service  /  snapshot_service  /  story_service  /  thoughts_service  /  tribe_service  /  discover_challenge_model  /  official_challenge_models  /  official_challenge_overview  /  trending_highlight_ranker  /  cody_screen  /  mind_mirror_player_page  /  offer_repository  /  user_profile_page  /  tribe_rewards_service  /  privacy_settings_page  /  story_post
lib/core/constants/asset_codes.dart | AssetCodes | — | EmotionPage  /  angerpage  /  anxietypage  /  burnoutpage  /  fearpage  /  frustrationpage  /  relationshippage  /  selfdoubtpage  /  shamepage  /  map_inner_state_screen
lib/core/database/app_database.dart | AppDatabase  /  configure  /  create  /  upgrade  /  createGardenTables  /  createChallengeTables | — | garden_stats_local_store  /  local_cache_store  /  nutrition_local_store  /  sync_queue_store
lib/core/database/garden_stats_local_store.dart | GardenSessionRow  /  GardenStatsLocalStore  /  saveSession  /  loadSessions  /  countSessions  /  countThoughts  /  loadSessionDates | app_database | garden_stats_service
lib/core/database/local_cache_store.dart | LocalCacheStore  /  readMap  /  deleteByPrefix  /  writeMap | app_database | mind_mirror_local_store  /  nutrition_chat_local_store  /  nutrition_local_store  /  thoughts_service
lib/core/database/mind_mirror_local_store.dart | MindMirrorLocalStore  /  getCategories  /  saveCategories  /  getSessions  /  saveSessions  /  getSessionDetail | local_cache_store  /  sync_queue_store  /  workout_model | mm_session_service
lib/core/database/nutrition_chat_local_store.dart | NutritionChatLocalStore  /  saveActiveConversation  /  getActiveConversation  /  clearAll  /  clearActiveConversation  /  saveConversationsList | local_cache_store  /  nutrition_model | auth_controller  /  voice_logging_sheet
lib/core/database/nutrition_local_store.dart | NutritionLocalStore  /  getDiary  /  clearAll  /  saveDiary  /  addDiaryEntry  /  saveCompleteMeal | app_database  /  local_cache_store  /  nutrition_model  /  meal_reminder_service | homepage  /  meal_reminder_service  /  meal_timing_service  /  nutrition_service  /  auth_controller  /  challenge_day_check_in_page  /  challenge_hub_page  /  challenges_coordinator  /  nutritionpage  /  search_meals_page  /  voice_logging_sheet
lib/core/database/sync_queue_store.dart | SyncQueueStore  /  enqueue  /  pending  /  markCompleted  /  markFailed  /  removeForEntity | app_database | mind_mirror_local_store  /  nutrition_service
lib/core/models/board_model.dart | BoardProfile  /  BoardConfig  /  BoardPost  /  BoardUploadUrl  /  BoardData | api_endpoints | board_service  /  premium_my_board_card
lib/core/models/buddy_model.dart | BuddyProfile  /  BuddyRequest  /  ChallengeTemplate  /  ChallengeParticipant  /  ChallengeResult  /  BuddyChallenge | — | buddy_service  /  challenge_acceptance_page  /  challenge_finished_page  /  challenge_template_detail_page  /  challenges_page  /  ongoing_challenge_page  /  challenge_mock_service  /  challenges_coordinator  /  my_buddy_page  /  profile_challenges_tab  /  challenge_details_drawer
lib/core/models/bug_report_model.dart | BugReport  /  BugReportSummary | — | bug_report_service  /  issue_reporting_page  /  api_error_state
lib/core/models/community_draft.dart | CommunityDraft | tribe_model | community_step1  /  community_step2  /  community_step3  /  community_step4  /  community_step5  /  community_step6
lib/core/models/dashboard_summary_model.dart | DashboardToday  /  DashboardRecentSession  /  DashboardSummary | — | homepage  /  dashboard_service  /  resumecard
lib/core/models/error_page_content.dart | ErrorPageContent | — | error_page_service  /  api_error_state
lib/core/models/follow_model.dart | FollowUser  /  FollowCounts  /  UserProfileSummary | api_endpoints | homepage  /  follow_provider  /  follow_service  /  find_your_people_page  /  followers_following_page  /  user_profile_page  /  profile_suggested_people_section
lib/core/models/masterclass_model.dart | MasterclassProgressSummary  /  MasterclassHubItem | — | masterclass_service  /  master_hub_screen
lib/core/models/meal_reminder_settings.dart | MealReminderSettings | nutrition_model | meal_reminder_service  /  meal_reminder_settings_page
lib/core/models/member_model.dart | — | — | —
lib/core/models/notification_model.dart | NotificationItem  /  InviteItem  /  ChallengeActionResponse | — | notification_service  /  notification
lib/core/models/nutrition_model.dart | NutritionFoodItem  /  NutritionDiaryEntry  /  NutritionGoals  /  NutritionSummary  /  NutritionScanTimings  /  NutritionScanResult | — | homepage  /  nutrition_chat_local_store  /  nutrition_local_store  /  meal_reminder_settings  /  home_orchestrator  /  meal_reminder_service  /  meal_timing_service  /  notification_action_coordinator  /  nutrition_service  /  nutrition_widget_service  /  calorie_plan_calculator  /  challenge_task_config  /  activity_action_strategy  /  challenge_day_check_in_page  /  challenge_hub_page  /  local_meal_challenge_page  /  challenges_coordinator  /  cody_screen  /  goals_management_page  /  goals_onboarding_page  /  klik_insight_page  /  full_camera_screen  /  meal_reminder_settings_page  /  nutrition_capture_result_screen  /  nutritionpage  /  search_meals_page  /  voice_logging_sheet  /  nutrition_goals_editor_sheet  /  nutrition_summary_card  /  nutritionpanel
lib/core/models/reminder_preferences.dart | ReminderPreferences | — | home_orchestrator  /  reminder_preferences_service
lib/core/models/snapshot_model.dart | SnapshotItem | — | snapshot_service  /  tribe_activity_service  /  snapshot
lib/core/models/thought_model.dart | ThoughtCategory  /  ThoughtSignal  /  Thought  /  ThoughtMapCategory  /  ThoughtMapSignal  /  ThoughtMap  /  ThoughtAsset | — | thoughts_service  /  EmotionPage  /  breaktheloopscreen  /  trigger_thought_picker_page
lib/core/models/tribe_match_model.dart | TribeMatch | — | tribe_model  /  onboarding_service  /  auth_switch_gate  /  goals_onboarding_page  /  buddy_matching_screen  /  tribe_selection_screen  /  tribe_selection_sheet
lib/core/models/tribe_model.dart | TribeMembership  /  Tribe  /  MemberInfo  /  SuggestedUser  /  TribePost | api_endpoints  /  tribe_match_model | homepage  /  community_draft  /  buddy_service  /  tribe_activity_service  /  tribe_service  /  community_detail_page  /  activity_tab  /  edit_community_screen  /  invite_members_screen  /  members_tab  /  overview_tab  /  community_step2  /  community_step3  /  community_step5  /  community_step6  /  find_your_people_page  /  my_tribe_list_page  /  tribepreviewsheet  /  tribes_list_page  /  snapshot  /  profile_page  /  user_profile_page  /  profile_suggested_people_section
lib/core/models/user_profile_extended_model.dart | UserProfileExtended  /  UserFitnessUpdate  /  ProfileImageUploadResult  /  PasswordChangeOtpRequest  /  UserFitnessStats | — | nutrition_service  /  user_alias_service  /  calorie_plan_calculator  /  goals_management_page  /  goals_onboarding_page  /  nutritionpage
lib/core/models/workout_model.dart | SessionModel  /  MindMirrorSessionPayload  /  BrowseResponse  /  WorkoutCategories  /  BrowseItem  /  WorkoutPlan  /  WorkoutDay  /  Exercise | — | mind_mirror_local_store  /  mm_session_service  /  transformation_service  /  challenges_page  /  mind_mirror_page  /  mind_mirror_preview_page  /  series_detail_screen  /  create_plan_page  /  exercise_picker_sheet  /  plan_created_success_page  /  plan_overview_page  /  exercise_ml_panel  /  transformation_exercises_page  /  transformation_overview_page  /  transformation_page  /  transformation_workout_detail_page  /  transformpage  /  resumecard
lib/core/models/workout_session_model.dart | ExerciseStep  /  WorkoutSession  /  WorkoutProgressEntry  /  WorkoutSessionRestore  /  WorkoutChallengeUpdateResult | — | workout_session_service  /  transformpage  /  resumecard
lib/core/network/account_deletion_signal.dart | — | — | account_lifecycle_gate  /  discovery_provider
lib/core/network/api_client.dart | ApiClient  /  ApiException  /  delete | env  /  api_environment_interceptor  /  auth_interceptor  /  cert_pinning  /  token_vault  /  auth_controller | compliance_providers  /  api_content_report_service  /  account_lifecycle_service  /  auth_api  /  auth_controller  /  account_lifecycle_gate  /  run_challenge_page  /  running_repository  /  silver_club_rewards_provider  /  wallet_provider  /  silver_conversion_screen  /  wallet_conversion_service  /  wallet_service  /  account_management_page  /  delete_account_page  /  privacy_settings_page
lib/core/network/api_environment_interceptor.dart | ApiEnvironmentInterceptor | env | api_client  /  dio_client
lib/core/network/authenticated_cached_image.dart | AuthenticatedCachedImage  /  _AuthenticatedCachedImageState  /  _resolve | api_endpoints  /  authenticated_media | run_challenge_page  /  discovery_profile_strip  /  trending_highlights_strip  /  my_board_page  /  premium_my_board_card  /  offer_detail_page  /  discover_offer_card  /  post_detail_page  /  editprofilepage  /  profile_edit_page  /  share_profile_sheet  /  profile_posts_tab  /  profile_header_section  /  profile_media_box  /  profile_suggested_people_section  /  post_video_page  /  stories_page  /  story_viewer_page  /  comments_bottom_sheet  /  story_card  /  user_stories_matrix_grid
lib/core/network/authenticated_media.dart | AuthenticatedMediaRequest  /  _CachedRedirectEntry  /  _getValidTokens  /  resolveAuthenticatedMediaRequest  /  resolveAuthenticatedMediaUrl | api_endpoints  /  token_vault | authenticated_cached_image  /  post_detail_page  /  profile_edit_page  /  profile_header_section  /  video_grid_thumbnail  /  stories_page  /  story_viewer_page
lib/core/network/auth_interceptor.dart | AuthInterceptor  /  Function  /  onRequest  /  onError | env  /  token_vault | api_client
lib/core/network/cert_pinning.dart | — | env | api_client
lib/core/network/dio_client.dart | DioClient  /  _CacheControlDirectives  /  Function  /  clearAuthSession  /  _resolveAccountId | env  /  api_environment_interceptor  /  hive_service  /  token_vault  /  perf_probe | activity_steps_service  /  nutrition_service  /  step_challenge_widget  /  widget_navigation_coordinator  /  auth_controller  /  challenge_hub_page  /  discover_challenges_provider  /  official_challenges_provider  /  step_day_state  /  challenges_repository  /  official_challenges_service  /  commerce_repository  /  demo_commerce_repository  /  discovery_api_service  /  offer_repository  /  tribe_rewards_service  /  main
lib/core/orchestration/app_entry_route.dart | — | — | auth_flow_orchestrator  /  login_page
lib/core/orchestration/auth_flow_orchestrator.dart | AuthFlowResult  /  AuthFlowOrchestrator  /  resolveStartupRoute  /  loginWithEmail | app_entry_route  /  auth_provider | app_providers
lib/core/orchestration/board_api_orchestrator.dart | BoardApiPermissionDeniedException  /  BoardApiOrchestrator  /  Function | — | premium_my_board_card
lib/core/orchestration/home_orchestrator.dart | HomeOrchestrator  /  Function  /  loadHomeSections  /  _loadReminderPreferencesSafely  /  _loadNutritionSummarySafely | nutrition_model  /  reminder_preferences  /  health_provider  /  nutrition_service  /  nutrition_widget_service  /  reminder_preferences_service | app_providers
lib/core/providers/app_providers.dart | — | auth_flow_orchestrator  /  home_orchestrator  /  follow_provider  /  auth_provider  /  compliance_providers  /  health_provider  /  health_sync_service  /  story_provider | homepage  /  moderation_refresh_provider  /  auth_controller  /  auth_switch_gate  /  forgot_password_page  /  login_page  /  otp_page  /  phone_login_page  /  signup_page  /  challenge_day_check_in_page  /  challenge_hub_page  /  challenge_video_review_page  /  run_challenge_page  /  step_day_state  /  cart_screen  /  find_your_people_page  /  discover_page  /  experts_screen  /  health_dashboard_screen  /  health_info_add_screen  /  klik_fitness_combined_screen  /  klik_health_page  /  klik_insight_page  /  klik_vitals_health_combined_screen  /  klik_vitals_page  /  master_hub_screen  /  masterclass_detail_screen  /  my_board_page  /  post_detail_page  /  editprofilepage  /  health_tribe_club_page  /  profile_edit_page  /  profile_page  /  block_user_dialog  /  report_content_dialog  /  profile_challenges_tab  /  profile_posts_tab  /  user_profile_page  /  profile_header_section  /  profile_suggested_people_section  /  program_detail_screen  /  programs_list_screen  /  account_management_page  /  delete_account_page  /  privacy_settings_page  /  settings_page  /  create_story_page  /  post_video_page  /  stories_page  /  story_drafts_page  /  story_posting_progress_screen  /  story_viewer_page  /  comments_bottom_sheet  /  story_card  /  user_stories_matrix_grid  /  explorepage1
lib/core/providers/follow_provider.dart | FollowState  /  FollowNotifier  /  Function | follow_model  /  api_service  /  follow_service | homepage  /  app_providers
lib/core/providers/moderation_refresh_provider.dart | Function | app_providers  /  compliance_providers | followers_following_page  /  block_user_dialog  /  profile_mute_action  /  blocked_accounts_page  /  muted_accounts_page
lib/core/security/privacy_channel.dart | — | — | —
lib/core/services/activity_steps_service.dart | StepSyncResult  /  DailyStepSnapshot  /  StepHistoryResult  /  ActivityStepsService  /  Function  /  syncDailySteps  /  getTodaySteps  /  getStepHistory | dio_client  /  official_challenges_service | challenge_hub_page  /  official_challenges_provider  /  health_tribe_club_page
lib/core/services/api_service.dart | ApiService  /  ApiResponse  /  saveTokens  /  clearTokens  /  clearSessionTokens  /  saveUserId  /  _headers | env  /  api_endpoints  /  token_vault  /  perf_probe | feature_flags  /  follow_provider  /  auth_provider  /  auth_service  /  board_service  /  buddy_service  /  bug_report_service  /  dashboard_service  /  error_page_service  /  expert_service  /  follow_service  /  health_document_service  /  health_provider  /  health_sync_service  /  masterclass_service  /  meal_reminder_service  /  mm_session_service  /  api_user_block_service  /  api_user_mute_service  /  notification_service  /  nutrition_service  /  nutrition_widget_service  /  onboarding_service  /  program_service  /  push_notification_service  /  reminder_preferences_service  /  snapshot_service  /  story_service  /  thoughts_service  /  transformation_service  /  tribe_service  /  user_alias_service  /  workout_session_service  /  auth_switch_gate  /  activity_tab  /  followers_following_page  /  tribes_list_page  /  snapshot  /  goals_onboarding_page  /  health_dashboard_screen  /  klik_vitals_health_combined_screen  /  document_list_widget  /  vital_log_sheet  /  masterclass_detail_screen  /  module_player_screen  /  tribe_selection_sheet  /  premium_my_board_card  /  user_profile_page  /  program_detail_screen  /  series_service  /  account_management_page  /  privacy_settings_page  /  transformation_page  /  transformpage  /  main
lib/core/services/app_permission_service.dart | AppPermissionService  /  requestStartupPermissions  /  _performStartupPermissions  /  requestCamera  /  requestGalleryImages  /  requestGalleryVideos | — | bottomnavigation  /  app_speech_service  /  camera_service  /  tribe_service  /  auth_controller  /  activity_tab  /  snapshot  /  cody_screen  /  lens_screen  /  my_board_page  /  premium_my_board_card  /  full_camera_screen  /  nutritionpage  /  voice_logging_sheet  /  editprofilepage  /  profile_edit_page  /  issue_reporting_page  /  create_plan_page  /  burnitscreen
lib/core/services/app_speech_service.dart | AppSpeechService  /  initialize  /  listen  /  stop  /  cancel | app_permission_service | cody_screen  /  voice_logging_sheet  /  burnitscreen
lib/core/services/auth_provider.dart | AuthProvider  /  _safeRead  /  _safeWrite  /  _safeDelete  /  login  /  signUp | api_endpoints  /  api_service  /  board_service  /  meal_reminder_service  /  push_notification_service  /  snapshot_service  /  widget_navigation_coordinator  /  secure_store  /  token_vault  /  perf_probe  /  auth_controller  /  auth_state  /  onboarding_routing_snapshot | homepage  /  auth_flow_orchestrator  /  app_providers  /  auth_switch_gate  /  otp_page  /  my_board_page
lib/core/services/auth_service.dart | AuthService  /  login | api_service | —
lib/core/services/board_service.dart | BoardService  /  getMyBoard  /  getCachedMyBoard  /  cacheMyBoard  /  clearMyBoardCache  /  _myBoardCacheKey | api_endpoints  /  board_model  /  api_service | auth_provider  /  premium_my_board_card
lib/core/services/buddy_service.dart | BuddyService  /  getCurrentBuddy  /  getFriends  /  getPendingRequests  /  sendBuddyRequest  /  respondToBuddyRequest | buddy_model  /  tribe_model  /  api_service  /  hive_service  /  tribe_service | homepage  /  deep_link_service  /  notification_service  /  auth_controller  /  challenge_acceptance_page  /  challenge_finished_page  /  challenge_hub_page  /  challenge_template_detail_page  /  challenges_page  /  ongoing_challenge_page  /  discover_challenges_provider  /  find_your_people_page  /  my_buddy_page  /  profile_page  /  profile_challenges_tab  /  user_profile_page
lib/core/services/bug_report_service.dart | BugReportService  /  createReport  /  _sendMultipartReport  /  sendOnce  /  getMyReports  /  getMyReportDetail | bug_report_model  /  api_service | issue_reporting_page
lib/core/services/camera_service.dart | CameraService  /  getAvailableCameras  /  getBackCamera  /  getFrontCamera  /  requestCameraPermission  /  isCameraHardwareAvailable | app_permission_service | full_camera_screen  /  create_story_page
lib/core/services/challenge_widget_service.dart | DayChallengeRecord  /  StepWidgetRemoteConfig  /  StepWidgetPayload  /  ChallengeWidgetService  /  _queue  /  Function  /  setAccount  /  resetWidget  /  syncStepWidget | — | step_challenge_widget  /  discover_challenges_provider
lib/core/services/current_location_service.dart | LocationLookupResult  /  CurrentLocationService  /  loadDisplayLocation  /  loadCurrentPlacemark  /  loadCurrentPlacemarkDetailed  /  openLocationSettings  /  openAppSettings | — | cart_screen  /  delivery_address_screen  /  offer_delivery_address_page
lib/core/services/dashboard_service.dart | DashboardService  /  getSummary | dashboard_summary_model  /  api_service | homepage  /  transformpage  /  resumecard
lib/core/services/debug_script.dart | — | — | —
lib/core/services/deep_link_service.dart | DeepLinkService  /  init  /  handleUri  /  _routeToChallenge  /  _routeToStory | buddy_service  /  story_service  /  discover_challenge_model  /  challenge_experience  /  challenge_finished_page  /  ongoing_challenge_page  /  official_challenges_service  /  friends_share_page  /  discover_page  /  user_profile_page  /  story_post  /  story_viewer_page  /  main | main
lib/core/services/device_contacts_service.dart | DeviceContact  /  DeviceContactsService  /  getContacts | — | —
lib/core/services/error_page_service.dart | ErrorPageService  /  getRandomErrorPage | error_page_content  /  api_service | api_error_state
lib/core/services/expert_service.dart | ExpertCategory  /  ExpertSummary  /  ExpertDetail  /  ExpertAppointment  /  ExpertService  /  getCategories  /  getExperts  /  getExpertDetail  /  getAvailability  /  bookAppointment | api_service | expert_detail_screen  /  experts_screen
lib/core/services/follow_service.dart | FollowService  /  _resolveCurrentUserId  /  followUser  /  unfollowUser  /  acceptFollowRequest  /  declineFollowRequest | api_endpoints  /  follow_model  /  api_service  /  hive_service  /  tribe_service | homepage  /  follow_provider  /  notification_service  /  followers_following_page  /  profile_page  /  user_profile_page  /  profile_header_section
lib/core/services/garden_stats_service.dart | GardenSession  /  GardenStats  /  GardenStatsService  /  loadStats  /  loadThoughtCount  /  _migrateSharedPreferencesStats  /  plantTree | garden_stats_local_store | profile_page  /  breaktheloopscreen
lib/core/services/health_document_service.dart | HealthDocumentUploadResult  /  HealthDocumentService  /  uploadDocumentFile  /  createDocumentRecord  /  parseDocument  /  _uploadFile  /  _sendUpload | api_service | health_dashboard_screen  /  health_info_add_screen  /  klik_fitness_combined_screen  /  klik_vitals_health_combined_screen  /  lens_screen  /  full_camera_screen
lib/core/services/health_provider.dart | HealthProvider  /  Function  /  _currentAccountId | api_service  /  health_sync_service  /  hive_service | home_orchestrator  /  app_providers  /  auth_controller  /  challenge_day_check_in_page  /  challenge_hub_page  /  insight_card_resolver  /  klik_insight_page  /  healthsummarypanel
lib/core/services/health_sync_service.dart | HealthDailySummary  /  HealthSyncService  /  isHealthAvailable  /  hasStepPermission  /  isConnected  /  wasPermissionDenied  /  requestPermissions | api_service | app_providers  /  health_provider  /  challenge_hub_page  /  insight_card_resolver  /  goals_onboarding_page  /  health_dashboard_screen  /  klik_vitals_health_combined_screen  /  health_tribe_club_page
lib/core/services/hive_service.dart | HiveService  /  init  /  getBox  /  put  /  delete  /  clear | — | dio_client  /  buddy_service  /  follow_service  /  health_provider  /  discover_challenges_provider  /  official_challenges_service  /  run_challenge_store  /  commerce_provider  /  offer_repository  /  tribe_rewards_service  /  series_service  /  story_provider  /  main
lib/core/services/image_compression_service.dart | ImageCompressionService  /  _FallbackCropParams  /  _FallbackCompressParams  /  disposeDetector  /  _nativeResizeAndSave  /  compressAndResize  /  _compressAndResizeFallback  /  detectAndCropFood | — | nutrition_service  /  full_camera_screen  /  nutritionpage  /  voice_logging_sheet
lib/core/services/masterclass_service.dart | MasterclassService  /  loadHubItems  /  loadModuleContent  /  _loadAccessIds  /  _loadProgressSummaries | masterclass_model  /  api_service | master_hub_screen  /  module_player_screen
lib/core/services/meal_reminder_service.dart | MealReminderService  /  _getScopedSettingsKey  /  _getSkipStorageKey  /  markMealSkipped  /  isMealSkipped  /  onDiaryUpdated | nutrition_local_store  /  meal_reminder_settings  /  nutrition_model  /  api_service  /  meal_timing_service  /  notification_action_coordinator | nutrition_local_store  /  auth_provider  /  notification_action_coordinator  /  reminder_preferences_service  /  auth_controller  /  meal_reminder_settings_page  /  main
lib/core/services/meal_timing_service.dart | MealTimingResult  /  MealTimingService  /  calculateMealTiming | nutrition_local_store  /  nutrition_model | meal_reminder_service
lib/core/services/media_cache_manager.dart | MediaCacheManager  /  _getCacheDirectory  /  getCachedFile  /  getOrDownloadMediaFile  /  getOrDownloadMediaFileForKey  /  clearOldCache | — | mind_mirror_player_page  /  stories_page  /  story_viewer_page
lib/core/services/mm_session_service.dart | SessionService  /  _getFirstSuccessful  /  _sendRequest  /  _writeLocalCacheSafely  /  Function | mind_mirror_local_store  /  workout_model  /  api_service | mind_mirror_page  /  mind_mirror_player_page  /  mind_mirror_preview_page
lib/core/services/notification_action_coordinator.dart | NotificationActionCoordinator  /  _checkColdStartLaunchNotification  /  _restorePendingAction  /  _attemptDispatch  /  _handleCameraAction  /  _handleVoiceAction | nutrition_model  /  meal_reminder_service  /  full_camera_screen  /  search_meals_page  /  voice_logging_sheet  /  main  /  notification | bottomnavigation  /  meal_reminder_service  /  push_notification_service  /  auth_controller  /  main
lib/core/services/notification_permission_service.dart | NotificationPermissionService  /  requestPermission | push_notification_service | notification
lib/core/services/notification_service.dart | _NotificationCacheEntry  /  NotificationService  /  getNotifications  /  createNotification  /  markAsRead  /  markAllAsRead  /  deleteNotification | api_endpoints  /  notification_model  /  api_service  /  buddy_service  /  follow_service | notification
lib/core/services/nutrition_service.dart | NutritionInferenceMetadata  /  NutritionCorrectionResult  /  NutritionService  /  Function  /  getDiary  /  getSummary  /  getGoals  /  ensureGoalsSeededFromProfile | nutrition_local_store  /  sync_queue_store  /  nutrition_model  /  user_profile_extended_model  /  dio_client  /  api_service  /  image_compression_service  /  nutrition_widget_service  /  onboarding_service  /  perf_logger  /  user_alias_service  /  calorie_plan_calculator  /  official_challenges_service | homepage  /  home_orchestrator  /  auth_controller  /  official_challenges_provider  /  cody_screen  /  goals_management_page  /  goals_onboarding_page  /  klik_insight_page  /  full_camera_screen  /  nutrition_capture_result_screen  /  nutritionpage  /  search_meals_page  /  voice_logging_sheet  /  nutrition_goals_editor_sheet  /  health_tribe_club_page
lib/core/services/nutrition_widget_service.dart | WidgetSessionToken  /  NutritionWidgetService  /  Function  /  initializeWithAuthState  /  onUserAuthenticated  /  onUserLoggedOut  /  commitTodaySummary | nutrition_model  /  api_service | home_orchestrator  /  nutrition_service  /  main
lib/core/services/onboarding_service.dart | OnboardingProgress  /  OnboardingResult  /  OnboardingService  /  getOnboarding  /  patchStep  /  complete  /  getTribeMatches  /  _fetchTribeMatches | tribe_match_model  /  api_service  /  tribe_service  /  onboarding_routing_snapshot | nutrition_service  /  calorie_plan_calculator  /  auth_switch_gate  /  goals_management_page  /  goals_onboarding_page  /  tribe_selection_sheet  /  nutritionpage
lib/core/services/perf_logger.dart | PerfStep  /  PerfSession  /  PerfLogger  /  Function  /  endSession  /  getLogs  /  getLogPath  /  clearLogs | — | nutrition_service  /  snapshot_service  /  snapshot  /  full_camera_screen  /  nutritionpage  /  voice_logging_sheet
lib/core/services/program_service.dart | ProgramsListData  /  ProgramListItem  /  ProgramEnrollment  /  ProgramProgressSummary  /  ProgramService  /  listPrograms  /  getEnrollments | api_service | programs_list_screen
lib/core/services/push_notification_service.dart | PushNotificationService  /  Function | api_endpoints  /  api_service  /  notification_action_coordinator  /  main  /  notification | auth_provider  /  notification_permission_service  /  auth_controller  /  main  /  notification
lib/core/services/reminder_preferences_service.dart | ReminderPreferencesService  /  getPreferences  /  updatePreferences  /  _saveLocally | reminder_preferences  /  api_service  /  meal_reminder_service | home_orchestrator
lib/core/services/secure_storage_service.dart | SecureStorageService  /  saveAuthSession  /  getAccessToken  /  getRefreshToken  /  getUserId  /  isBiometricEnabled | secure_store  /  token_vault | —
lib/core/services/share_link_service.dart | ShareLinkService  /  shareStory  /  shareChallenge  /  shareProfile  /  shareInvite  /  shareToWhatsApp | — | challenge_finished_page  /  friends_share_page  /  share_profile_sheet  /  story_card  /  finishpage
lib/core/services/snapshot_service.dart | SnapshotUploadUrl  /  SnapshotService  /  requestUploadUrl  /  uploadFile  /  createSnapshot  /  listSnapshots  /  getSnapshot | api_endpoints  /  snapshot_model  /  api_service  /  perf_logger | auth_provider  /  tribe_activity_service  /  activity_tab  /  snapshot
lib/core/services/step_challenge_widget.dart | — | dio_client  /  challenge_widget_service  /  challenge_task_config  /  discover_challenge_model  /  official_challenge_models  /  challenges_provider  /  discover_challenges_provider  /  official_challenges_provider  /  step_day_state | homepage
lib/core/services/step_widget_store.dart | StepWidgetStore  /  _loadArtwork | — | —
lib/core/services/story_content_validator.dart | StoryContentValidator  /  StoryValidationException | — | story_service  /  story_draft_model  /  post_video_page  /  story_editor_page  /  story_posting_progress_screen  /  story_provider
lib/core/services/story_media_pipeline.dart | ImageValidationResult  /  VideoValidationResult  /  StoryMediaPipeline  /  compositeAndRasterizeImage  /  validateImageFile  /  probeMp4Duration  /  _scanBoxesForMvhd  /  validateVideoFile | — | challenge_day_check_in_page  /  nutrition_capture_result_screen  /  profile_posts_tab  /  post_video_page  /  story_drafts_page  /  story_editor_page  /  story_posting_progress_screen  /  story_provider
lib/core/services/story_service.dart | UploadCancelledException  /  StoryService  /  StoryReactionUpdate  /  uploadImage  /  uploadMedia  /  uploadMediaWithProgress  /  createStory  /  findExistingStory | api_endpoints  /  api_service  /  story_content_validator  /  story_post | deep_link_service  /  run_challenge_page  /  discovery_provider  /  story_posting_progress_screen  /  user_stories_matrix_grid  /  story_provider
lib/core/services/thoughts_service.dart | ThoughtsService  /  getCategories  /  getSignals  /  listThoughts  /  getThought  /  getRandomThought | api_endpoints  /  local_cache_store  /  thought_model  /  api_service | EmotionPage  /  breakloop  /  breakloopscreen  /  breaktheloopscreen  /  trigger_thought_picker_page
lib/core/services/transformation_service.dart | TransformationException  /  TransformationService  /  FavoriteToggleResult  /  browseWorkouts  /  getWorkoutCategories  /  getPlanDetail  /  getUserCustomPlans  /  saveCustomPlan | workout_model  /  api_service | plan_overview_page  /  transformation_exercises_page  /  transformation_overview_page  /  transformation_page  /  transformation_workout_detail_page  /  transformpage  /  resumecard
lib/core/services/tribe_activity_service.dart | TribeActivityResult  /  TribeActivityService  /  getPosts  /  createPost  /  deletePost  /  updatePostCaption | snapshot_model  /  tribe_model  /  snapshot_service | activity_tab
lib/core/services/tribe_service.dart | TribeJoinException  /  TribeValidationResult  /  TribeService  /  listTribes  /  getMyTribes  /  getTribeDetail  /  getTribeStatus  /  getCurrentMembership | api_endpoints  /  tribe_model  /  api_service  /  app_permission_service  /  onboarding_routing_snapshot | buddy_service  /  follow_service  /  onboarding_service  /  community_detail_page  /  edit_community_screen  /  invite_members_screen  /  members_tab  /  community_step5  /  community_step6  /  my_tribe_list_page  /  tribe_page  /  tribepreviewsheet  /  tribes_list_page  /  snapshot  /  tribe_selection_sheet
lib/core/services/user_alias_service.dart | UserAliasService  /  getProfile  /  updateProfile  /  updateFitness  /  uploadProfileImage  /  deleteProfileImage | user_profile_extended_model  /  api_service | nutrition_service  /  change_password_otp_page  /  goals_management_page  /  goals_onboarding_page  /  nutritionpage
lib/core/services/widget_navigation_coordinator.dart | WidgetNavigationCoordinator  /  _restorePendingUri  /  _attemptDispatch  /  _handleCameraAction  /  _handleVoiceAction | dio_client  /  challenge_experience  /  challenges_page  /  local_meal_challenge_page  /  run_challenge_page  /  discover_challenges_provider  /  full_camera_screen  /  nutritionpage  /  search_meals_page  /  voice_logging_sheet  /  create_story_page | bottomnavigation  /  auth_provider  /  auth_controller  /  main
lib/core/services/workout_session_service.dart | WorkoutSessionService  /  startSession  /  getSession  /  logProgress  /  pauseSession  /  resumeSession | workout_session_model  /  api_service | transformpage  /  resumecard
lib/core/storage/secure_store.dart | SecureStore  /  read  /  write  /  delete  /  wipe | — | auth_provider  /  secure_storage_service  /  token_vault  /  auth_controller  /  onboarding_routing_snapshot  /  main
lib/core/storage/token_vault.dart | AuthTokens  /  TokenVault  /  refreshTokens  /  save  /  read  /  _readFromStore  /  _migrateLegacyTokens | env  /  secure_store  /  perf_probe | api_client  /  auth_interceptor  /  authenticated_media  /  dio_client  /  api_service  /  auth_provider  /  secure_storage_service  /  auth_api  /  auth_controller  /  apple_sign_in  /  biometric_lock_screen  /  cody_screen  /  tribe_rewards_service  /  settings_page  /  stories_page  /  main
lib/core/theme/app_colors.dart | AppColors | — | homepage  /  theme  /  otp_page  /  phone_login_page  /  terms_acceptance_page  /  challenge_hub_page  /  challenge_detail_sheet  /  challenge_progress_calendar  /  discover_challenge_card  /  try_klik_reward_sheet  /  healthsummarypanel  /  mind_mirror_page  /  mind_mirror_preview_page  /  meal_logged_reward_sheet  /  profile_score_card  /  tribe_points_header_widget  /  challenge_details_drawer  /  create_plan_page  /  exercise_picker_sheet  /  plan_created_success_page  /  plan_overview_page  /  get_expert_coming_soon_page  /  transformation_exercises_page  /  transformation_page  /  gaminghub  /  explorepage1  /  EmotionPage  /  Fightdevilpage  /  avatarscreen  /  breakloop  /  breakloopscreen  /  buildavatar  /  coming_soon_page  /  mapsurrounding  /  page2  /  page3  /  loopbrokencard  /  sectionlabel
lib/core/theme/app_text_styles.dart | TextStyles  /  AppTextStyles | — | homepage  /  theme  /  try_klik_reward_sheet  /  healthsummarypanel  /  nutrition_summary_card  /  gaminghub  /  explorepage1  /  EmotionPage  /  sectionlabel
lib/core/theme/app_theme.dart | AppColors  /  AppTheme | — | theme  /  snapshot  /  expert_detail_screen  /  experts_screen  /  cody_screen  /  health_dashboard_screen  /  lens_screen  /  document_list_widget  /  vital_log_sheet  /  vitals_chart_widget  /  master_hub_screen  /  masterclass_detail_screen  /  module_player_screen  /  program_detail_screen  /  programs_list_screen  /  faq_section_widget  /  phase_timeline_widget  /  pricing_section_widget  /  create_story_page  /  stories_page  /  story_drafts_page  /  story_card  /  api_error_state  /  ios_bottom_nav
lib/core/theme/theme.dart | — | app_colors  /  app_text_styles  /  app_theme | —
lib/core/utils/calorie_plan_calculator.dart | CaloriePlanResult  /  CaloriePlanCalculator | nutrition_model  /  user_profile_extended_model  /  onboarding_service | nutrition_service  /  goals_management_page  /  goals_onboarding_page  /  nutritionpage  /  nutrition_goals_editor_sheet
lib/core/utils/perf_probe.dart | PerfProbe  /  _HttpSpan | — | bottomnavigation  /  dio_client  /  api_service  /  auth_provider  /  token_vault  /  auth_controller  /  auth_switch_gate  /  discover_page  /  main
lib/core/utils/phone_number_formatter.dart | IndianPhoneNumberAutofillFormatter | — | phone_login_page  /  editprofilepage
lib/core/utils/request_id.dart | RequestId | — | wallet_conversion_service
lib/core/widgets/custom_update_dialog.dart | CustomUpdateDialog  /  _CustomUpdateDialogState  /  _SpringButton  /  _SpringButtonState  /  HealthTribeUpgradeGate  /  _HealthTribeUpgradeGateState  /  show  /  _checkUpdate | — | main
lib/core/services/compliance/compliance_providers.dart | TermsAcceptedNotifier  /  BlockedUsersNotifier  /  check  /  recordAcceptance  /  load  /  blockUser  /  unblockUser | api_client  /  content_report_service  /  terms_acceptance_service  /  user_block_service  /  api_content_report_service  /  api_user_block_service  /  api_user_mute_service  /  auth_controller  /  auth_state | app_providers  /  moderation_refresh_provider  /  muted_users_provider  /  phone_login_page  /  signup_page  /  terms_acceptance_page  /  followers_following_page  /  block_user_dialog  /  profile_mute_action  /  report_content_dialog  /  blocked_accounts_page  /  muted_accounts_page  /  story_provider
lib/core/services/compliance/content_report_service.dart | ContentReportRequest  /  ContentReportResult  /  IContentReportService  /  MockContentReportService  /  submitReport | — | compliance_providers  /  api_content_report_service  /  members_tab  /  member_tile  /  report_content_dialog  /  user_profile_page  /  stories_page  /  comments_bottom_sheet
lib/core/services/compliance/muted_users_provider.dart | MutedUsersState  /  MutedUsersNotifier  /  load  /  _load  /  setMuted | compliance_providers  /  api_user_mute_service | profile_mute_action  /  muted_accounts_page
lib/core/services/compliance/terms_acceptance_service.dart | TermsAcceptanceRecord  /  TermsAcceptanceResult  /  ITermsAcceptanceService  /  MockTermsAcceptanceService  /  hasAcceptedTerms  /  getAcceptanceRecord  /  recordAcceptance  /  clearAcceptance | — | compliance_providers
lib/core/services/compliance/user_block_service.dart | BlockedUser  /  BlockUserResult  /  UnblockUserResult  /  IUserBlockService  /  MockUserBlockService  /  getBlockedUsers  /  isUserBlocked  /  getBlockedUserIds  /  blockUser  /  unblockUser | — | compliance_providers  /  api_user_block_service  /  blocked_accounts_page  /  story_provider
lib/core/services/moderation/api_content_report_service.dart | ApiContentReportService  /  submitReport | api_client  /  content_report_service | compliance_providers
lib/core/services/moderation/api_user_block_service.dart | ApiUserBlockService  /  Function  /  getBlockedUsers  /  _fetchBlockedUsers  /  getBlockedUserIds  /  isUserBlocked | api_endpoints  /  api_service  /  user_block_service | compliance_providers
lib/core/services/moderation/api_user_mute_service.dart | MutedUser  /  ApiUserMuteService  /  Function  /  _request  /  getMutedUsers  /  _fetchMutedUsers  /  getMutedUserIds | api_endpoints  /  api_service | compliance_providers  /  muted_users_provider  /  muted_accounts_page

### discover

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/discover/data/discovery_api_service.dart | DiscoveryApiService  /  fetchActiveFilters  /  fetchFilterContent  /  fetchLatestStory | dio_client  /  discovery_models | discovery_provider
lib/features/discover/domain/trending_highlight_ranker.dart | TrendingAuthorGroup  /  TrendingHighlightRanker | api_endpoints  /  story_post | discovery_models  /  discover_page  /  trending_highlights_strip
lib/features/discover/providers/discovery_provider.dart | DiscoveryTabContentState  /  DiscoveryState  /  DiscoveryNotifier  /  initIfNeeded  /  refresh  /  loadDiscovery  /  _performLoadDiscovery  /  selectFilter | account_deletion_signal  /  story_service  /  account_lifecycle_gate  /  discover_challenge_model  /  official_challenge_overview  /  official_challenges_provider  /  discovery_api_service  /  discovery_models  /  story_post | auth_controller  /  auth_switch_gate  /  discover_page
lib/features/discover/domain/models/discovery_models.dart | DiscoveryFilter  /  DiscoveryProfileItem  /  DiscoveryContentPage  /  LatestAccessibleStoryResult  /  DiscoveryException | discover_challenge_model  /  trending_highlight_ranker  /  story_post | discovery_api_service  /  discover_page  /  discovery_profile_strip  /  discovery_provider
lib/features/discover/presentation/screens/discover_page.dart | DiscoverPage  /  _DiscoverPageState  /  _SlideFadeTransition  /  _DiscoverFilterBar  /  _OfferSection  /  _LegacyTrendingSection  /  _DynamicProfileStripSection  /  _DynamicStorySliverSection  /  _DynamicChallengeSliverSection  /  _ChallengesCatalogSliver  /  _DiscoverWalletPill  /  _initFeatureFlagsAndEvaluateLegacyStories  /  _loadSeriesPrograms  /  _fetchSeriesPrograms  /  _openChallengeHub  /  _openWallet | bottomnavigation  /  feature_flags  /  app_providers  /  perf_probe  /  challenge_task_config  /  discover_challenge_model  /  challenge_experience  /  local_meal_challenge_page  /  run_challenge_page  /  discover_challenge_card  /  discover_challenges_provider  /  commerce_routes  /  commerce_provider  /  discovery_models  /  trending_highlight_ranker  /  discovery_profile_strip  /  trending_highlights_strip  /  discovery_provider  /  offer_detail_page  /  discover_offer_card  /  offer_provider  /  membership_state  /  health_tribe_club_page  /  wallet_provider  /  reward_coin_image  /  series_program  /  series_service  /  series_program_card  /  story_post  /  story_viewer_page  /  story_card | bottomnavigation  /  deep_link_service  /  my_buddy_page  /  health_tribe_club_page  /  challenge_details_drawer
lib/features/discover/presentation/widgets/discovery_profile_strip.dart | DiscoveryProfileStrip  /  _DiscoveryProfileRingItem | authenticated_cached_image  /  discovery_models | discover_page
lib/features/discover/presentation/widgets/trending_highlights_strip.dart | TrendingHighlightsStrip  /  _TrendingHighlightRingItem | authenticated_cached_image  /  trending_highlight_ranker | discover_page

### experts

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/experts/screens/experts_screen.dart | ExpertsScreen  /  _ExpertsScreenState  /  _TabButton  /  _CategoryChip  /  _ExpertCard  /  _StatusChips  /  _MyExpertsSummary  /  _AppointmentCard  /  _StatusPill  /  _ErrorState  /  _loadExplore  /  _loadAppointments  /  _loadMyExperts  /  _onExpertTap  /  _cancelAppointment | app_providers  /  expert_service  /  app_theme  /  expert_detail_screen  /  api_error_state  /  hub_gif_loader | explorepage1
lib/features/experts/screens/expert_detail_screen.dart | ExpertDetailScreen  /  _ExpertDetailScreenState  /  _load  /  _bookAppointment | expert_service  /  app_theme  /  api_error_state | experts_screen

### health_vitals

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/health_vitals/domain/insight_card_resolver.dart | InsightMetricSlot  /  InsightFitnessViewModel  /  InsightHealthViewModel  /  InsightCardResolver | health_provider  /  health_sync_service | klik_insight_page
lib/features/health_vitals/presentation/screens/cody_screen.dart | CodyScreen  /  _CodyScreenState  /  _ChatMsg  /  _MessageBubble  /  _DocAttachmentBubble  /  _ImageAttachmentBubble  /  _TypingIndicator  /  _QuickPromptChip  /  _MealSelectionCard  /  _MealButton  /  _ChatDatabaseHelper  /  _updateMessage  /  _loadMessages  /  _pickNutritionImage  /  _sendNutritionImageMessage  /  _toggleVoiceCodyInput | api_endpoints  /  nutrition_model  /  app_permission_service  /  app_speech_service  /  nutrition_service  /  token_vault  /  app_theme  /  nutritionpage | health_dashboard_screen  /  full_camera_screen
lib/features/health_vitals/presentation/screens/goals_management_page.dart | GoalsManagementPage  /  _GoalsManagementPageState  /  Function  /  _loadInitialState  /  _openWeightSheet | nutrition_model  /  user_profile_extended_model  /  nutrition_service  /  onboarding_service  /  user_alias_service  /  calorie_plan_calculator  /  nutrition_goals_editor_sheet | settings_page
lib/features/health_vitals/presentation/screens/goals_onboarding_page.dart | GoalsOnboardingPage  /  _GoalsOnboardingPageState  /  RulerSlider  /  _RulerSliderState  /  _RulerPainter  /  _CuratingScreenAnimation  /  _CuratingScreenAnimationState  /  _CuratingLoaderPainter  /  _CaloriePlanPainter  /  _prefillExistingProfile  /  _nextStep  /  _persistLocalProfileAndGoals  /  _completeAndShowPlan  /  _finishAfterPlanReveal | bottomnavigation  /  nutrition_model  /  tribe_match_model  /  user_profile_extended_model  /  api_service  /  health_sync_service  /  nutrition_service  /  onboarding_service  /  user_alias_service  /  calorie_plan_calculator  /  auth_switch_gate  /  buddy_matching_screen  /  tribe_selection_screen  /  nutrition_goals_editor_sheet | auth_switch_gate  /  login_page  /  otp_page
lib/features/health_vitals/presentation/screens/health_dashboard_screen.dart | HealthDashboardScreen  /  _HealthDashboardScreenState  /  _VitalsTab  /  _SummaryCard  /  _HealthHubSyncBanner  /  _HealthHubSyncBannerState  /  _VitalGridCard  /  _MetricChip  /  _VitalEntryTile  /  _DocumentUploadSheet  /  _DocumentUploadSheetState  /  _SharingTab  /  _SharingTabState  /  _CommentsTab  /  _CommentsTabState  /  _FoodTab  /  _FoodCard  /  _DiseaseProfileTab  /  _GlobalFilterChip  /  _InsightsTab  /  _InsightCard  /  _RxTab  /  _RxCard  /  _autoSyncOnResume  /  _checkStatus  /  _handleSync  /  _saveDocument  /  _load | bottomnavigation  /  app_providers  /  api_service  /  health_document_service  /  health_sync_service  /  app_theme  /  cody_screen  /  lens_screen  /  document_list_widget  /  vital_log_sheet  /  hub_gif_loader | healthsummarypanel  /  full_camera_screen  /  voice_logging_sheet  /  explorepage1
lib/features/health_vitals/presentation/screens/health_info_add_screen.dart | HealthInfoAddScreen  /  _HealthInfoAddScreenState  /  _pickImage  /  _handleDone | app_providers  /  health_document_service  /  full_camera_screen | klik_fitness_combined_screen  /  klik_vitals_health_combined_screen
lib/features/health_vitals/presentation/screens/klik_fitness_combined_screen.dart | FitnessMetricDefinition  /  FitnessMetricData  /  KlikFitnessCombinedScreen  /  _KlikFitnessCombinedScreenState  /  FitnessSparklineChartPainter  /  FitnessMascotPainter  /  _syncHealthHub | app_providers  /  health_document_service  /  health_info_add_screen  /  full_camera_screen | klik_insight_page
lib/features/health_vitals/presentation/screens/klik_health_page.dart | KlikHealthPage  /  _KlikHealthPageState | app_providers  /  vital_log_sheet | klik_insight_page
lib/features/health_vitals/presentation/screens/klik_insight_page.dart | KlikInsightPage  /  _KlikInsightPageState  /  _Header  /  _InsightsDashboardGrid  /  _InsightNutritionCard  /  _InsightFitnessCard  /  _InsightHealthCard  /  _MacroCircularGauge  /  _CircularGaugePainter  /  _CalorieWeeklyChartCard  /  _CalorieWeeklyChartCardState  /  _CalorieBar  /  _BarData  /  _SmartInsightsCard  /  _InsightTile  /  _CalorieMeterData  /  _triggerHealthSync  /  _openNutritionFoodLog  /  _refreshNutritionData  /  _openCameraScreen | bottomnavigation  /  nutrition_model  /  app_providers  /  health_provider  /  nutrition_service  /  insight_card_resolver  /  klik_fitness_combined_screen  /  klik_health_page  /  klik_vitals_health_combined_screen  /  klik_vitals_page  /  full_camera_screen  /  nutritionpage | bottomnavigation
lib/features/health_vitals/presentation/screens/klik_vitals_health_combined_screen.dart | HealthMetricDefinition  /  HealthMetricData  /  KlikVitalsHealthCombinedScreen  /  _KlikVitalsHealthCombinedScreenState  /  StethoscopeMascotPainter  /  SugarCubesPainter  /  BloodPressureIconPainter  /  CellClusterPainter  /  IronCapsulePainter  /  VitaminBottlePainter  /  WeighingScalePainter  /  SparklineChartPainter  /  _syncHealthHub | app_providers  /  api_service  /  health_document_service  /  health_sync_service  /  health_info_add_screen  /  full_camera_screen | klik_insight_page
lib/features/health_vitals/presentation/screens/klik_vitals_page.dart | KlikVitalsPage  /  _KlikVitalsPageState | app_providers  /  vital_log_sheet | klik_insight_page
lib/features/health_vitals/presentation/screens/lens_screen.dart | LensScreen  /  _LensScreenState  /  _StepIndicator  /  _PickerCard  /  _TypeChip  /  _ErrorBanner  /  _pickCamera  /  _pickGallery  /  _pickAny  /  _upload | bottomnavigation  /  app_permission_service  /  health_document_service  /  app_theme | health_dashboard_screen
lib/features/health_vitals/presentation/widgets/bottom_controls.dart | BottomControls  /  _BottomControlsState  /  _RoundAssetButton | — | full_camera_screen
lib/features/health_vitals/presentation/widgets/camera_preview_widget.dart | CameraPreviewWidget | — | full_camera_screen
lib/features/health_vitals/presentation/widgets/document_list_widget.dart | DocumentListWidget  /  _FilterChip  /  _DocumentCard  /  _TypeBadge | api_service  /  app_theme | health_dashboard_screen
lib/features/health_vitals/presentation/widgets/healthsummarypanel.dart | HealthSummaryPanel  /  _HomeMetricData  /  _HealthMetricTile  /  ArrowChip | health_provider  /  app_colors  /  app_text_styles  /  health_dashboard_screen | homepage
lib/features/health_vitals/presentation/widgets/scanner_overlay.dart | ScannerOverlay  /  _ScannerOverlayState  /  _FrameCorner | voice_logging_sheet | full_camera_screen
lib/features/health_vitals/presentation/widgets/vitals_chart_widget.dart | VitalsChartWidget | app_theme | —
lib/features/health_vitals/presentation/widgets/vital_log_sheet.dart | VitalLogSheet  /  _VitalLogSheetState  /  _save | api_service  /  app_theme | health_dashboard_screen  /  klik_health_page  /  klik_vitals_page  /  full_camera_screen

### main.dart

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/main.dart | MyApp  /  _MyAppState  /  AppScrollBehavior  /  main  /  _initFirebaseSafely | dio_client  /  api_service  /  deep_link_service  /  hive_service  /  meal_reminder_service  /  notification_action_coordinator  /  nutrition_widget_service  /  push_notification_service  /  widget_navigation_coordinator  /  secure_store  /  token_vault  /  perf_probe  /  custom_update_dialog  /  auth_switch_gate  /  splash_screen | homepage  /  deep_link_service  /  notification_action_coordinator  /  push_notification_service  /  full_camera_screen  /  nutritionpage  /  stories_page

### masterclass

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/masterclass/screens/masterclass_detail_screen.dart | MasterclassDetailScreen  /  _MasterclassDetailScreenState  /  _load  /  _toggleModuleComplete | app_providers  /  api_service  /  app_theme  /  module_player_screen  /  api_error_state | master_hub_screen
lib/features/masterclass/screens/master_hub_screen.dart | MasterHubScreen  /  _MasterHubScreenState  /  _MasterclassCard  /  _load | masterclass_model  /  app_providers  /  masterclass_service  /  app_theme  /  masterclass_detail_screen  /  api_error_state  /  hub_gif_loader | explorepage1
lib/features/masterclass/screens/module_player_screen.dart | ModulePlayerScreen  /  _ModulePlayerScreenState  /  _ModuleBlock  /  _TextBlock  /  _TextLine  /  _ImageBlock  /  _VideoBlock  /  _VideoBlockState  /  _LottieBlock  /  _QuizBlock  /  _QuizBlockState  /  _FlipCardBlock  /  _FlipCardBlockState  /  _CardBlock  /  _RowBlock  /  _ContentCard  /  _EmptyContent  /  _PlaceholderBlock  /  _MediaLoader  /  _loadModule  /  _markComplete  /  _init | api_service  /  masterclass_service  /  app_theme  /  api_error_state | masterclass_detail_screen

### matching

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/matching/screens/buddy_matching_screen.dart | MatchingStepData  /  OrbitBuddy  /  BuddyMatchingScreen  /  _BuddyMatchingScreenState  /  _UnevenCircleSpec  /  _RadarCirclesPainter | bottomnavigation  /  tribe_match_model  /  tribe_selection_sheet | goals_onboarding_page
lib/features/matching/screens/tribe_selection_screen.dart | TribeSelectionScreen | tribe_match_model  /  tribe_selection_sheet | auth_switch_gate  /  goals_onboarding_page
lib/features/matching/screens/tribe_selection_sheet.dart | TribeSelectionItem  /  TribeSelectionSheet  /  _TribeSelectionSheetState  /  show  /  _checkExistingMembership  /  _fetchMatches  /  _handleJoin | tribe_match_model  /  api_service  /  onboarding_service  /  tribe_service  /  auth_switch_gate  /  tribe_welcome_screen | buddy_matching_screen  /  tribe_selection_screen  /  tribe_welcome_screen
lib/features/matching/screens/tribe_welcome_screen.dart | TribeWelcomeScreen | bottomnavigation  /  tribe_selection_sheet | tribe_selection_sheet

### mind_mirror

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/mind_mirror/mind_mirror_lottie_thumbnail.dart | MindMirrorLottieThumbnail  /  MindMirrorLottieThumbnailState  /  _loadComposition | — | mind_mirror_page  /  mind_mirror_preview_page
lib/features/mind_mirror/mind_mirror_page.dart | MindMirrorPage  /  _MindMirrorPageState  /  _loadCategories  /  _navigateToPlayer  /  _openSession | workout_model  /  mm_session_service  /  app_colors  /  mind_mirror_lottie_thumbnail  /  mind_mirror_player_page  /  mind_mirror_preview_page | homepage  /  mind_mirror_player_page
lib/features/mind_mirror/mind_mirror_player_page.dart | MindMirrorPlayerPage  /  _MindMirrorPlayerPageState  /  _extractDominantColor  /  _initPlayer  /  _resolveMediaSources  /  _configureAudioSession  /  _initializeVideo | api_endpoints  /  media_cache_manager  /  mm_session_service  /  mind_mirror_page  /  mmcompletescreen  /  tribe_rewards_coordinator | mind_mirror_page
lib/features/mind_mirror/mind_mirror_preview_page.dart | MindMirrorPreviewPage  /  _MindMirrorPreviewPageState  /  _Header  /  _PreviewImage  /  _EmptyState  /  _MediaSessionCard  /  _MediaSessionImage  /  _fetchSessionDetail  /  _fetchMediaList | workout_model  /  mm_session_service  /  app_colors  /  mind_mirror_lottie_thumbnail | mind_mirror_page
lib/features/mind_mirror/mmcompletescreen.dart | MindMirrorCompleteScreen  /  _MindMirrorCompleteScreenState | — | mind_mirror_player_page  /  zenbreathing

### myboard

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/myboard/presentation/screens/my_board_page.dart | MyBoardPage  /  _MyBoardPageState  /  DoubleWaveWidget  /  _DoubleWaveWidgetState  /  WaveClipper  /  MomentumGauge  /  _GaugePainter  /  _openPage  /  _openProtectedCommunityPage  /  _attachPhoto  /  _pickImageSource | bottomnavigation  /  authenticated_cached_image  /  app_providers  /  app_permission_service  /  auth_provider  /  community_slide_route  /  my_buddy_page  /  tribe_page  /  invite_friend_dialog | my_buddy_page
lib/features/myboard/presentation/widgets/premium_my_board_card.dart | PremiumMyBoardCard  /  _PremiumMyBoardCardState  /  _PremiumTheme  /  _BoardThemePreset  /  _PremiumPostData  /  _MemoryDraft  /  _ActiveBadgeMeta  /  _Badge  /  _BoardCharacterPainter  /  _PremiumWavePainter  /  _PremiumBoardFooterPainter  /  _HexagonClipper  /  WaveClipper  /  _WaveAvatarClipper  /  _FluidAvatarClipper  /  _MomentumGaugePainter  /  MascotPainter  /  _loadBoard  /  _hasAuthToken  /  _saveBoard  /  _allowBoardApiWrite  /  _cacheCurrentBoardState | board_model  /  authenticated_cached_image  /  board_api_orchestrator  /  api_service  /  app_permission_service  /  board_service | —

### notification

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/notification/notification.dart | NotificationPage  /  _NotificationPageState  /  _refreshNotifications  /  _refreshNotificationPermissionState  /  _requestNotificationPermission  /  _openChallengeFromNotification  /  _markAsRead | notification_model  /  notification_permission_service  /  notification_service  /  push_notification_service  /  discover_challenge_model  /  challenge_experience  /  ongoing_challenge_page  /  official_challenges_service  /  user_profile_page | homepage  /  notification_action_coordinator  /  push_notification_service

### nutrition

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/nutrition/presentation/screens/full_camera_screen.dart | FullCameraScreen  /  _FullCameraScreenState  /  _ModeChip  /  _ScannerOverlayPainter  /  _disposeCamera  /  _initCamera  /  _capturePhoto  /  _pickFromGallery  /  _processHealthCapture | bottomnavigation  /  nutrition_model  /  app_permission_service  /  camera_service  /  health_document_service  /  image_compression_service  /  nutrition_service  /  perf_logger  /  cody_screen  /  health_dashboard_screen  /  bottom_controls  /  camera_preview_widget  /  scanner_overlay  /  vital_log_sheet  /  nutrition_capture_result_screen  /  nutritionpage  /  search_meals_page  /  voice_logging_sheet  /  main | bottomnavigation  /  homepage  /  notification_action_coordinator  /  widget_navigation_coordinator  /  activity_action_strategy  /  challenge_day_check_in_page  /  local_meal_challenge_page  /  try_klik_reward_sheet  /  health_info_add_screen  /  klik_fitness_combined_screen  /  klik_insight_page  /  klik_vitals_health_combined_screen  /  nutritionpage  /  search_meals_page  /  tribe_rewards_screen
lib/features/nutrition/presentation/screens/meal_reminder_settings_page.dart | MealReminderSettingsPage  /  _MealReminderSettingsPageState  /  _loadState  /  _checkPermission  /  _toggleMaster  /  _setMode  /  _toggleBreakfast | meal_reminder_settings  /  nutrition_model  /  meal_reminder_service | settings_page
lib/features/nutrition/presentation/screens/nutritionpage.dart | NutritionApp  /  FoodItem  /  NutritionScannerScreen  /  _NutritionScannerScreenState  /  _backfillGoalsIfNeeded  /  _initializeCamera  /  _disposeCameraInternal  /  _configureCameraZoom  /  _handleScaleUpdate | bottomnavigation  /  nutrition_local_store  /  nutrition_model  /  user_profile_extended_model  /  app_permission_service  /  image_compression_service  /  nutrition_service  /  onboarding_service  /  perf_logger  /  user_alias_service  /  calorie_plan_calculator  /  full_camera_screen  /  search_meals_page  /  nutrition_goals_editor_sheet  /  nutrition_summary_card  /  main | homepage  /  widget_navigation_coordinator  /  cody_screen  /  klik_insight_page  /  full_camera_screen  /  voice_logging_sheet  /  health_tribe_club_page
lib/features/nutrition/presentation/screens/nutrition_capture_result_screen.dart | ScannedFoodDisplay  /  NutritionCaptureResultScreen  /  _NutritionCaptureResultScreenState  /  Function  /  _openVoiceLoggingMealCorrection  /  submitCorrection  /  performSearch  /  _handleAddToDiary | nutrition_model  /  nutrition_service  /  story_media_pipeline  /  challenge_task_config  /  challenge_model  /  challenges_provider  /  voice_logging_sheet  /  meal_share_sheet  /  tribe_rewards_coordinator | local_meal_challenge_page  /  full_camera_screen
lib/features/nutrition/presentation/screens/search_meals_page.dart | SearchMealsPage  /  _SearchMealsPageState  /  _TabsHeaderDelegate  /  _loadDynamicSuggestions  /  _loadRecentMeals  /  _showConfirmLogBottomSheet | nutrition_local_store  /  nutrition_model  /  nutrition_service  /  full_camera_screen | homepage  /  home_action_drawer  /  notification_action_coordinator  /  widget_navigation_coordinator  /  full_camera_screen  /  nutritionpage  /  nutritionpanel
lib/features/nutrition/presentation/screens/voice_logging_sheet.dart | VoiceLoggingSheet  /  _VoiceLoggingSheetState  /  _loadCachedChat  /  _openConversationHistory  /  _loadPastConversation  /  _initSpeech  /  _logMealCategory | nutrition_chat_local_store  /  nutrition_local_store  /  nutrition_model  /  app_permission_service  /  app_speech_service  /  image_compression_service  /  nutrition_service  /  perf_logger  /  health_dashboard_screen  /  nutritionpage | notification_action_coordinator  /  widget_navigation_coordinator  /  scanner_overlay  /  full_camera_screen  /  nutrition_capture_result_screen
lib/features/nutrition/presentation/widgets/meal_logged_reward_sheet.dart | MealLoggedRewardSheet  /  _MealLoggedRewardSheetState  /  show | app_colors  /  reward_coin_image  /  post_video_page  /  story_editor_page | —
lib/features/nutrition/presentation/widgets/meal_share_sheet.dart | MealShareSheet  /  _handleChallengeBoard  /  _handleCopyLink | challenge_task_config  /  challenges_provider  /  coins_earned_celebration_sheet  /  post_video_page  /  story_editor_page | nutrition_capture_result_screen
lib/features/nutrition/presentation/widgets/nutritionpanel.dart | NutritionPanel | nutrition_model  /  search_meals_page  /  nutrition_summary_card | homepage
lib/features/nutrition/presentation/widgets/nutrition_goals_editor_sheet.dart | NutritionGoalsEditorSheet  /  _NutritionGoalsEditorSheetState  /  Function  /  show  /  _save | nutrition_model  /  nutrition_service  /  calorie_plan_calculator | goals_management_page  /  goals_onboarding_page  /  nutritionpage
lib/features/nutrition/presentation/widgets/nutrition_summary_card.dart | NutritionSummaryCard  /  _NutritionSummaryCardState  /  _NutritionProgressBar  /  _NutritionMetricTile | nutrition_model  /  app_text_styles | nutritionpage  /  nutritionpanel

### offers

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/offers/providers/offer_provider.dart | OfferState  /  OfferNotifier  /  _init  /  loadOffer | offer_product_model  /  offer_repository | discover_page  /  offer_detail_page  /  wallet_recommended_rewards
lib/features/offers/data/models/offer_product_model.dart | OfferLinkedProduct  /  OfferQtyOption  /  OfferDetailSpec  /  OfferProduct | env | commerce_controller  /  commerce_provider  /  offer_repository  /  offer_detail_page  /  discover_offer_card  /  offer_provider  /  wallet_recommended_rewards
lib/features/offers/data/repositories/offer_repository.dart | OfferRepository  /  getCachedOffer  /  fetchActiveOffers  /  fetchActiveOffer | api_endpoints  /  dio_client  /  hive_service  /  offer_product_model | offer_provider
lib/features/offers/presentation/screens/offer_delivery_address_page.dart | OfferDeliveryAddressPage  /  _OfferDeliveryAddressPageState  /  Function  /  _fillFromLocation  /  _continue | current_location_service | —
lib/features/offers/presentation/screens/offer_detail_page.dart | OfferDetailPage  /  _OfferDetailPageState  /  _share | authenticated_cached_image  /  commerce_routes  /  commerce_ui  /  commerce_provider  /  offer_product_model  /  offer_provider  /  reward_coin_image | discover_page  /  wallet_recommended_rewards
lib/features/offers/presentation/widgets/discover_offer_card.dart | DiscoverOfferCard  /  DiscoverOfferCarousel  /  _DiscoverOfferCarouselState | authenticated_cached_image  /  offer_product_model | discover_page

### profile

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/profile/post_detail_page.dart | PostDetailPage  /  _PostDetailPageState  /  _SinglePostCard  /  _SinglePostCardState  /  _AdaptiveMediaContainer  /  _AdaptiveMediaContainerState  /  _MediaItemRenderer  /  _MediaItemRendererState  /  _resolveProfileMediaRequest  /  _resolveAspectRatio  /  _initAndPlayVideo | authenticated_cached_image  /  authenticated_media  /  app_providers  /  user_profile_page  /  story_post  /  post_video_page  /  comments_bottom_sheet  /  story_provider | profile_challenges_tab  /  profile_posts_tab
lib/features/profile/user_profile_page.dart | UserProfilePage  /  _UserProfilePageState  /  _SliverTabBarDelegate  /  Function  /  _loadUserPosts  /  _loadUserProfileDetails  /  _loadSuggestedPeople | home_action_drawer  /  api_endpoints  /  follow_model  /  tribe_model  /  app_providers  /  api_service  /  buddy_service  /  content_report_service  /  follow_service  /  followers_following_page  /  block_user_dialog  /  report_content_dialog  /  share_profile_sheet  /  profile_challenges_tab  /  profile_posts_tab  /  profile_victory_tab  /  profile_header_section  /  profile_suggested_people_section  /  story_post  /  user_stories_matrix_grid | homepage  /  deep_link_service  /  find_your_people_page  /  followers_following_page  /  post_detail_page  /  profile_suggested_people_section  /  stories_page  /  story_viewer_page  /  comments_bottom_sheet  /  story_card  /  notification
lib/features/profile/domain/membership_state.dart | MembershipRewardTask  /  ProfileMembershipState  /  MembershipStyle | — | discover_page  /  health_tribe_club_page  /  profile_page  /  membership_provider  /  profile_header_section  /  settings_page
lib/features/profile/models/daily_challenge_day_model.dart | DailyChallengeDay | — | profile_challenges_tab
lib/features/profile/providers/membership_provider.dart | MembershipNotifier  /  Function  /  loadSavedTier  /  markSilverInviteSeen  /  _saveSetupFlag | membership_state  /  tribe_rewards_provider  /  wallet_provider | health_tribe_club_page  /  profile_page  /  basic_membership_claim_sheet  /  settings_page
lib/features/profile/tabs/profile_challenges_tab.dart | ProfileChallengesTab  /  _ProfileChallengesTabState  /  _loadOngoingChallenge  /  _loadSeriesPrograms  /  _onDayTapped | bottomnavigation  /  buddy_model  /  app_providers  /  buddy_service  /  challenge_task_config  /  discover_challenge_model  /  challenge_model  /  challenge_day_check_in_page  /  challenge_experience  /  challenge_video_selection_page  /  challenge_shared_widgets  /  challenges_provider  /  discover_challenges_provider  /  challenge_mock_service  /  challenge_video_mock_service  /  daily_challenge_day_model  /  post_detail_page  /  user_mysterious_empty_state  /  series_program  /  series_detail_screen  /  series_service  /  series_program_card  /  story_post  /  create_story_page | profile_page  /  user_profile_page
lib/features/profile/tabs/profile_health_tab.dart | ProfileHealthTab | profile_score_card | profile_page
lib/features/profile/tabs/profile_posts_tab.dart | ProfilePostsTab  /  _ProfileGridImage  /  ProfilePostsEmptyState | authenticated_cached_image  /  app_providers  /  story_media_pipeline  /  post_detail_page  /  user_mysterious_empty_state  /  video_grid_thumbnail  /  story_post  /  create_story_page  /  story_drafts_page | profile_page  /  user_profile_page
lib/features/profile/tabs/profile_victory_tab.dart | ProfileVictoryTab | bottomnavigation  /  user_mysterious_empty_state | profile_page  /  user_profile_page
lib/features/profile/tabs/profile_videos_tab.dart | ProfileVideosTab  /  ProfileVideosEmptyState | profile_media_box  /  user_mysterious_empty_state  /  story_post  /  create_story_page  /  story_viewer_page | —
lib/features/profile/widgets/profile_header_section.dart | ProfileTopBar  /  ProfileQuickEditAvatar  /  _QuickEditPlusBadge  /  MembershipBadgeButton  /  SilverBadgeButton  /  ProfileAvatar  /  _ProfileAvatarState  /  _AvatarFallback  /  ProfileStatItem  /  ProfileStatsSection  /  ProfileActionButtons  /  _FindFriendsButton  /  _ProfileWalletButton  /  MembershipProfileHeader  /  BrushedGoldPainter  /  RewardTaskCard  /  _WavyCircleClipper  /  _openSettings  /  _openQuickAvatarEdit  /  _openProfileEdit  /  _openShareProfile  /  _refreshCounts | bottomnavigation  /  home_action_drawer  /  authenticated_cached_image  /  authenticated_media  /  app_providers  /  follow_service  /  followers_following_page  /  membership_state  /  profile_edit_page  /  share_profile_sheet  /  settings_page | profile_page  /  user_profile_page
lib/features/profile/widgets/profile_media_box.dart | ProfileMediaBox | authenticated_cached_image  /  video_grid_thumbnail  /  story_post | profile_videos_tab
lib/features/profile/widgets/profile_score_card.dart | ProfileScoreCard | app_colors | profile_health_tab
lib/features/profile/widgets/profile_suggested_people_section.dart | ProfileSuggestedPeopleSection  /  _SuggestedUserCard | follow_model  /  tribe_model  /  authenticated_cached_image  /  app_providers  /  find_your_people_page  /  user_profile_page | profile_page  /  user_profile_page
lib/features/profile/widgets/user_mysterious_empty_state.dart | UserMysteriousEmptyState | — | profile_challenges_tab  /  profile_posts_tab  /  profile_victory_tab  /  profile_videos_tab
lib/features/profile/widgets/video_grid_thumbnail.dart | VideoGridThumbnail  /  _VideoGridThumbnailState  /  _initThumbnail | authenticated_media | profile_posts_tab  /  profile_media_box
lib/features/profile/presentation/screens/editprofilepage.dart | EditProfilePage  /  _EditProfilePageState  /  _AvatarFallback  /  _EditField  /  _save  /  _openChangePassword  /  _showAvatarSourceSheet  /  _pickAvatar  /  _deleteAvatar | authenticated_cached_image  /  app_providers  /  app_permission_service  /  phone_number_formatter  /  change_password_otp_page | settings_page
lib/features/profile/presentation/screens/health_tribe_club_page.dart | HealthTribeClubPage  /  _HealthTribeClubPageState  /  _SectionRule  /  _RuleLine  /  _DarkPanel  /  _WheyChallengeCard  /  _ClubTierCard  /  _MetalFinish  /  _MetalPainter  /  _ClubArt  /  _showCoins  /  _handleClaim  /  _hasLoggedMeal  /  _checkTask  /  Function | app_providers  /  activity_steps_service  /  health_sync_service  /  nutrition_service  /  discover_challenge_model  /  challenge_experience  /  discover_challenges_provider  /  discover_page  /  nutritionpage  /  membership_state  /  profile_edit_page  /  silver_club_profile_screen  /  whey_reward_details_page  /  basic_membership_claim_sheet  /  membership_provider  /  wallet_balance  /  silver_club_rewards_provider  /  wallet_provider  /  wallet_activity_screen  /  club_wallet_card | discover_page  /  health_tribe_club_perks_page  /  profile_page
lib/features/profile/presentation/screens/health_tribe_club_perks_page.dart | HealthTribeClubPerksPage  /  _PremiumPerksCard  /  _PerksTierCard  /  _TierPill | health_tribe_club_page  /  whey_reward_details_page | profile_page  /  settings_page
lib/features/profile/presentation/screens/profile_avatar_preview_page.dart | CropRotateParams  /  ProfileAvatarPreviewPage  /  _ProfileAvatarPreviewPageState  /  _processImage  /  _done | — | profile_edit_page
lib/features/profile/presentation/screens/profile_edit_page.dart | ProfileEditPage  /  _ProfileEditPageState  /  _AvatarFallback  /  _showAvatarSourceSheet  /  _pickAvatar  /  _save | authenticated_cached_image  /  authenticated_media  /  app_providers  /  app_permission_service  /  profile_avatar_preview_page | health_tribe_club_page  /  profile_page  /  profile_header_section
lib/features/profile/presentation/screens/profile_page.dart | ProfilePage  /  _ProfilePageState  /  _loadFollowStats  /  _loadSuggestedPeople  /  _loadMindScore  /  _openBasicMembershipClaimDrawer  /  _handleBasicMembershipClaim | bottomnavigation  /  tribe_model  /  app_providers  /  buddy_service  /  follow_service  /  garden_stats_service  /  discover_challenge_model  /  challenge_experience  /  challenges_provider  /  discover_challenges_provider  /  challenge_mock_service  /  challenges_coordinator  /  membership_state  /  health_tribe_club_page  /  health_tribe_club_perks_page  /  profile_edit_page  /  basic_membership_claim_sheet  /  membership_provider  /  profile_challenges_tab  /  profile_health_tab  /  profile_posts_tab  /  profile_victory_tab  /  profile_header_section  /  profile_suggested_people_section  /  silver_club_rewards_provider  /  wallet_provider  /  story_post  /  user_stories_matrix_grid | bottomnavigation
lib/features/profile/presentation/screens/silver_club_profile_screen.dart | SilverClubProfileScreen  /  _SilverClubProfileScreenState  /  _Label  /  _Panel  /  _HeroCard  /  _BadgesCard  /  _Progress  /  _Medallion  /  _Challenge  /  _Benefits  /  _Benefit  /  _Perk  /  _NextTier  /  _SilverButton  /  Function | whey_reward_details_page  /  wallet_balance  /  silver_club_rewards_provider  /  wallet_provider  /  wallet_navigation  /  silver_coins_claim_dialog  /  silver_club_wallet_summary | health_tribe_club_page
lib/features/profile/presentation/screens/whey_reward_details_page.dart | ClubWheyReward  /  WheyRewardDetailsPage  /  _RewardArtwork  /  _RewardStep  /  ClubScreen  /  ClubPrimaryButton | — | health_tribe_club_page  /  health_tribe_club_perks_page  /  silver_club_profile_screen  /  basic_membership_claim_sheet
lib/features/profile/presentation/widgets/basic_membership_claim_sheet.dart | showBasicMembershipClaimSheet  /  claimBasicMembership | whey_reward_details_page  /  silver_activation_sheet  /  membership_provider  /  silver_club_rewards_provider  /  wallet_provider | health_tribe_club_page  /  profile_page
lib/features/profile/presentation/widgets/block_user_dialog.dart | BlockUserDialog  /  _BlockUserDialogState  /  show  /  _handleBlock | app_providers  /  moderation_refresh_provider  /  compliance_providers | members_tab  /  member_tile  /  user_profile_page  /  stories_page  /  comments_bottom_sheet
lib/features/profile/presentation/widgets/profile_mute_action.dart | ProfileMuteAction  /  _MuteAction  /  _MuteActionState  /  _load  /  _toggle | moderation_refresh_provider  /  compliance_providers  /  muted_users_provider | —
lib/features/profile/presentation/widgets/report_content_dialog.dart | ReportContentDialog  /  _ReportContentDialogState  /  show  /  _submitReport | app_providers  /  compliance_providers  /  content_report_service | members_tab  /  member_tile  /  user_profile_page  /  stories_page  /  comments_bottom_sheet
lib/features/profile/presentation/widgets/share_profile_sheet.dart | ShareProfileSheet  /  _ShareProfileSheetState | authenticated_cached_image  /  share_link_service | user_profile_page  /  profile_header_section
lib/features/profile/presentation/widgets/silver_activation_sheet.dart | SilverActivationSheet  /  _GiftCelebrationFrame  /  showSilverActivationSuccess | — | basic_membership_claim_sheet  /  settings_page

### programs

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/programs/screens/programs_list_screen.dart | ProgramsListScreen  /  _ProgramsListScreenState  /  _ProgramCard  /  _load | app_providers  /  program_service  /  app_theme  /  program_detail_screen  /  api_error_state  /  hub_gif_loader | explorepage1
lib/features/programs/screens/program_detail_screen.dart | _T  /  _OrbPainter  /  _AnimatedOrbs  /  _AnimatedOrbsState  /  ProgramDetailScreen  /  _ProgramDetailScreenState  /  _HeroStat  /  _PremiumPainCard  /  _PremiumWhyCard  /  _PremiumExpertChip  /  _GoldButton  /  _PremiumConsultationSheet  /  _PremiumConsultationSheetState  /  _load  /  _submit | app_providers  /  api_service  /  app_theme  /  faq_section_widget  /  phase_timeline_widget  /  pricing_section_widget | programs_list_screen
lib/features/programs/webviews/experthub.dart | WebViewexpert  /  _WebViewScreenState  /  _onWillPop | api_error_state | —
lib/features/programs/webviews/healthhub.dart | WebViewScreen  /  _WebViewScreenState  /  _onWillPop | api_error_state | —
lib/features/programs/webviews/learninghub.dart | WebViewlearning  /  _WebViewScreenState  /  _onWillPop | api_error_state | —
lib/features/programs/webviews/programhub.dart | WebViewprogram  /  _WebViewScreenState  /  _onWillPop | api_error_state | —
lib/features/programs/widgets/faq_section_widget.dart | FaqSectionWidget  /  _FaqTile  /  _FaqTileState | app_theme | program_detail_screen
lib/features/programs/widgets/phase_timeline_widget.dart | PhaseTimelineWidget | app_theme | program_detail_screen
lib/features/programs/widgets/pricing_section_widget.dart | PricingSectionWidget | app_theme | program_detail_screen

### rewards

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/rewards/club_dynamic_system.dart | — | club_dynamic_challenge  /  club_progress_controller  /  dynamic_club_profile_screen  /  universal_reward_claim_dialog | —
lib/features/rewards/models/club_dynamic_challenge.dart | UserClubTelemetry  /  DynamicClubChallenge  /  ClubLifecycleSnapshot | — | club_dynamic_system  /  club_progress_controller  /  dynamic_club_profile_screen  /  universal_reward_claim_dialog
lib/features/rewards/models/tribe_rewards_model.dart | PointTransaction  /  RewardAchievement  /  EligibleActivity  /  TribePointsSummary | — | challenge_mock_service  /  tribe_rewards_provider  /  tribe_rewards_screen  /  tribe_rewards_service
lib/features/rewards/models/wallet_balance.dart | WalletBalance  /  SilverClubMilestones | — | health_tribe_club_page  /  silver_club_profile_screen  /  wallet_conversion  /  wallet_provider  /  wallet_activity_screen  /  wallet_service  /  wallet_navigation  /  club_wallet_card  /  silver_club_wallet_summary  /  wallet_balance_hero
lib/features/rewards/models/wallet_conversion.dart | WalletConversionOptions  /  WalletConversionRequest  /  WalletConversionReceipt | wallet_balance | silver_conversion_screen  /  wallet_activity_screen  /  wallet_conversion_service  /  wallet_navigation  /  wallet_balance_hero  /  wallet_conversion_success_banner
lib/features/rewards/models/wallet_transaction.dart | WalletTransaction  /  WalletActivityPage | — | wallet_provider  /  wallet_activity_screen  /  wallet_service  /  wallet_activity_ledger
lib/features/rewards/providers/club_progress_controller.dart | ClubProgressController  /  claimChallenge  /  Function | club_dynamic_challenge | club_dynamic_system  /  dynamic_club_profile_screen
lib/features/rewards/providers/silver_club_rewards_provider.dart | SilverClubRewardsState  /  SilverClubRewards  /  Function  /  sync  /  _sync | api_client  /  wallet_provider | health_tribe_club_page  /  profile_page  /  silver_club_profile_screen  /  basic_membership_claim_sheet  /  silver_club_wallet_summary
lib/features/rewards/providers/tribe_rewards_provider.dart | PointAwardEvent  /  TribeRewardsState  /  TribeRewardsNotifier  /  loadSummary  /  recordActivityCompletion  /  claimReward | tribe_rewards_model  /  tribe_rewards_service | membership_provider  /  tribe_rewards_screen  /  tribe_rewards_coordinator  /  tribe_points_header_widget
lib/features/rewards/providers/wallet_provider.dart | — | api_client  /  auth_controller  /  auth_state  /  wallet_balance  /  wallet_transaction  /  wallet_service | challenge_experience  /  challenge_hub_page  /  local_meal_challenge_page  /  run_challenge_page  /  run_tracking_page  /  discover_page  /  health_tribe_club_page  /  profile_page  /  silver_club_profile_screen  /  basic_membership_claim_sheet  /  membership_provider  /  silver_club_rewards_provider  /  silver_conversion_screen  /  wallet_activity_screen  /  wallet_conversion_service  /  wallet_navigation  /  club_wallet_card  /  silver_club_wallet_summary  /  wallet_recommended_rewards
lib/features/rewards/screens/coin_collection_animation.dart | _CollectionResult  /  _CoinCollectionScreen  /  _CoinCollectionScreenState  /  _CoinSpiral  /  Function  /  _collect | — | —
lib/features/rewards/screens/dynamic_club_profile_screen.dart | DynamicClubProfileScreen  /  _DynamicClubProfileScreenState  /  Function  /  _openClaimModalForChallenge | club_dynamic_challenge  /  club_progress_controller  /  universal_reward_claim_dialog | club_dynamic_system
lib/features/rewards/screens/silver_conversion_screen.dart | SilverConversionScreen  /  _SilverConversionScreenState  /  _restore  /  _confirm | api_client  /  wallet_conversion  /  wallet_provider  /  wallet_conversion_service  /  club_wallet_ui  /  reward_coin_image  /  silver_conversion_dial  /  silver_conversion_swipe_confirm | wallet_navigation
lib/features/rewards/screens/tribe_rewards_screen.dart | _RedeemedVoucher  /  TribeRewardsScreen  /  _TribeRewardsScreenState  /  _LiveChallengeTimerDialog  /  _LiveChallengeTimerDialogState  /  _handleRefresh  /  _completeCoinJam  /  _completeInstantChallenge  /  _syncChallengeCompletion  /  _startLiveChallenge | discover_challenge_model  /  challenge_model  /  challenge_experience  /  discover_challenge_card  /  try_klik_reward_sheet  /  challenges_provider  /  discover_challenges_provider  /  full_camera_screen  /  tribe_rewards_model  /  tribe_rewards_provider  /  reward_coin_image | challenge_history_summary_page  /  tribe_points_header_widget
lib/features/rewards/screens/wallet_activity_screen.dart | WalletActivityScreen  /  _WalletPage  /  _WalletPageState  /  _openConversion | wallet_balance  /  wallet_conversion  /  wallet_transaction  /  wallet_provider  /  wallet_navigation  /  club_wallet_ui  /  wallet_activity_ledger  /  wallet_balance_hero  /  wallet_conversion_success_banner  /  wallet_recommended_rewards | health_tribe_club_page  /  wallet_navigation
lib/features/rewards/services/tribe_rewards_coordinator.dart | TribeRewardsCoordinator  /  claimReward | tribe_rewards_provider  /  tribe_rewards_service | ongoing_challenge_page  /  challenges_coordinator  /  mind_mirror_player_page  /  nutrition_capture_result_screen  /  series_detail_screen  /  transformpage  /  victoryscreen
lib/features/rewards/services/tribe_rewards_service.dart | TribeRewardsService  /  getSummary  /  _fetchFromServer  /  claimActivityReward  /  generateIdempotencyKey  /  _safeGetBox | api_endpoints  /  dio_client  /  hive_service  /  token_vault  /  tribe_rewards_model | auth_controller  /  tribe_rewards_provider  /  tribe_rewards_coordinator
lib/features/rewards/services/wallet_conversion_service.dart | WalletConversionService  /  options  /  preview  /  pending  /  convert | api_client  /  request_id  /  wallet_conversion  /  wallet_provider | silver_conversion_screen
lib/features/rewards/services/wallet_service.dart | WalletService  /  getBalance  /  getActivity  /  getSilverClubMilestones | api_client  /  wallet_balance  /  wallet_transaction | wallet_provider
lib/features/rewards/utils/wallet_navigation.dart | openSilverConversionFlow | wallet_balance  /  wallet_conversion  /  wallet_provider  /  silver_conversion_screen  /  wallet_activity_screen | silver_club_profile_screen  /  wallet_activity_screen  /  silver_club_wallet_summary
lib/features/rewards/widgets/club_wallet_ui.dart | ClubWalletFrame  /  ClubWalletPanel  /  ClubWalletLabel  /  ClubMetalButton | — | silver_conversion_screen  /  wallet_activity_screen  /  silver_coins_claim_dialog  /  silver_club_wallet_summary  /  silver_conversion_dial  /  silver_conversion_swipe_confirm  /  wallet_activity_ledger  /  wallet_balance_hero  /  wallet_conversion_success_banner  /  wallet_recommended_rewards
lib/features/rewards/widgets/coins_earned_celebration_sheet.dart | CoinsEarnedCelebrationSheet | — | meal_share_sheet  /  challenge_details_drawer
lib/features/rewards/widgets/reward_coin_image.dart | RewardCoinImage | — | challenge_shared_widgets  /  try_klik_reward_sheet  /  cart_screen  /  order_screens  /  product_screen  /  discover_page  /  meal_logged_reward_sheet  /  offer_detail_page  /  silver_conversion_screen  /  tribe_rewards_screen  /  silver_coins_claim_dialog  /  club_wallet_card  /  silver_club_wallet_summary  /  wallet_balance_hero
lib/features/rewards/widgets/silver_coins_claim_dialog.dart | SilverCoinsClaimDialog  /  _SilverCoinsClaimDialogState  /  showSilverCoinsClaimPopup  /  _handleClaim | club_wallet_ui  /  reward_coin_image | silver_club_profile_screen  /  silver_club_wallet_summary
lib/features/rewards/widgets/tribe_points_header_widget.dart | TribePointsHeaderWidget  /  _TribePointsHeaderWidgetState | app_colors  /  tribe_rewards_provider  /  tribe_rewards_screen | homepage
lib/features/rewards/widgets/universal_reward_claim_dialog.dart | UniversalRewardClaimDialog  /  _UniversalRewardClaimDialogState  /  Function  /  _submit | club_dynamic_challenge | club_dynamic_system  /  dynamic_club_profile_screen
lib/features/rewards/widgets/wallet/club_wallet_card.dart | ClubWalletCard  /  _WalletBalanceRow | wallet_balance  /  wallet_provider  /  reward_coin_image | health_tribe_club_page
lib/features/rewards/widgets/wallet/silver_club_wallet_summary.dart | SilverClubWalletSummary  /  _CoinRow | wallet_balance  /  silver_club_rewards_provider  /  wallet_provider  /  wallet_navigation  /  club_wallet_ui  /  reward_coin_image  /  silver_coins_claim_dialog | silver_club_profile_screen
lib/features/rewards/widgets/wallet/silver_conversion_dial.dart | SilverConversionDial  /  _DialPainter | club_wallet_ui | silver_conversion_screen
lib/features/rewards/widgets/wallet/silver_conversion_swipe_confirm.dart | SilverConversionSwipeConfirm  /  _SilverConversionSwipeConfirmState  /  _SwipeThumb | club_wallet_ui | silver_conversion_screen
lib/features/rewards/widgets/wallet/wallet_activity_ledger.dart | WalletActivityLedger  /  _ActivityTile | wallet_transaction  /  club_wallet_ui | wallet_activity_screen
lib/features/rewards/widgets/wallet/wallet_balance_hero.dart | WalletBalanceHero | wallet_balance  /  wallet_conversion  /  club_wallet_ui  /  reward_coin_image | wallet_activity_screen
lib/features/rewards/widgets/wallet/wallet_conversion_success_banner.dart | WalletConversionSuccessBanner | wallet_conversion  /  club_wallet_ui | wallet_activity_screen
lib/features/rewards/widgets/wallet/wallet_recommended_rewards.dart | WalletRecommendedRewards  /  _RewardRow  /  _openOffer | offer_product_model  /  offer_detail_page  /  offer_provider  /  wallet_provider  /  club_wallet_ui | wallet_activity_screen

### series

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/series/models/series_program.dart | SeriesActivity  /  SeriesDay  /  SeriesWeek  /  SeriesEnrollment  /  SeriesProgram | — | challenges_page  /  challenge_mock_service  /  discover_page  /  profile_challenges_tab  /  series_detail_screen  /  series_service  /  series_program_card
lib/features/series/screens/series_detail_screen.dart | SeriesDetailScreen  /  _SeriesDetailScreenState  /  _loadDetail  /  _handleStartDay | workout_model  /  tribe_rewards_coordinator  /  series_program  /  series_service  /  transformpage  /  horizontal_filter_bar | profile_challenges_tab  /  series_program_card
lib/features/series/services/series_service.dart | SeriesService  /  getActivePrograms  /  _fetchAndCacheActivePrograms  /  getProgramDetail  /  _fetchAndCacheProgramDetail  /  enrollInProgram | api_service  /  hive_service  /  series_program | auth_controller  /  challenges_page  /  discover_page  /  profile_challenges_tab  /  series_detail_screen
lib/features/series/widgets/series_program_card.dart | SeriesProgramCard | series_program  /  series_detail_screen  /  app_mascot_image | challenges_page  /  discover_page  /  profile_challenges_tab

### settings

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/settings/account/account_management_page.dart | AccountManagementPage  /  _AccountManagementPageState  /  _fetchAccountStatus  /  _cancelDeletion  /  _executeDeactivation | api_client  /  app_providers  /  api_service  /  account_lifecycle_service  /  phone_login_page  /  blocked_accounts_page  /  delete_account_page  /  muted_accounts_page  /  privacy_settings_page | settings_page
lib/features/settings/account/blocked_accounts_page.dart | BlockedAccountsPage  /  _BlockedAccountsContent  /  _BlockedAccountsPageState  /  _loadBlockedUsers  /  _confirmUnblock | moderation_refresh_provider  /  compliance_providers  /  user_block_service | account_management_page  /  settings_page
lib/features/settings/account/delete_account_page.dart | DeleteAccountPage  /  _DeleteAccountPageState  /  _requestDeleteOtp  /  _confirmAccountDeletion | api_client  /  app_providers  /  account_lifecycle_service  /  phone_login_page | account_management_page
lib/features/settings/account/muted_accounts_page.dart | MutedAccountsPage  /  _MutedAccountsContent  /  _MutedAccountsPageState  /  _reload  /  _unmute | moderation_refresh_provider  /  compliance_providers  /  muted_users_provider  /  api_user_mute_service | account_management_page
lib/features/settings/account/privacy_settings_page.dart | PrivacySettingsPage  /  _PrivacySettingsPageState  /  _loadLocalSettings  /  _updateSetting | api_endpoints  /  api_client  /  app_providers  /  api_service | account_management_page
lib/features/settings/presentation/screens/community_guidelines_page.dart | CommunityGuidelinesPage | — | phone_login_page  /  signup_page  /  terms_acceptance_page  /  settings_page
lib/features/settings/presentation/screens/contact_support_page.dart | ContactSupportPage  /  _ContactSupportPageState  /  _launchUrl | — | settings_page
lib/features/settings/presentation/screens/issue_reporting_page.dart | IssueReportingPage  /  _IssueReportingPageState  /  _SectionCard  /  _StatusFilterChip  /  _ReportCard  /  _MetaPill  /  _StatusBadge  /  _ReportDetailSheet  /  _loadReports  /  _submit  /  _addScreenshot  /  _openReport  /  _deleteReport | bug_report_model  /  app_permission_service  /  bug_report_service  /  api_error_state | settings_page  /  api_error_state
lib/features/settings/presentation/screens/language_page.dart | LanguageInfo  /  LanguagePage  /  _LanguagePageState  /  _loadSelectedLanguage  /  _selectLanguage | — | settings_page
lib/features/settings/presentation/screens/privacy_policy_page.dart | PrivacyPolicyPage  /  _PrivacyPolicyPageState  /  _launchEmail | — | phone_login_page  /  signup_page  /  terms_acceptance_page  /  settings_page
lib/features/settings/presentation/screens/settings_page.dart | SettingsPage  /  _SettingsPageState  /  _loadSelectedLanguage  /  _loadBiometricState  /  _toggleBiometric  /  _logout  /  _openEditProfile | app_providers  /  token_vault  /  biometric_service  /  phone_login_page  /  commerce_routes  /  goals_management_page  /  meal_reminder_settings_page  /  membership_state  /  editprofilepage  /  health_tribe_club_perks_page  /  silver_activation_sheet  /  membership_provider  /  account_management_page  /  blocked_accounts_page  /  community_guidelines_page  /  contact_support_page  /  issue_reporting_page  /  language_page  /  privacy_policy_page  /  terms_conditions_page | profile_header_section
lib/features/settings/presentation/screens/task_reminder.dart | taskreminder | — | —
lib/features/settings/presentation/screens/terms_conditions_page.dart | TermsConditionsPage  /  _TermsConditionsPageState  /  _launchEmail | — | phone_login_page  /  signup_page  /  terms_acceptance_page  /  settings_page
lib/features/settings/presentation/widgets/subscription.dart | SubscribeBanner | — | —

### shared

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/shared/widgets/api_error_state.dart | ApiErrorState  /  _ApiErrorStateState  /  _ApiErrorLayout  /  _ErrorPageImage  /  _openBugReport  /  _decodeDotLottie | bug_report_model  /  error_page_content  /  error_page_service  /  app_theme  /  issue_reporting_page | challenge_finished_page  /  challenge_template_detail_page  /  challenges_page  /  ongoing_challenge_page  /  invite_members_screen  /  members_tab  /  community_step5  /  my_buddy_page  /  my_tribe_list_page  /  tribe_page  /  tribepreviewsheet  /  tribes_list_page  /  snapshot  /  expert_detail_screen  /  experts_screen  /  master_hub_screen  /  masterclass_detail_screen  /  module_player_screen  /  programs_list_screen  /  experthub  /  healthhub  /  learninghub  /  programhub  /  issue_reporting_page  /  transformation_exercises_page  /  transformation_overview_page  /  transformation_page  /  transformation_workout_detail_page  /  transformpage  /  trigger_thought_picker_page
lib/shared/widgets/app_mascot_image.dart | AppMascotImage | — | challenges_page  /  series_program_card
lib/shared/widgets/horizontal_filter_bar.dart | HorizontalFilterBar | — | challenges_page  /  series_detail_screen
lib/shared/widgets/hub_gif_loader.dart | HubGifLoader | — | experts_screen  /  health_dashboard_screen  /  master_hub_screen  /  programs_list_screen
lib/shared/widgets/invite_friend_dialog.dart | InviteFriendDialog  /  show  /  _copyLink | — | homepage  /  community_detail_page  /  tribepreviewsheet  /  tribes_list_page  /  my_board_page
lib/shared/widgets/ios_bottom_nav.dart | IosBottomNav  /  _NavItem | app_theme | —
lib/shared/widgets/media_widget.dart | MediaWidget  /  _MediaWidgetState | — | —
lib/shared/widgets/metric_summary_cell.dart | MetricItem  /  MetricSummaryRow | — | challenge_finished_page
lib/shared/widgets/sectionlabel.dart | SectionLabel | app_colors  /  app_text_styles | homepage
lib/shared/widgets/status_dot.dart | StatusDot  /  _StatusDotState | — | —

### splash_screen.dart

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/splash_screen.dart | SplashScreen  /  _SplashScreenState  /  _BrandIdentity  /  CircularRevealClipper | — | auth_switch_gate  /  main

### stories

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/stories/providers/story_provider.dart | StoryProvider  /  Function | compliance_providers  /  user_block_service  /  hive_service  /  story_content_validator  /  story_media_pipeline  /  story_service  /  story_draft_model  /  story_post | app_providers  /  post_detail_page  /  stories_page
lib/features/stories/domain/models/story_draft_model.dart | StoryDraft | story_content_validator | post_video_page  /  story_drafts_page  /  story_posting_progress_screen  /  story_provider
lib/features/stories/domain/models/story_post.dart | StoryComment  /  StoryPost | api_endpoints | deep_link_service  /  story_service  /  challenge_video_review_page  /  discovery_models  /  trending_highlight_ranker  /  discover_page  /  discovery_provider  /  post_detail_page  /  profile_page  /  profile_challenges_tab  /  profile_posts_tab  /  profile_videos_tab  /  user_profile_page  /  profile_media_box  /  stories_page  /  story_drafts_page  /  story_viewer_page  /  comments_bottom_sheet  /  story_card  /  user_stories_matrix_grid  /  story_provider
lib/features/stories/presentation/screens/create_story_page.dart | CreateStoryPage  /  _CreateStoryPageState  /  _initCamerasAndController  /  _initCameraController  /  _disposeCameraController  /  _toggleFlash  /  _flipCamera | app_providers  /  camera_service  /  app_theme  /  story_drafts_page  /  story_editor_page | homepage  /  home_action_drawer  /  widget_navigation_coordinator  /  activity_action_strategy  /  challenge_day_check_in_page  /  challenge_hub_page  /  ongoing_challenge_page  /  profile_challenges_tab  /  profile_posts_tab  /  profile_videos_tab  /  stories_page  /  story_drafts_page
lib/features/stories/presentation/screens/post_video_page.dart | PostVideoPage  /  _JoinedChallengeOption  /  _PostVideoPageState  /  _saveDraft | authenticated_cached_image  /  app_providers  /  story_content_validator  /  story_media_pipeline  /  challenges_provider  /  discover_challenges_provider  /  challenge_mock_service  /  story_draft_model  /  story_editor_page  /  story_posting_progress_screen | local_meal_challenge_page  /  meal_logged_reward_sheet  /  meal_share_sheet  /  post_detail_page  /  stories_page  /  story_drafts_page  /  story_editor_page
lib/features/stories/presentation/screens/stories_page.dart | StoriesPage  /  _StoriesPageState  /  _ReelsPageItem  /  _ReelsPageItemState  /  _StoryMediaItem  /  _StoryMediaItemState  /  _prefetchNextStoryVideo  /  _showPostOptions  /  _openComments  /  _initVideo | authenticated_cached_image  /  authenticated_media  /  app_providers  /  content_report_service  /  media_cache_manager  /  token_vault  /  app_theme  /  followers_following_page  /  block_user_dialog  /  report_content_dialog  /  user_profile_page  /  story_post  /  create_story_page  /  post_video_page  /  challenge_details_drawer  /  comments_bottom_sheet  /  story_provider  /  main | bottomnavigation  /  challenge_video_success_page
lib/features/stories/presentation/screens/story_drafts_page.dart | StoryDraftsPage  /  _StoryDraftsPageState  /  _openDraft  /  _restoreEditableOverlays | app_providers  /  story_media_pipeline  /  app_theme  /  story_draft_model  /  story_post  /  create_story_page  /  post_video_page | profile_posts_tab  /  create_story_page
lib/features/stories/presentation/screens/story_editor_page.dart | StoryEditorPage  /  _StoryEditorPageState  /  _RuleOfThirdsGridPainter  /  _initVideo  /  _addMoreMedia  /  _openTextEditor  /  _trimVideo | story_content_validator  /  story_media_pipeline  /  post_video_page  /  story_video_trim_page  /  story_text_editor_modal | challenge_day_check_in_page  /  meal_logged_reward_sheet  /  meal_share_sheet  /  create_story_page  /  post_video_page
lib/features/stories/presentation/screens/story_posting_progress_screen.dart | StoryPostingProgressScreen  /  _StoryPostingProgressScreenState  /  _startPostingLifecycle | app_providers  /  story_content_validator  /  story_media_pipeline  /  story_service  /  story_draft_model | post_video_page
lib/features/stories/presentation/screens/story_video_trim_page.dart | StoryVideoTrimPage  /  _StoryVideoTrimPageState  /  _load  /  _apply | — | story_editor_page
lib/features/stories/presentation/screens/story_viewer_page.dart | StoryViewerPage  /  _StoryViewerPageState  /  _StoryViewerVideoPlayer  /  _StoryViewerVideoPlayerState  /  _initializeVideo | authenticated_cached_image  /  authenticated_media  /  app_providers  /  media_cache_manager  /  user_profile_page  /  story_post  /  comments_bottom_sheet | deep_link_service  /  discover_page  /  profile_videos_tab  /  story_card  /  user_stories_matrix_grid
lib/features/stories/presentation/widgets/challenge_details_drawer.dart | ChallengeDetailsDrawer  /  _ChallengeDetailsDrawerState  /  _TribeHornsPainter  /  show  /  _handleJoinChallenge | buddy_model  /  app_colors  /  challenge_model  /  challenge_experience  /  ongoing_challenge_page  /  challenges_provider  /  discover_challenges_provider  /  discover_page  /  coins_earned_celebration_sheet | stories_page
lib/features/stories/presentation/widgets/comments_bottom_sheet.dart | CommentsBottomSheet  /  _CommentsBottomSheetState  /  _toggleCommentLike | authenticated_cached_image  /  app_providers  /  content_report_service  /  block_user_dialog  /  report_content_dialog  /  user_profile_page  /  story_post | post_detail_page  /  stories_page  /  story_viewer_page  /  story_card
lib/features/stories/presentation/widgets/story_card.dart | StoryCard  /  _StoryCardState | authenticated_cached_image  /  app_providers  /  share_link_service  /  app_theme  /  user_profile_page  /  story_post  /  story_viewer_page  /  comments_bottom_sheet | discover_page
lib/features/stories/presentation/widgets/story_text_editor_modal.dart | StoryTextOverlayData  /  StoryTextEditorModal  /  _StoryTextEditorModalState | — | story_editor_page
lib/features/stories/presentation/widgets/user_stories_matrix_grid.dart | UserStoriesMatrixGrid | authenticated_cached_image  /  app_providers  /  story_service  /  story_post  /  story_viewer_page | profile_page  /  user_profile_page

### transformation

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/transformation/finishpage.dart | WorkoutFinishPage | share_link_service  /  transformation_page | —
lib/features/transformation/get_expert_coming_soon_page.dart | GetExpertComingSoonPage | app_colors | transformation_page
lib/features/transformation/transcompletepage.dart | TransformationCompletePage  /  _TransformationCompletePageState | transformation_page | transformation_overview_page  /  transformpage
lib/features/transformation/transformation_exercises_page.dart | TransformationExercisesPage  /  _TransformationExercisesPageState  /  _ExerciseListCard  /  _ExerciseThumbnail  /  _TransformationExercisesErrorState  /  _ExerciseMlPanelPage  /  _loadExercises  /  _decodeDotLottie  /  Function | workout_model  /  transformation_service  /  app_colors  /  exercise_ml_panel  /  transformpage  /  api_error_state | transformation_page
lib/features/transformation/transformation_guide_screen.dart | TransformationGuideScreen  /  _TransformationGuideScreenState | — | —
lib/features/transformation/transformation_overview_page.dart | TransformationOverviewPage  /  _TransformationOverviewPageState  /  _TimelineDayCard  /  _DayMetric  /  _CompletedDayStatus  /  _HeroArtwork  /  _TransformationErrorState  /  _loadCompletedDayIds  /  _refreshCompletedDaysAndSelectNext  /  _loadPlan  /  _openRestDayCompletion  /  _markDayCompleted | workout_model  /  transformation_service  /  transcompletepage  /  transformpage  /  api_error_state | transformation_page
lib/features/transformation/transformation_page.dart | TransformationPage  /  _TransformationPageState  /  _MovementPalette  /  _TransformationArtwork  /  _TransformationErrorState  /  _loadPage  /  _loadWorkouts  /  _toggleFavorite  /  _hasAuthToken  /  _decodeDotLottie | bottomnavigation  /  workout_model  /  api_service  /  transformation_service  /  app_colors  /  create_plan_page  /  get_expert_coming_soon_page  /  transformation_exercises_page  /  transformation_overview_page  /  resumecard  /  api_error_state | homepage  /  plan_created_success_page  /  finishpage  /  transcompletepage
lib/features/transformation/transformation_workout_detail_page.dart | TransformationWorkoutDetailPage  /  _TransformationWorkoutDetailPageState  /  _HeroArtwork  /  _ExerciseFocusCard  /  _EmptyExerciseCard  /  _TransformationErrorState  /  _loadPlan  /  Function | workout_model  /  transformation_service  /  transformpage  /  api_error_state | —
lib/features/transformation/transformpage.dart | _TransformSessionCache  /  TransformPage  /  _TransformPageState  /  _ExerciseFocusCard  /  _ExerciseThumbnail  /  _EmptyExerciseCard  /  _NetworkSvgImage  /  ExerciseDetailPage  /  _ExerciseDetailSheet  /  _ExerciseDetailSheetState  /  _TransformationErrorState  /  _readTransformSessionCache  /  _saveTransformSessionCache  /  _clearTransformSessionCache  /  _loadPlan  /  _initializeWorkoutSession | workout_model  /  workout_session_model  /  api_service  /  dashboard_service  /  transformation_service  /  workout_session_service  /  tribe_rewards_coordinator  /  exercise_ml_panel  /  transcompletepage  /  api_error_state | challenges_page  /  series_detail_screen  /  transformation_exercises_page  /  transformation_overview_page  /  transformation_workout_detail_page  /  resumecard
lib/features/transformation/create_plan/create_plan_page.dart | CreatePlanPage  /  _CreatePlanPageState  /  DashedBorderPainter  /  _pickPosterImage | workout_model  /  app_permission_service  /  app_colors  /  exercise_picker_sheet  /  plan_overview_page | transformation_page
lib/features/transformation/create_plan/exercise_picker_sheet.dart | ExercisePickerSheet  /  _ExercisePickerSheetState | workout_model  /  app_colors | create_plan_page
lib/features/transformation/create_plan/plan_created_success_page.dart | PlanCreatedSuccessPage | workout_model  /  app_colors  /  transformation_page | plan_overview_page
lib/features/transformation/create_plan/plan_overview_page.dart | PlanOverviewPage  /  _PlanOverviewPageState | workout_model  /  transformation_service  /  app_colors  /  plan_created_success_page | create_plan_page
lib/features/transformation/ml_training/angle_math.dart | — | — | exercise_models
lib/features/transformation/ml_training/exercise_ml_panel.dart | ExerciseMlPanel  /  _ExerciseMlPanelState  /  _PermissionPlaceholder  /  _StatusPlaceholder  /  _Badge  /  _ResultCard  /  _start  /  _processImage  /  _disposeCamera  /  Function | workout_model  /  exercise_models  /  pose_painter  /  pose_service | transformation_exercises_page  /  transformpage
lib/features/transformation/ml_training/exercise_models.dart | MlExerciseResult  /  MlExerciseEvaluator  /  SquatEvaluator  /  PushUpEvaluator  /  LungeEvaluator  /  PlankEvaluator  /  GenericFullBodyEvaluator | angle_math  /  landmark_smoother | exercise_ml_panel
lib/features/transformation/ml_training/landmark_smoother.dart | SmoothedLandmark  /  LandmarkSmoother | — | exercise_models
lib/features/transformation/ml_training/pose_painter.dart | MlPosePainter | — | exercise_ml_panel
lib/features/transformation/ml_training/pose_service.dart | MlPoseService  /  detectPose  /  dispose | — | exercise_ml_panel

### wellness

File | Classes / async sample | Imports in lib | Imported by
--- | --- | --- | ---
lib/features/wellness/games/gaminghub.dart | Gaminghub  /  _ExplorePage2State  /  CustomCard | bottomnavigation  /  app_colors  /  app_text_styles  /  breathinggame1  /  firefly_breathing_game | —
lib/features/wellness/lettertoself/letter_to_self_screen.dart | LetterToSelfScreen  /  _LetterToSelfScreenState  /  _loadExistingLetters  /  _saveLetter  /  _migrateLegacyFileLetters  /  _openSavedLetter | — | —
lib/features/wellness/reset/avatarscreen.dart | AvatarSelectScreen  /  _AvatarSelectScreenState | app_colors  /  buildavatar | page3
lib/features/wellness/reset/breakloop.dart | BreakloopPage  /  _BreakloopPageState  /  _BreakloopOptionCard | thoughts_service  /  app_colors  /  EmotionPage  /  reset_page_route  /  workspace_reset_steps_screen | breakloopscreen  /  victoryscreen
lib/features/wellness/reset/breakloopscreen.dart | Breakloopscreen  /  _BreakloopscreenState  /  _ResetActionCard | thoughts_service  /  app_colors  /  breakloop  /  coming_soon_page  /  reset_page_route  /  groundingscreen  /  zenbreathing | homepage  /  victoryscreen
lib/features/wellness/reset/breaktheloopscreen.dart | BreakTheLoopApp  /  AppState  /  ThoughtBattleCopy  /  MainNavigator  /  _MainNavigatorState  /  L0LandingScreen  /  _BreakLoopHeaderBadge  /  _BreakLoopBurnItCard  /  GateScreen  /  _GateScreenState  /  TunerScreen  /  _TunerScreenState  /  DialWidget  /  _DialWidgetState  /  L1EmotionScreen  /  _L1EmotionScreenState  /  L2ThoughtScreen  /  _L2ThoughtScreenState  /  _ThoughtOption  /  BreatheScreen  /  _BreatheScreenState  /  BattleHubFlowScreen  /  _BattleHubFlowScreenState  /  BattleHubScreen  /  BattleArenaScreen  /  _BattleArenaScreenState  /  WavePainter  /  DialTicksPainter  /  DeskBackgroundPainter  /  GateIconPainter  /  CustomSword  /  _SwordPainter  /  GhostClipperTop  /  GhostClipperMiddle  /  GhostClipperBottom  /  _playShortDeviceVibration  /  _completeSessionAndNavigateToVictory  /  _playTuneStateEntryFeedback  /  _loadThoughts  /  _loadDefeatedGhosts | thought_model  /  garden_stats_service  /  thoughts_service  /  firefly_breathing_game  /  EmotionPage  /  burnitscreen  /  coming_soon_page  /  focusswitchpage  /  reset_page_route  /  tune_state_screen  /  victoryscreen  /  loopbrokencard  /  reset_step_progress_header | trigger_thought_picker_page  /  page2  /  victoryscreen  /  zenbreathing
lib/features/wellness/reset/buildavatar.dart | buildavatar  /  _buildavatarState  /  _TabItem  /  _OutfitCard | app_colors  /  mapsurrounding | avatarscreen
lib/features/wellness/reset/burnitscreen.dart | EmotionTheme  /  EmotionChar  /  JournalEntry  /  MindfulnessExercise  /  _Particle  /  ScreenBurnPit  /  _ScreenBurnPitState  /  SvgShape  /  SplashScreenOverlay  /  _SplashScreenOverlayState  /  _initSpeech | app_permission_service  /  app_speech_service | breaktheloopscreen  /  zenbreathing
lib/features/wellness/reset/coming_soon_page.dart | ComingSoonPage | app_colors | breakloopscreen  /  breaktheloopscreen  /  page2
lib/features/wellness/reset/EmotionPage.dart | EmotionPage  /  _EmotionPageState  /  EmotionItem  /  EmotionCard  /  _EmotionImage  /  _loadDynamicEmotions | asset_codes  /  thought_model  /  thoughts_service  /  app_colors  /  app_text_styles  /  trigger_thought_picker_page  /  reset_page_route  /  reset_step_progress_header | breakloop  /  breaktheloopscreen  /  mapsurrounding  /  victoryscreen  /  workspace_reset_steps_screen
lib/features/wellness/reset/Fightdevilpage.dart | FightDevilPage  /  DevilCard | app_colors | —
lib/features/wellness/reset/focusswitchpage.dart | NpcType  /  GridPlot  /  CharState  /  MsgData  /  DialogData  /  ScriptStep  /  ScenarioData  /  AssetPainter  /  AssetWidget  /  IsoGrid  /  ToolBtn  /  CinematicPlayer  /  _CinematicPlayerState  /  ChatCard  /  _ChatCardState  /  ResetApp  /  AppShell  /  _AppShellState  /  callAI  /  Function  /  _send  /  _dialogSend | — | breaktheloopscreen  /  page2
lib/features/wellness/reset/FrequencyPage.dart | EmotionData  /  FrequencyPage  /  _FrequencyPageState  /  RotaryDial  /  _RotaryDialState  /  DialTicksPainter  /  WaveformPainter  /  DotGridPainter  /  StartupScreen  /  TourTooltip | — | —
lib/features/wellness/reset/mapsurrounding.dart | mapsurrounding  /  _BreakTheLoopPageState  /  EnvironmentResultDialog | app_colors  /  EmotionPage | buildavatar
lib/features/wellness/reset/map_inner_state_screen.dart | MapInnerStateScreen  /  _MapInnerStateScreenState  /  _BouncingTouchTarget  /  _BouncingTouchTargetState | asset_codes  /  trigger_thought_picker_page  /  reset_page_route | tune_state_screen
lib/features/wellness/reset/page2.dart | Page2  /  FocusCard | app_colors  /  breaktheloopscreen  /  coming_soon_page  /  focusswitchpage  /  reset_page_route | —
lib/features/wellness/reset/page3.dart | Page3  /  SpaceCard | app_colors  /  avatarscreen | —
lib/features/wellness/reset/reset_page_route.dart | — | — | homepage  /  EmotionPage  /  breakloop  /  breakloopscreen  /  breaktheloopscreen  /  trigger_thought_picker_page  /  map_inner_state_screen  /  page2  /  zenbreathing  /  workspace_reset_steps_screen
lib/features/wellness/reset/workspace_reset_steps_screen.dart | FiveStepResetScreen | EmotionPage  /  reset_page_route | breakloop
lib/features/wellness/widgets/resumecard.dart | ResumeCard  /  _ResumeCardState  /  _ResumeWorkoutData  /  _TransformationArtwork  /  _loadResumeData  /  _resolveCandidateSessionIds  /  _readCachedSessionId  /  _buildResumeDataFromSession  /  _buildResumeDataFromLastActivePlan | dashboard_summary_model  /  workout_model  /  workout_session_model  /  dashboard_service  /  transformation_service  /  workout_session_service  /  transformpage | homepage  /  transformation_page
lib/features/wellness/games/breathinggame/breathinggame1.dart | ZenFlowApp  /  GameScreen  /  _GameScreenState  /  _HudItem  /  _ZenDock  /  _ZenDockState  /  ZenFlowGame  /  BambooForest  /  _BambooStalk  /  WaveLine  /  Character  /  Star  /  Petal  /  Ripple  /  DeepPulse  /  AudioController  /  onLoad | tibetan_bowl_audio | gaminghub  /  groundingscreen
lib/features/wellness/games/fireflygame/firefly_breathing_game.dart | FireflyBreathingGame  /  _FireflyBreathingGameState  /  _BeginButton  /  _BeginButtonState | night_scene_painter  /  tibetan_bowl_audio | gaminghub  /  breaktheloopscreen  /  zenbreathing
lib/features/wellness/games/fireflygame/night_scene_painter.dart | NightScenePainter  /  _Star  /  _JarFirefly | — | firefly_breathing_game
lib/features/wellness/games/fireflygame/tibetan_bowl_audio.dart | TibetanBowlAudio  /  _Partial  /  initializePlayers  /  playDing | — | breathinggame1  /  firefly_breathing_game
lib/features/wellness/presentation/screens/explorepage1.dart | ExplorePage1  /  _ExplorePage1State  /  _HubCardData  /  _SlideFadeTransition  /  HubCard | bottomnavigation  /  app_providers  /  app_colors  /  app_text_styles  /  experts_screen  /  health_dashboard_screen  /  master_hub_screen  /  programs_list_screen | —
lib/features/wellness/reset/emotionscreen/angerpage.dart | AngerPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/anxietypage.dart | AnxietyPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/burnoutpage.dart | BurnoutPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/fearpage.dart | FearPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/frustrationpage.dart | FrustrationPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/relationshippage.dart | RelationshipPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/selfdoubtpage.dart | SelfDoubtPage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/shamepage.dart | ShamePage | asset_codes  /  trigger_thought_picker_page | —
lib/features/wellness/reset/emotionscreen/trigger_thought_picker_page.dart | TriggerThoughtPickerPage  /  _TriggerThoughtPickerPageState  /  TriggerThoughtCard  /  _AssetView  /  _load  /  _fetchAssetMap | thought_model  /  thoughts_service  /  breaktheloopscreen  /  reset_page_route  /  reset_step_progress_header  /  api_error_state | EmotionPage  /  angerpage  /  anxietypage  /  burnoutpage  /  fearpage  /  frustrationpage  /  relationshippage  /  selfdoubtpage  /  shamepage  /  map_inner_state_screen
lib/features/wellness/reset/screens/groundingscreen.dart | Groundingscreen  /  _GroundingActionCard | breathinggame1 | breakloopscreen
lib/features/wellness/reset/screens/tune_state_screen.dart | TuneStateScreen  /  _TuneStateScreenState  /  _TuneStateOutputHeader  /  _LiveOutputDot  /  _LiveOutputDotState  /  _TunePowerButton  /  _TunePowerButtonState  /  _TuneDialWidget  /  _TuneDialWidgetState  /  _TuneWavePainter  /  _TuneDialTicksPainter  /  _StartupScreenOverlay  /  TourSpotlightPainter  /  _TourGuideOverlay  /  _TourGuideOverlayState  /  _playTuneStateVibration  /  _playEntryFeedback | map_inner_state_screen | breaktheloopscreen  /  zenbreathing
lib/features/wellness/reset/screens/victoryscreen.dart | VictoryScreen  /  _LoopBrokenAnimation  /  _LoopBrokenAnimationState  /  GreenSplashScreen  /  _GreenSplashScreenState  /  _GreenRipplePainter | tribe_rewards_coordinator  /  EmotionPage  /  breakloop  /  breakloopscreen  /  breaktheloopscreen  /  loopbrokencard  /  reset_step_progress_header | breaktheloopscreen
lib/features/wellness/reset/screens/zenbreathing.dart | Zenbreathing  /  _GroundingActionCard  /  _GroundingActionCardState | mmcompletescreen  /  firefly_breathing_game  /  breaktheloopscreen  /  burnitscreen  /  reset_page_route  /  tune_state_screen | breakloopscreen
lib/features/wellness/reset/widget/loopbrokencard.dart | LoopBrokenActionCard  /  _decodeDotLottie | app_colors | breaktheloopscreen  /  victoryscreen
lib/features/wellness/reset/widget/reset_step_progress_header.dart | ResetStepProgressHeader  /  SinglePlayGif  /  _SinglePlayGifState  /  _loadGif | — | EmotionPage  /  breaktheloopscreen  /  trigger_thought_picker_page  /  victoryscreen
