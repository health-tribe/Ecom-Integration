# Health Tribe • Flutter handover

**14 December 2026 • Read-only static audit • Implementation remains closed**

The checkout already has separate official and legacy challenge paths, an AI diary with transactional persistence, a GPS journal, a wallet and an API-backed checkout. The most consequential upgrade risks are inconsistent currency units, local journeys that look like official ones, and account ownership during delayed retries. Verify those contracts before designing any new endpoint or changing a live flow.

## What to retain

| Area | Evidence and recommendation |
|---|---|
| Entry and architecture | [11](11_existing_flutter_audit.md) records 483 Dart units, 73 direct lockfile entries, 85 test files and source dependencies. Keep Riverpod, ProviderScope, auth/profile gates, existing services, cache ownership and navigation. Build status UNKNOWN. |
| Functionality | [12](12_flutter_screen_and_route_inventory.csv) contains 249 candidate screens, tabs, dialogs and related widgets. [18](18_figma_flutter_gap_analysis.csv) covers 193 distinct handoff IDs, 37 additional profile rows, 38 integration groups, 17 bindings, 36 operations and 83 registry entries. These are overlapping review units. |
| Design | [13](13_existing_flutter_asset_inventory.csv) covers 361 local files including 195 SVGs, 105 PNGs and 18 repeated hash groups. [14](14_existing_component_inventory.csv) contains 633 widget declarations, 28 family searches and 25 design groups. Start with DiscoverChallengeCard, ChallengeProgressCalendar, MembershipProfileHeader, WalletBalanceHero, ProfileAvatar, ApiErrorState and the existing camera and shell. Compare inline shop rows at lib/features/commerce/presentation/screens/shop_screen.dart:203–233 and different action buttons before extracting common UI. |
| Contracts | [15](15_existing_flutter_api_inventory.csv) contains 371 request observations including wrappers and fixtures. No server existence, permission or success conclusion follows. See reconciliation below. |
| Native and media | [16](16_native_platform_audit.md) separates recording, upload and official enrollment. [17](17_media_relationship_matrix.md) preserves existing upload, draft, post and evidence flows. Verify stable IDs and authorization before reuse. |
| Release risks | [19](19_protected_code_and_regression_risks.md) gives exact evidence, proposed tests and unreviewed areas. No current test pass is claimed. |

## API reconciliation

The candidate prefix /api/v1 is provisional. The 36 operations were compared by intent. Six consumer operations differ from the official Flutter contract, checkout quote has partial coverage and 29 remain proposed/unverified including admin-side operations. A legacy route with similar spelling cannot establish parity. No server endpoint is classified missing.

| Intent | Flutter evidence | Status and dependency |
|---|---|---|
| Discover and overview | lib/features/challenges/providers/discover_challenges_provider.dart:422–425 GET official/available with page/limit and lib/features/challenges/services/official_challenges_service.dart:283 GET official/{id}/overview | EXISTING_DIFFERENT_CONTRACT. Resolve config_version_id, availability, sponsor assets and claim summaries. |
| Join and leave | lib/features/challenges/services/official_challenges_service.dart:414,853 POST join and quit under /api/challenges-v2/official/{id} | EXISTING_DIFFERENT_CONTRACT. Check replay, membership, existing enrollment and preservation of earlier progress. |
| Progress and rewards | same service:651,736 GET progress/rewards. Manual POST check-in:779 uses optional activity_code and notes, then refreshes progress. | EXISTING_DIFFERENT_CONTRACT. Check pinned version, eligibility counts, streak day, currency and receipt IDs. |
| Quote | lib/features/commerce/data/repositories/commerce_repository.dart:470–519,701–780 GET cart, mutate items and submit checkout | EXISTING_PARTIAL. Validate quote expiry, funded SKU discount, coupon stacking and payment recovery. |
| Entitlements, selectors, publishing and asset lifecycle | INT-027,036–038 in 18 | PROPOSED_NOT_VERIFIED. Confirm admin ownership, version history, SKU eligibility, role checks and asset references first. |

For future planning use INT identifiers and the existing central contract registry. Record verified method, actual request/response, permission, version, idempotency, unavailable behavior and client owner before approval. No synthetic success or parallel engine.

## Decisions requiring founder input

1. Confirm canonical units and migration treatment with finance. lib/features/challenges/domain/models/official_challenge_models.dart:591 uses 100, lib/features/rewards/widgets/universal_reward_claim_dialog.dart:202 uses 10, lib/features/commerce/data/repositories/commerce_repository.dart:494–506 guards 1,000 and ₹1. Verify each field's denomination before any display or balance change.
2. Preserve admin-defined duration, targets and rewards. Decide whether standalone meals qualify for multiple enrollments, extra meals after completion, cap scope, valid slots, edit/delete reversals and moderation of private selfies. Distinguish user consent to share from eligibility.
3. Decide which promotional runs may upload, including previously saved sessions, consent and retention. Official running remains gated. Confirm default route audience, location zones and widget launch scope.
4. Confirm own profile destination versus brand example 12246:5637, earned versus paid tiers, badge migration, profile gallery defaults, and the canonical catalogue variant 12257:5433 or 12263:5003. Preserve real checkout. Confirm partner-specific redemption, expiry, returns and refunds.
5. Prioritize legacy/onboarding variants, referrals, native widgets and campaign placements. Keep earlier decision IDs in 03, 05, 06 and 09 open unless explicitly resolved.

## Next phase • read-only backend and admin audit

First preserve a reproducible snapshot including the untracked running client. Verify the FastAPI mount tree against client expressions and actual response models. Trace one published definition through version, enrollment, rule evaluation, event ledger, grant and reversal. Follow one meal, one private route and one post through ownership, storage, signed access and erasure. Trace one sponsored SKU through seller, listing, funding, eligibility, quote, payment and return. Inspect admin role gates, drafts, validation, preview, publication, asset versions and rollback. Then reconcile the central registry and produce a consolidated implementation plan. No API writes, migrations or deployments are implied.
