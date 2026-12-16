# Health Tribe | Flutter and gateway contract reconciliation

15 December 2026 · Static endpoint declarations only · [Central registry](22_api_contract_reconciliation.csv)

**The most concrete release risk is order returns.** The client targets the right route but sends a different body from the strict gateway model. Two more paths need focused review before reward changes. Diary sync sends an undeclared client identifier, and manual check-in accepts arguments that its gateway model forbids. The four running client operations have compatible declared shapes, including the nested detail response. None of these findings establishes deployed behavior.

## Snapshot and scope

| Working directory | Branch and HEAD | Git status before this update |
|---|---|---|
| C:/Project/HealthTribe/Health-Tribe-App | aws-production-migration · cafa427ecc609de739ee10ba3010250b0ec1a9e8 | 20 modified files, three untracked non-documentation files and untracked docs/app_upgrade/ |
| C:/Project/HealthTribe/htt-flutter | local-testing · 6d4a6630ec161ef9bab9c22e124548d4839e5d92 | Clean |

Both roots, active branches, HEADs and short statuses were read independently. Flutter matches [11](11_existing_flutter_audit.md) after excluding the documentation folder. Matching names and status codes do not prove unchanged file contents. The running client remains untracked along with memory_challenge.md and memory_challenge_frontend.md. Retain those files when reproducing the snapshot. No evidence that these two branches represent a deployed pair.

Inputs were documents 11–20 and migration memory through Revision 6. This review reused [15](15_existing_flutter_api_inventory.csv), [18](18_figma_flutter_gap_analysis.csv) and the earlier source references. It inspected Flutter request construction and selected parsers, FastAPI mounts, router signatures and request/response schemas. No app startup, service implementation review, admin UI audit, database access, API requests, dependency changes, builds, test execution or deployments. No runtime result or effective production rate is claimed.

## How to use 22

Filter **record_type = client_operation** for client coverage. Start with CONTRACT_MISMATCH. Other record types provide evidence or traceability and must not be added to endpoint counts.

| Row type | EXISTING_MATCH | EXISTING_PARTIAL | CONTRACT_MISMATCH | CONFIRMED_MISSING | NOT_VERIFIED | Total |
|---|---:|---:|---:|---:|---:|---:|
| client_operation | 4 | 260 | 8 | 0 | 24 | 296 |
| unresolved_site | 0 | 0 | 0 | 0 | 36 | 36 |
| gateway_reference | 0 | 37 | 0 | 0 | 0 | 37 |
| requirement | 0 | 66 | 6 | 0 | 20 | 92 |

- 371 observations from 15 were assigned once each. F001 denotes the first data record. Repeated calls and demo fixtures are grouped by normalized method and path, yielding 296 client keys plus 36 unresolved helper or URI sites. 266 client keys align directly after normalization. One additional literal masterclass segment fits a parameterized gateway route. Five comparisons reference a different gateway method or path. Twenty-four keys lack an established equivalent. See the assessment before interpreting a blank gateway cell.
- The 37 gateway references cover selected related operations including configuration, catalog and refund declarations. They are not an exhaustive gateway inventory. The 92 requirement links cover all 38 INT groups, 17 BIND groups, 36 design operations and the running abort question. Related keys point to the same registry. A related declaration is not a new endpoint recommendation. Design IDs and asset candidates trace to 18. Use 18 for full frame and asset coverage.
- EXISTING_MATCH means checked static request, consumed response and auth context align. EXISTING_PARTIAL means some integration evidence is present but parity remains open. CONTRACT_MISMATCH identifies a concrete difference, including a conditional or fallback branch. For proposal rows it compares a design idea to a declaration, not an observed client failure. CONFIRMED_MISSING requires authoritative absence across relevant surfaces. None met that threshold. NOT_VERIFIED includes unresolved aliases, dynamic URLs and unproven behavior.
- Joined FastAPI router imports and prefixes in main.py:467–538 to constant decorators. Normalized leading/trailing slashes, query suffixes and variable names to {}. Literal routing order, redirects, proxies and dynamically registered routes remain untested. ApiClient._normalizePath at lib/core/network/api_client.dart:16–18 adds /api when needed. Selected helper paths were resolved from board_service.dart:16–19, buddy_service.dart:570–571,687–688, transformation_service.dart:131–136,261–976, api_user_mute_service.dart:125–146 and commerce_repository.dart:167,1122–1140. These corrections supersede ambiguous lexical guesses in 15. Fallback reachability remains open.
- Client async names, argument and return hints inherited from 15 are candidates, sometimes enclosing functions rather than wire types. Use source columns for exact sites. Gateway fields are directly annotated schema members, excluding runtime validators and some inherited or nested fields. Untyped means no explicit response annotation captured. Dependency columns show local declarations, not effective authorization. No direct dependency does not imply anonymous access. Signed-in user, optional user, onboarding, account and admin dependencies must remain distinct.

