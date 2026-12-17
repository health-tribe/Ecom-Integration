import 'package:flutter_test/flutter_test.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_identity.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_kv_store.dart';
import 'package:health_tribe_app/core/services/engagement/host_external_notification_inventory.dart';
import 'package:health_tribe_app/core/services/engagement/host_read_adapters.dart';
import 'package:health_tribe_app/core/services/engagement/host_support_suppression_adapter.dart';
import 'package:health_tribe_app/features/challenges/domain/models/official_challenge_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';

void main() {
  const canonicalUser = '11111111-1111-4111-8111-111111111111';
  const otherUser = '22222222-2222-4222-8222-222222222222';
  const challengeUuid = '33333333-3333-4333-8333-333333333333';

  group('I6 Contract Reconciliation & Canonical Identity Tests', () {
    test('Canonical identity rejects emails, phones, blanks, and raw Cognito aliases', () {
      expect(
        EngagementIdentity.normalizeCanonicalProfileId(canonicalUser),
        canonicalUser,
      );
      expect(
        EngagementIdentity.isUuid(canonicalUser),
        isTrue,
      );
      expect(
        EngagementIdentity.normalizeCanonicalProfileId('user@healthtribe.in'),
        isNull,
      );
      expect(
        EngagementIdentity.normalizeCanonicalProfileId('+919876543210'),
        isNull,
      );
      expect(
        EngagementIdentity.normalizeCanonicalProfileId('9876543210'),
        isNull,
      );
      expect(
        EngagementIdentity.normalizeCanonicalProfileId('cognito:abc-123'),
        isNull,
      );
      expect(
        EngagementIdentity.normalizeCanonicalProfileId('   '),
        isNull,
      );
    });

    test('Normalizes canonical backend /api/commerce/cart items -> lines for V0.4.2 CartWire', () {
      final rawBackendCart = <String, dynamic>{
        'items': [
          {
            'id': 'item-1',
            'listing_id': 'listing-abc',
            'quantity': 2,
          },
          {
            'id': 'item-2',
            'listing_id': 'listing-xyz',
            'quantity': 1,
          },
        ],
        'item_count': 2,
        'total_quantity': 3,
        'quote_hash': 'qh-123',
        'expires_at': '2026-12-16T12:00:00Z',
        'silver_per_gold': 1000,
      };

      // Frozen CartWire expects 'lines', not backend 'items'.
      expect(() => CartWire.parse(rawBackendCart), throwsFormatException);

      final normalized = HostContractNormalizer.normalizeCartPayload(rawBackendCart);
      final parsed = CartWire.parse(normalized);
      expect(parsed.count, 3);
      expect(parsed.quoteHash, 'qh-123');
    });

    test('Active checkout unwraps explicit false/true and fails closed on malformed or contradictory responses (INT-03)', () {
      final inactive = HostContractNormalizer.unwrapActiveCheckoutPayload({
        'active': false,
        'checkout': null,
      });
      expect(inactive, isNull);

      final now = DateTime.utc(2026, 12, 16, 10, 0);
      final unwrapped = HostContractNormalizer.unwrapActiveCheckoutPayload({
        'active': true,
        'checkout': {
          'id': 'chk-001',
          'status': 'PENDING_PAYMENT',
          'payment_status': 'PAYMENT_INITIATED',
          'payment_order_id': 'order_rzp_1',
          'remaining_seconds': 600,
        },
      });
      expect(unwrapped, isNotNull);
      final checkout = CheckoutWire.parse(unwrapped!, now);
      expect(checkout.id, 'chk-001');
      expect(checkout.active, isTrue);
      expect(checkout.payment, PaymentState.pending);
      expect(checkout.paymentOrderId, 'order_rzp_1');

      // Malformed/contradictory payloads must throw FormatException (fail closed)
      expect(
        () => HostContractNormalizer.unwrapActiveCheckoutPayload({}),
        throwsFormatException,
      );
      expect(
        () => HostContractNormalizer.unwrapActiveCheckoutPayload({
          'active': false, // INT-07: missing explicit 'checkout' key
        }),
        throwsFormatException,
      );
      expect(
        () => HostContractNormalizer.unwrapActiveCheckoutPayload({
          'active': true,
          'checkout': null,
        }),
        throwsFormatException,
      );
      expect(
        () => HostContractNormalizer.unwrapActiveCheckoutPayload({
          'active': false,
          'checkout': {'id': 'chk-bad', 'status': 'PENDING_PAYMENT'},
        }),
        throwsFormatException,
      );
    });

    test('Parses canonical /api/v1/me/onboarding progress.completed & wallet & steps & challenges', () {
      expect(
        HostContractNormalizer.parseOnboardingCompleted({
          'success': true,
          'data': {'fitness_goal': 'weight_loss'},
          'progress': {
            'completed': false,
            'done_at': null,
          },
        }),
        isFalse,
      );
      expect(
        HostContractNormalizer.parseOnboardingCompleted({
          'success': true,
          'data': {},
          'progress': {
            'completed': true,
            'done_at': '2026-12-16T08:00:00Z',
          },
        }),
        isTrue,
      );

      final stepsSnap = stepsFromWire({
        'date': '2026-12-16',
        'steps': 8450,
        'source': 'HEALTH_CONNECT',
        'timezone': 'Asia/Kolkata',
        'has_data': true,
      }, target: 10000);
      expect(stepsSnap.steps, 8450);
      expect(stepsSnap.stepDay, '2026-12-16');

      final walletSnap = walletFromWire({
        'denomination_balances_initialized': true,
        'silver_balance': 1500,
        'gold_balance': 2,
        'silver': 1500,
        'gold': 2,
        'silver_per_gold': 1000,
      });
      expect(walletSnap.silver, 1500);
      expect(walletSnap.gold, 2);

      final challengeSnap = challengeFromWire({
        'challenge_id': challengeUuid,
        'status': 'ONGOING',
        'enrollment_status': 'ACTIVE',
        'completed_days': 3,
      });
      expect(challengeSnap.id, challengeUuid);
      expect(challengeSnap.started, isTrue);
      expect(challengeSnap.completed, isFalse);

      // INT-01: Upcoming rewards are future rules, NOT yet claimable.
      final upcomingNotClaimable =
          HostContractNormalizer.parseChallengeRewardsClaimable({
        'challenge_id': challengeUuid,
        'is_reward_enabled': true,
        'upcoming_rewards': [
          {'id': 'rew-rule-1', 'reward_name': '3-Day Badge'},
        ],
        'earned_claims': [],
      });
      expect(upcomingNotClaimable.claimable, isFalse);
      expect(upcomingNotClaimable.eligibilityId, isNull);

      // INT-01: Missing authoritative identity fails closed as unknown (null).
      final missingIdentity =
          HostContractNormalizer.parseChallengeRewardsClaimable({
        'challenge_id': challengeUuid,
        'is_reward_enabled': true,
        'claimable_rewards': [
          {'status': 'CLAIMABLE', 'reward_name': 'Unnamed'},
        ],
      });
      expect(missingIdentity.claimable, isNull);

      // INT-01: Challenge/reward identifier mismatch returns non-claimable.
      final mismatchChallenge =
          HostContractNormalizer.parseChallengeRewardsClaimable(
        {
          'challenge_id': otherUser,
          'is_reward_enabled': true,
          'claimable_rewards': [
            {
              'claim_id': 'claim-99',
              'reward_id': 'rule-10',
              'status': 'CLAIMABLE',
            },
          ],
        },
        expectedChallengeId: challengeUuid,
      );
      expect(mismatchChallenge.claimable, isFalse);

      // INT-01: Explicit eligible/claimable record separates challenge, rule, and claim IDs.
      final explicitEligible =
          HostContractNormalizer.parseChallengeRewardsClaimable(
        {
          'challenge_id': challengeUuid,
          'is_reward_enabled': true,
          'claimable_rewards': [
            {
              'claim_id': 'claim-99',
              'reward_id': 'rule-10',
              'eligibility_id': 'elig-99',
              'status': 'CLAIMABLE',
            },
          ],
        },
        expectedChallengeId: challengeUuid,
      );
      expect(explicitEligible.claimable, isTrue);
      expect(explicitEligible.challengeId, challengeUuid);
      expect(explicitEligible.rewardRuleId, 'rule-10');
      expect(explicitEligible.rewardClaimId, 'claim-99');
      expect(explicitEligible.eligibilityId, 'elig-99');
    });

    test('HostDioReadTransport rejects cross-account requests and mid-flight account swaps', () async {
      String? activeAccount = canonicalUser;
      final transport = HostDioReadTransport(
        currentAccountProvider: () => activeAccount,
        overrideFetcher: (accountId, path, query) async {
          activeAccount = otherUser; // Simulate async account switch mid-flight!
          return {'items': [], 'item_count': 0};
        },
      );

      await expectLater(
        () => transport.get(otherUser, '/api/commerce/cart'),
        throwsStateError,
      );

      activeAccount = canonicalUser;
      await expectLater(
        () => transport.get(canonicalUser, '/api/commerce/cart'),
        throwsStateError,
      );
    });

    test('HostDomainSnapshotAdapter fails closed when liveBackendVerified is false', () async {
      final now = DateTime.utc(2026, 12, 16, 10, 0);
      final transport = HostDioReadTransport(
        currentAccountProvider: () => canonicalUser,
        overrideFetcher: (accountId, path, query) async => {'items': []},
      );
      final adapter = HostDomainSnapshotAdapter(
        transport: transport,
        kvStore: MemoryEngagementKvStore(),
        clock: () => now,
        liveBackendVerified: () => false,
        activeAccountProvider: () => canonicalUser,
      );

      final revalidated = await adapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.cart,
      );
      expect(revalidated, isNull);
    });

    test('INT-02 & INT-03: Cart revalidation uses active checkout, checkout requires real checkout ID, and malformed/account-switch fail closed', () async {
      final now = DateTime.utc(2026, 12, 16, 10, 0);
      final calledPaths = <String>[];
      var activeAccount = canonicalUser;
      Object? activeCheckoutResponse = {'active': false, 'checkout': null};

      final transport = HostDioReadTransport(
        currentAccountProvider: () => activeAccount,
        overrideFetcher: (accountId, path, query) async {
          calledPaths.add(path);
          if (path == '/api/commerce/cart') {
            return {
              'items': [
                {'id': 'item-1', 'listing_id': 'lst-1', 'quantity': 1},
              ],
              'quote_hash': 'qh-1',
            };
          }
          if (path == '/api/commerce/checkouts/active') {
            return activeCheckoutResponse;
          }
          if (path == '/api/commerce/checkouts/chk-real-42') {
            return {
              'id': 'chk-real-42',
              'status': 'PENDING_PAYMENT',
              'payment_status': 'NOT_STARTED',
              'remaining_seconds': 300,
            };
          }
          if (path == '/api/wallet/balance') {
            return {
              'denomination_balances_initialized': true,
              'silver_balance': 500,
              'gold_balance': 1,
            };
          }
          if (path.endsWith('/rewards')) {
            return {
              'challenge_id': challengeUuid,
              'is_reward_enabled': true,
              'upcoming_rewards': [
                {'id': 'rule-1'},
              ],
              'earned_claims': [],
            };
          }
          throw StateError('Unexpected path: $path');
        },
      );

      final adapter = HostDomainSnapshotAdapter(
        transport: transport,
        kvStore: MemoryEngagementKvStore(),
        clock: () => now,
        liveBackendVerified: () => true,
        activeAccountProvider: () => activeAccount,
      );

      // 1. Cart notification with entityId='local-cart' MUST call /checkouts/active, never /checkouts/local-cart
      final cartReval = await adapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.cart,
        entityId: 'local-cart',
      );
      expect(cartReval?.commerce?.value.cartId, 'local-cart');
      expect(calledPaths, contains('/api/commerce/cart'));
      expect(calledPaths, contains('/api/commerce/checkouts/active'));
      expect(calledPaths.any((p) => p.contains('local-cart')), isFalse);

      // 2. Malformed active checkout responses (including INT-07 missing 'checkout' key) MUST fail closed
      activeCheckoutResponse = {'active': true, 'checkout': null};
      expect(
        await adapter.revalidateForNotification(
          accountId: canonicalUser,
          route: RouteTarget.cart,
        ),
        isNull,
      );
      activeCheckoutResponse = {'active': false};
      expect(
        await adapter.revalidateForNotification(
          accountId: canonicalUser,
          route: RouteTarget.cart,
        ),
        isNull,
      );
      activeCheckoutResponse = {'active': false, 'checkout': null};

      // 3. Checkout route rejects missing/placeholder checkout ID, uses real checkout ID when valid
      final badCheckout = await adapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.checkout,
        entityId: 'local-cart',
      );
      expect(badCheckout, isNull);

      calledPaths.clear();
      final goodCheckout = await adapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.checkout,
        entityId: 'chk-real-42',
      );
      expect(goodCheckout?.commerce?.value.checkoutId, 'chk-real-42');
      expect(calledPaths, contains('/api/commerce/checkouts/chk-real-42'));

      // 4. Upcoming unearned rewards and missing-challengeId reward UUID fail closed without UUID substitution (INT-08)
      final upcomingRewardReval = await adapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.rewards,
        entityId: 'rule-1',
        challengeId: challengeUuid,
      );
      expect(upcomingRewardReval, isNull);

      const rewardClaimUuid = '44444444-4444-4444-8444-444444444444';
      calledPaths.clear();
      final substituted = await adapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.rewards,
        entityId: rewardClaimUuid, // Must NOT be substituted as challengeId!
      );
      expect(substituted, isNull);
      expect(calledPaths.any((p) => p.contains(rewardClaimUuid)), isFalse);

      // 5. Account switch during revalidation fails closed
      final switchTransport = HostDioReadTransport(
        currentAccountProvider: () => activeAccount,
        overrideFetcher: (acc, path, query) async {
          activeAccount = otherUser;
          return {'items': []};
        },
      );
      final switchAdapter = HostDomainSnapshotAdapter(
        transport: switchTransport,
        kvStore: MemoryEngagementKvStore(),
        clock: () => now,
        liveBackendVerified: () => true,
        activeAccountProvider: () => activeAccount,
      );
      final switched = await switchAdapter.revalidateForNotification(
        accountId: canonicalUser,
        route: RouteTarget.cart,
      );
      expect(switched, isNull);
    });

    test('HostSupportSuppressionAdapter separates unavailable/unknown/lookupFailed/unresolvedComplaint cleanly with freshness (ENG-07)', () async {
      var now = DateTime.utc(2026, 12, 16, 10, 0);
      String? activeAccount = canonicalUser;
      List<SupportSignalSummary> rows = const [];
      bool throwLookup = false;

      final adapter = HostSupportSuppressionAdapter(
        currentAccountProvider: () => activeAccount,
        clock: () => now,
        freshnessWindow: const Duration(minutes: 10),
        signalFetcher: (_) async {
          if (throwLookup) throw Exception('Support timeout');
          return rows;
        },
      );

      // 1. Unavailable support integration preserves neutral recovery eligibility flag cleanly
      final unavailableAdapter = HostSupportSuppressionAdapter(
        currentAccountProvider: () => activeAccount,
        clock: () => now,
        supportIntegrationAvailable: false,
      );
      final uDec = await unavailableAdapter.evaluate(canonicalUser);
      expect(uDec.status, SupportStatus.unavailable);
      expect(uDec.reasonCode, 'support_unavailable');

      // 2. Lookup failure -> lookupFailed (suppresses promo recovery)
      throwLookup = true;
      final errDec = await adapter.evaluate(canonicalUser);
      expect(errDec.status, SupportStatus.lookupFailed);
      expect(errDec.suppressesPromotionalNudges, isTrue);

      // 3. Unresolved payment dispute, pending refund & P0 safety -> unresolvedComplaint without raw text
      throwLookup = false;
      rows = const [
        SupportSignalSummary(
          id: 'tkt-pay-1',
          status: 'OPEN',
          domain: 'PAYMENTS',
          priority: 'P1',
          financialStatus: 'SUBMITTED',
          entityIds: {'chk-1'},
        ),
      ];
      final disDec = await adapter.evaluate(canonicalUser, entityId: 'chk-1');
      expect(disDec.status, SupportStatus.unresolvedComplaint);
      expect(disDec.reasonCode, 'payment_dispute');
      expect(disDec.suppressesPromotionalNudges, isTrue);

      // 4. Clear tickets -> clear & fresh, then expired cache -> unknown (suppresses promo)
      rows = const [
        SupportSignalSummary(id: 'tkt-closed', status: 'CLOSED', domain: 'COMMERCE'),
      ];
      final clearDec = await adapter.evaluate(canonicalUser, entityId: 'chk-1');
      expect(clearDec.status, SupportStatus.clear);
      expect(clearDec.isFresh(now), isTrue);

      now = now.add(const Duration(minutes: 15));
      final staleDec = await adapter.evaluate(
        canonicalUser,
        entityId: 'chk-1',
        allowCached: true,
      );
      expect(staleDec.status, SupportStatus.unknown);
      expect(staleDec.reasonCode, 'stale_support_status');
      expect(staleDec.suppressesPromotionalNudges, isTrue);

      // 5. Foreign account lookup -> unknown
      final foreignDec = await adapter.evaluate(otherUser);
      expect(foreignDec.status, SupportStatus.unknown);
      expect(foreignDec.reasonCode, 'account_mismatch');
    });

    test('OfficialChallengeRewardRule & formatUcgeReward honor authoritative backend silver_per_gold 1000 vs 100 (ENG-08)', () {
      // Backend 1000:1 cutover payload must display 1 Gold, NEVER 10 Gold!
      final cutoverRule = OfficialChallengeRewardRule.fromJson({
        'id': 'rew-cutover',
        'reward_code': 'STEP_10K',
        'reward_name': '10k Steps',
        'trigger_type': 'MILESTONE',
        'trigger_value': 1,
        'coins_silver': 1000,
        'gold_amount': 1,
        'silver_amount': 0,
        'silver_per_gold': 1000,
        'xp_amount': 25,
      });
      expect(cutoverRule.goldAmount, 1);
      expect(cutoverRule.silverPerGold, 1000);
      expect(cutoverRule.formattedReward, '1 Gold • 25 XP');

      // Explicit backend split without silver_per_gold also avoids false ~/100 recomputation
      final splitOnly = OfficialChallengeRewardRule.fromJson({
        'id': 'rew-split',
        'reward_code': 'HYDRATE',
        'reward_name': 'Hydrate',
        'trigger_type': 'DAILY',
        'coins_silver': 1000,
        'gold_amount': 1,
        'silver_amount': 0,
        'xp_amount': 10,
      });
      expect(splitOnly.formattedReward, '1 Gold • 10 XP');
      expect(formatUcgeReward(totalSilver: 1000, xp: 0, silverPerGold: 1000), '1 Gold');
      // Omitted silver_per_gold fallback now also uses canonical 1,000 Silver = 1 Gold while preserving historical 100:1!
      expect(formatUcgeReward(totalSilver: 1000, xp: 0), '1 Gold');
      expect(formatUcgeReward(totalSilver: 100, xp: 0), '100 Silver');
      final legacyHistorical = OfficialChallengeRewardRule.fromJson({
        'id': 'rew-hist-100',
        'reward_code': 'LEGACY_100',
        'reward_name': 'Legacy Reward',
        'trigger_type': 'MILESTONE',
        'coins_silver': 100,
        'silver_per_gold': 100,
        'xp_amount': 10,
      });
      expect(legacyHistorical.goldAmount, 1);
      expect(legacyHistorical.formattedReward, '1 Gold • 10 XP');
    });

    test('HostExternalNotificationInventory explicitly reserves Customer Support [700000..799999] ID range', () {
      final hasSupportRange = HostExternalNotificationInventory.hostReservedRanges.any(
        (r) =>
            r.start == CustomerSupportNavigator.notificationIdRangeStart &&
            r.end == CustomerSupportNavigator.notificationIdRangeEnd,
      );
      expect(hasSupportRange, isTrue);
    });

    test('HostSupportSuppressionAdapter.parseSummaryPayload binds sanitized backend suppression contract (ENG-07)', () {
      final now = DateTime.utc(2026, 12, 16, 12, 0);
      final parsed = HostSupportSuppressionAdapter.parseSummaryPayload(
        {
          'customer_id': canonicalUser,
          'suppression_status': 'UNRESOLVED_COMPLAINT',
          'has_unresolved_complaint': true,
          'has_safety_escalation': true,
          'has_pending_payment_dispute': false,
          'has_pending_refund': false,
          'active_ticket_count': 1,
          'items': [
            {
              'id': 't-safe-1',
              'status': 'OPEN',
              'domain': 'FOOD_SAFETY',
              'priority': 'P0',
              'financial_status': null,
              'entity_ids': ['ord-1'],
              'updated_at': '2026-12-16T11:55:00Z',
            },
          ],
          'generated_at': '2026-12-16T12:00:00Z',
          'expires_at': '2026-12-16T12:15:00Z',
        },
        expectedAccountId: canonicalUser,
        now: now,
      );
      expect(parsed.length, 1);
      expect(parsed.single.domain, 'FOOD_SAFETY');
      expect(parsed.single.priority, 'P0');
      expect(parsed.single.entityIds, contains('ord-1'));

      // Expired or foreign-owned payload must throw so adapter maps to lookupFailed/unknown
      expect(
        () => HostSupportSuppressionAdapter.parseSummaryPayload(
          {
            'customer_id': otherUser,
            'has_unresolved_complaint': false,
            'items': const [],
            'expires_at': '2026-12-16T12:15:00Z',
          },
          expectedAccountId: canonicalUser,
          now: now,
        ),
        throwsStateError,
      );
    });
  });
}