## Eight client discrepancies

| Count | Comparison | Implication |
|---:|---|---|
| 1 | lib/features/commerce/data/models/commerce_models.dart:593–611 ReturnDraft.toJson → lib/features/commerce/data/repositories/commerce_repository.dart:1125–1142 submitReturn. Gateway main.py:534, routers/commerce_orders.py:209–226, schemas/commerce_orders.py:116–129 ReturnCreateRequest | POST /api/commerce/orders/{order_id}/returns sends order_line_id, quantity, kind, reason_id and details. Required order_item_id and reason are absent and extra keys are forbidden. The observed body cannot satisfy that declaration unchanged. GET return-options is separately NOT_VERIFIED. Confirm item identity and exchange semantics before changing either side. |
| 1 | lib/core/database/nutrition_local_store.dart:203–243 → lib/core/services/nutrition_service.dart:783–795. Gateway main.py:504, routers/nutrition.py:141–163,346–366 DiaryEntryCreate | The queued per-food POST carries client_entry_id outside the declared fields. Group and enrollment IDs are local in this path. Direct add at 857–866 differs. No proof of rejection or deduplication. Establish identity on retries, edits, multiple enrollments and reversals before relying on one reward per qualifying event. |
| 1 | lib/features/challenges/services/official_challenges_service.dart:766–784 submitManualCheckIn vs routers/challenges.py:2192–2224 ManualCheckInRequest | Gateway requires activity_code and forbids notes. Flutter can omit code or add notes. The current challenge_day_check_in_page.dart:344–352 supplies a code without notes, so the ordinary inspected invocation can align. Optional activity_date, value and idempotency_key are declared server-side. |
| 4 | lib/core/services/bug_report_service.dart:11,215–253 vs routers/bug_reports.py:627,642,668,682 | GET and DELETE report plus PUT status and priority omit the /report/ segment following /api/bug-reports/admin. Confirm whether any alias is intended and which roles use these screens. |
| 1 | lib/core/services/story_service.dart:354–360 vs routers/stories.py:1704 | Primary PATCH exists. Fallback PUT on the same story path differs from the declared edit method. No claim that primary editing fails. |

## Contracts to reuse and limits

### Official challenges and sponsorship

main.py:481 mounts /api/challenges-v2. Signed-in routes in routers/challenges.py cover available:1271, overview:1305, enrollments:1326, progress:1346, join:2114, quit:2167, check-in:2209 and rewards:2268. Compare discover_challenges_provider.dart:422–425 and official_challenges_service.dart:282–283,414,559,651,736,779,853. These are stronger evidence than the proposed URL family. The legacy /api/v1/challenges and gamification client paths remain unresolved. Do not silently redirect legacy enrollment or evidence data to official contracts.

Admin declarations in the same router include activity-sources:2201, config-schema:2412, JSON or multipart create:484–531,1190, list:1370, detail:1444, replacement PUT:1484–1502, card-image:1541, publish:1604, validation:2422,2433, preview:2447, versions:2481,2500 and archive:2514. Preview explicitly describes simulation. Draft PATCH and GET preview proposals conflict with PUT replacement and POST preview. Preserve expected_version_lock. Enrollment pinning and historical immutability remain unverified.

AdminChallengeActivity:198 includes source, filters, target, unit, aggregation and required flag. Lines 259–308 validate ALL, ANY, AT_LEAST, ACTIVITY, PERIOD_COUNT and STREAK. AdminChallengeReward:327–351 includes Gold, Silver, XP, stacking, reversal and claim counts. AdminChallengeCreate:384–407 accepts 1–365 days, timezone, rules, budgets and activity_reversal_policy default RETAIN. Confirm explicit reversal configuration for deleted meals. A claim count does not establish a cap on total coin value. No inferred sponsor grant from metadata alone.

### Wallet, membership and checkout

main.py:519 and routers/wallet.py:277–309,312–384 declare admin currency read, validate, preview and update with silver_per_gold, paise_per_gold, reason and effective time, plus conversion policy. The founder’s current settings are 1,000 Silver per Gold and 100 paise per Gold. No live value was read. Preserve historical reconciliation before changing the conflicting Flutter arithmetic in [19](19_protected_code_and_regression_risks.md). Keep XP separate.

SilverClubSyncRequest at routers/wallet.py:45–77 aligns with silver_club_rewards_provider.dart:18–27 on expected_account and claim_badge. Conversion execution at routers/wallet.py:80–90,164 and wallet_conversion.dart:72–76 includes source amount, expected account, currency and policy versions and replay key. These contracts do not establish the five personal membership states, AI benefits or paid lapse rules.

main.py:533–536 mounts commerce. Cart and checkout at routers/commerce_checkout.py:28,100 use existing item and quote semantics. Compare schemas/commerce_checkout.py:10–55 with commerce_repository.dart:701–780. The client sends a key, accepted paise and optional address and quote hash. Preserve payment recovery at routers/commerce_orders.py:42–107 and distinguish order, refund and return at 163–209. Response envelopes, quote expiry and partner eligibility need confirmation.

### GPS and media

main.py:503 mounts /api/v1/activity. routers/running.py:42,77,112,140 declares authenticated start, complete, history and detail under /running. Compare schemas/running.py:14–116 with lib/features/challenges/services/running_repository.dart:6–48,75–119. Start uses UUID and timezone-aware start. Complete adds end, paused seconds and 2–20,000 points. History accepts limit 1–100 and nonnegative offset. Detail wraps session and points. Flutter consumes the nested session receipt. Validate bounds, retry and privacy before rollout. A session receipt is not evidence of official credit. The response permits NOT_IMPLEMENTED challenge sync. No running abort pairing was established. PUT /api/challenges-v2/{challenge_id}/abort at routers/challenges.py:2048 is a separate journey.

Nutrition scan takes image and optional session ID at routers/nutrition.py:1110. VoiceParseRequest.text at 216,1309 aligns with nutrition_service.dart:1206–1217. StoryCreate at routers/stories.py:72–79,857 accepts audience, image URLs, challenge ID and replay identifiers. Flutter story_service.dart:151–167 additionally offers challenge_title. Verify optional field handling. Upload and private health document routes at routers/stories.py:770 and routers/health.py:364 do not establish shared S3 identity, publication consent, deletion locks or server-side audience enforcement.

### Figma and admin data

Discover 12016:10600 maps to routers/discovery.py:26 and filter content. schemas/discovery.py:219,322 supports selection rules, order and entity references. Product catalogue variants 12257:5433 and 12263:5003 should share the catalog where approved. main.py:523,536–538 mounts catalog and offers. schemas/commerce.py:166,390,502,671 distinguishes logo_key, product attributes, SKU code, seller listing and price. Product media upload/list/update are at routers/commerce_admin_catalog.py:685,711,739. DiscoverOfferUpsert at routers/discover_offers.py:116,575 includes card_image_key, product image, gallery, linked products, related challenges, CTA and dates. Offer authoring does not prove award entitlement, expiry enforcement or discount stacking. Generic asset resolution, branded profile permissions, widget-safe snapshots and notification templates remain unverified.

## Decisions still open

1. Confirm gateway version and supported aliases for Apple login, legacy challenges, awards, return options and remaining unresolved rows. Specify the return item identifier, free-text reason and exchange workflow.
2. Confirm how meal event identity survives retries, how extra-meal caps and simultaneous payouts interact, and how selfie locks work across overlapping enrollments, quit and completion.
3. Confirm sponsored offer stacking and expiry treatment, historical currency units, membership migration and paid entitlement lapse. Keep the already approved configurable rates.
4. Confirm consent for previously recorded runs, retention, standalone eligibility and account-based selfie visibility. Keep Discover second and own-profile navigation as recorded.
5. Choose catalogue variant and release priorities. No implementation or deeper backend/admin review is implied.
