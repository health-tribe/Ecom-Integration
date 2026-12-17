import 'package:dio/dio.dart';
import 'package:healthtribe_engagement/healthtribe_engagement.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';

import 'engagement_identity.dart';

/// Host authenticated [ReadTransport] using the existing [DioClient] singleton.
///
/// Reuses existing Bearer JWT authentication without inventing credentials,
/// rejects `X-User-ID` spoofing, and verifies canonical account identity
/// before and after every asynchronous HTTP call.
class HostDioReadTransport implements ReadTransport {
  HostDioReadTransport({
    Dio? dio,
    String? Function()? currentAccountProvider,
    Future<Object?> Function(
      String accountId,
      String path,
      Map<String, String> query,
    )? overrideFetcher,
  })  : _dio = dio,
        _currentAccountProvider = currentAccountProvider ??
            (() => DioClient.instance.activeAccountId),
        _overrideFetcher = overrideFetcher;

  final Dio? _dio;
  final String? Function() _currentAccountProvider;
  final Future<Object?> Function(
    String accountId,
    String path,
    Map<String, String> query,
  )? _overrideFetcher;

  @override
  Future<Object?> get(
    String accountId,
    String path, {
    Map<String, String> query = const {},
  }) async {
    final normalizedExpected =
        EngagementIdentity.normalizeCanonicalProfileId(accountId);
    final before = EngagementIdentity.normalizeCanonicalProfileId(
      _currentAccountProvider(),
    );
    if (normalizedExpected == null || before != normalizedExpected) {
      throw StateError('Authenticated canonical account mismatch before GET');
    }

    final override = _overrideFetcher;
    if (override != null) {
      final result = await override(normalizedExpected, path, query);
      final after = EngagementIdentity.normalizeCanonicalProfileId(
        _currentAccountProvider(),
      );
      if (after != normalizedExpected) {
        throw StateError('Authenticated canonical account changed during GET');
      }
      return result;
    }

    final dio = _dio ?? DioClient.instance.dio;
    final response = await dio.get<dynamic>(
      path,
      queryParameters: query.isEmpty ? null : query,
      options: Options(extra: const {'useCache': false}),
    );

    final after = EngagementIdentity.normalizeCanonicalProfileId(
      _currentAccountProvider(),
    );
    if (after != normalizedExpected) {
      throw StateError('Authenticated canonical account changed during GET');
    }

    if (response.statusCode != 200) {
      throw StateError('Unexpected status ${response.statusCode} for $path');
    }
    return response.data;
  }
}

/// Authoritative reward eligibility projection separating challenge ID,
/// reward rule ID, and reward claim/eligibility ID.
class HostRewardEligibility {
  final String? challengeId;
  final String? rewardRuleId;
  final String? rewardClaimId;
  final String? eligibilityId;
  final bool? claimable;

  const HostRewardEligibility({
    this.challengeId,
    this.rewardRuleId,
    this.rewardClaimId,
    this.eligibilityId,
    this.claimable,
  });
}

/// Normalizes canonical Python backend wire payloads into the exact schemas
/// expected by V0.4.2's frozen `wire.dart` parsers, without altering V0.4.2.
class HostContractNormalizer {
  const HostContractNormalizer._();

  static const Set<String> _claimableStates = {
    'CLAIMABLE',
    'UNCLAIMED',
    'ELIGIBLE',
    'AVAILABLE',
  };

  /// Canonical backend `GET /api/commerce/cart` returns `"items": [...]`,
  /// while frozen V0.4.2 `CartWire.parse` expects `"lines": [...]`.
  static Map<String, dynamic> normalizeCartPayload(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Cart response is not a map');
    }
    final map = Map<String, dynamic>.from(raw);
    if (map['lines'] is! List && map['items'] is List) {
      map['lines'] = map['items'];
    }
    return map;
  }

  /// Canonical backend `GET /api/commerce/checkouts/active` returns
  /// `{"active": bool, "checkout": {...} | null}`.
  ///
  /// Explicitly distinguishes confirmed absence (`{"active": false, "checkout": null}`)
  /// from malformed or contradictory payloads, throwing [FormatException] so callers
  /// fail closed and never mark `checkoutLookupSucceeded = true` on invalid data.
  static Map<String, dynamic>? unwrapActiveCheckoutPayload(Object? raw) {
    if (raw is! Map) {
      throw const FormatException('Active checkout response is not a map');
    }
    final map = Map<String, dynamic>.from(raw);
    final activeRaw = map['active'];
    if (activeRaw is! bool) {
      throw const FormatException('Active checkout boolean flag missing');
    }
    if (!map.containsKey('checkout')) {
      throw const FormatException(
        'Malformed active checkout payload: explicit checkout key missing',
      );
    }

    final checkoutRaw = map['checkout'];
    if (!activeRaw) {
      if (checkoutRaw != null) {
        throw const FormatException(
          'Contradictory active checkout payload: active=false with non-null checkout',
        );
      }
      return null;
    }

    if (checkoutRaw is! Map) {
      throw const FormatException(
        'Malformed active checkout payload: active=true without checkout object',
      );
    }
    final checkout = Map<String, dynamic>.from(checkoutRaw);
    if (wireString(checkout['id']) == null ||
        wireString(checkout['status']) == null) {
      throw const FormatException(
        'Malformed checkout object inside active checkout response',
      );
    }
    return checkout;
  }

  /// Parses direct `GET /api/commerce/checkouts/{checkout_id}` payloads strictly,
  /// ensuring the returned checkout ID matches [expectedCheckoutId].
  static Map<String, dynamic> parseDirectCheckoutPayload(
    Object? raw, {
    required String expectedCheckoutId,
  }) {
    if (raw is! Map) {
      throw const FormatException('Checkout response is not a map');
    }
    final map = Map<String, dynamic>.from(raw);
    if (map.containsKey('active')) {
      throw const FormatException(
        'Unexpected active-wrapper payload on direct checkout endpoint',
      );
    }
    final id = wireString(map['id']);
    final status = wireString(map['status']);
    if (id == null || status == null) {
      throw const FormatException('Checkout identity or status missing');
    }
    if (id != expectedCheckoutId) {
      throw const FormatException('Checkout ID mismatch');
    }
    return map;
  }

  /// Canonical backend `GET /api/v1/me/onboarding` nests completion inside
  /// `progress.completed` (boolean) and `progress.done_at`.
  static bool? parseOnboardingCompleted(Object? raw) {
    if (raw is! Map) return null;
    final progress = raw['progress'];
    if (progress is Map && progress['completed'] is bool) {
      return progress['completed'] as bool;
    }
    if (raw['completed'] is bool) {
      return raw['completed'] as bool;
    }
    return null;
  }

  /// Canonical backend `GET /api/challenges-v2/official/{id}/rewards` exposes:
  /// - `is_reward_enabled`: whether rewards are configured on the version
  /// - `upcoming_rewards`: configured reward rules NOT yet earned (never claimable)
  /// - `earned_claims`: already awarded/reversed claims (auto-credited)
  ///
  /// Never infers claimability from `is_reward_enabled && upcoming_rewards.isNotEmpty`.
  /// Requires explicit claimable/unclaimed state plus authoritative claim/eligibility ID.
  static HostRewardEligibility parseChallengeRewardsClaimable(
    Object? raw, {
    String? expectedChallengeId,
    String? expectedEligibilityId,
  }) {
    if (raw is! Map) {
      return const HostRewardEligibility(claimable: null);
    }
    final map = Map<String, dynamic>.from(raw);
    final challengeId = wireString(map['challenge_id']);
    if (expectedChallengeId != null &&
        challengeId != null &&
        challengeId != expectedChallengeId) {
      return HostRewardEligibility(challengeId: challengeId, claimable: false);
    }
    if (map['is_reward_enabled'] is! bool) {
      return HostRewardEligibility(challengeId: challengeId, claimable: null);
    }
    if (map['is_reward_enabled'] != true) {
      return HostRewardEligibility(challengeId: challengeId, claimable: false);
    }

    // Search only explicit claimable/unclaimed lists or claim records with explicit unclaimed status.
    final explicitLists = [
      map['claimable_rewards'],
      map['eligible_claims'],
      map['earned_claims'],
    ];
    for (final listObj in explicitLists) {
      if (listObj is! List) continue;
      for (final item in listObj) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final status = (wireString(row['claim_status']) ??
                wireString(row['status']) ??
                wireString(row['state']) ??
                '')
            .toUpperCase();
        final boolStatusClaimable = row['claimable'] == true ||
            row['is_claimable'] == true ||
            (row['claimed'] == false && row['eligible'] == true) ||
            _claimableStates.contains(status);
        if (!boolStatusClaimable) continue;

        final rowChallengeId = wireString(row['challenge_id']) ?? challengeId;
        if (expectedChallengeId != null &&
            rowChallengeId != null &&
            rowChallengeId != expectedChallengeId) {
          continue;
        }

        final claimId = wireString(row['claim_id']);
        final ruleId = wireString(row['reward_id']) ?? wireString(row['id']);
        final eligibilityId =
            wireString(row['eligibility_id']) ?? claimId;
        if (eligibilityId == null) {
          // Explicit flag without authoritative claim/eligibility identity fails closed.
          return HostRewardEligibility(
            challengeId: rowChallengeId,
            rewardRuleId: ruleId,
            claimable: null,
          );
        }
        if (expectedEligibilityId != null &&
            eligibilityId != expectedEligibilityId &&
            claimId != expectedEligibilityId) {
          continue;
        }
        return HostRewardEligibility(
          challengeId: rowChallengeId,
          rewardRuleId: ruleId,
          rewardClaimId: claimId,
          eligibilityId: eligibilityId,
          claimable: true,
        );
      }
    }

    // If neither explicit claimable records nor verifiable status exist,
    // upcoming_rewards are merely unearned future rules -> not claimable.
    return HostRewardEligibility(
      challengeId: challengeId,
      claimable: map.containsKey('earned_claims') ||
              map.containsKey('upcoming_rewards')
          ? false
          : null,
    );
  }
}

/// Fetches normalized [DomainSnapshots] through authenticated host APIs and
/// performs mandatory fail-closed revalidation for commerce/reward notifications.
class HostDomainSnapshotAdapter {
  HostDomainSnapshotAdapter({
    required ReadTransport transport,
    required KeyValuePort kvStore,
    required DateTime Function() clock,
    required bool Function() liveBackendVerified,
    String? Function()? activeAccountProvider,
    Future<SupportStatus> Function(String accountId, String? entityId)?
        supportStatusLookup,
  })  : _readApi = HealthTribeReadApi(transport),
        _cartObserver = CartObserver(kvStore),
        _clock = clock,
        _liveBackendVerified = liveBackendVerified,
        _activeAccountProvider = activeAccountProvider ??
            (() => DioClient.instance.activeAccountId),
        _supportStatusLookup = supportStatusLookup;

  final HealthTribeReadApi _readApi;
  final CartObserver _cartObserver;
  final DateTime Function() _clock;
  final bool Function() _liveBackendVerified;
  final String? Function() _activeAccountProvider;
  final Future<SupportStatus> Function(String accountId, String? entityId)?
      _supportStatusLookup;

  static bool _isPlaceholderCartId(String? id) =>
      id == null ||
      id.trim().isEmpty ||
      id == 'local-cart' ||
      id == 'cart-empty';

  /// Fetches and normalizes live commerce snapshot + support status.
  /// Returns `null` if session changed, backend is unverified/unavailable, or lookup fails.
  Future<Snapshot<CommerceSnapshot>?> fetchFreshCommerceSnapshot({
    required String accountId,
    required bool userInteraction,
    String? expectedCheckoutId,
    bool requireExplicitCheckout = false,
  }) async {
    final normalized =
        EngagementIdentity.normalizeCanonicalProfileId(accountId);
    if (normalized == null || !_liveBackendVerified()) {
      return null;
    }
    if (EngagementIdentity.normalizeCanonicalProfileId(
          _activeAccountProvider(),
        ) !=
        normalized) {
      return null;
    }

    if (requireExplicitCheckout && _isPlaceholderCartId(expectedCheckoutId)) {
      return null;
    }

    try {
      final now = _clock().toUtc();
      final cartRaw = await _readApi.cart(normalized);
      final normalizedCart = HostContractNormalizer.normalizeCartPayload(cartRaw);
      final cartWire = CartWire.parse(normalizedCart);

      CheckoutWire? checkoutWire;
      try {
        if (requireExplicitCheckout) {
          final rawCheckout =
              await _readApi.checkout(normalized, expectedCheckoutId!);
          final parsed = HostContractNormalizer.parseDirectCheckoutPayload(
            rawCheckout,
            expectedCheckoutId: expectedCheckoutId,
          );
          checkoutWire = CheckoutWire.parse(parsed, now);
        } else {
          final rawActive = await _readApi.activeCheckout(normalized);
          final unwrapped =
              HostContractNormalizer.unwrapActiveCheckoutPayload(rawActive);
          if (unwrapped != null) {
            checkoutWire = CheckoutWire.parse(unwrapped, now);
          }
        }
      } catch (_) {
        // Fail closed on malformed/contradictory checkout responses or direct checkout lookup failures.
        return null;
      }

      if (EngagementIdentity.normalizeCanonicalProfileId(
            _activeAccountProvider(),
          ) !=
          normalized) {
        return null;
      }

      final supportStatus = _supportStatusLookup == null
          ? SupportStatus.unavailable // Support backend integration not part of engagement.
          : await _supportStatusLookup(
              normalized,
              expectedCheckoutId ?? checkoutWire?.id,
            );

      if (EngagementIdentity.normalizeCanonicalProfileId(
            _activeAccountProvider(),
          ) !=
          normalized) {
        return null;
      }

      final commerce = await _cartObserver.observe(
        account: normalized,
        now: now,
        cart: cartWire,
        userInteraction: userInteraction,
        checkoutLookupSucceeded: true,
        checkout: checkoutWire,
        supportStatus: supportStatus,
        orderConfirmed: checkoutWire != null &&
            checkoutWire.payment == PaymentState.succeeded &&
            checkoutWire.orderId != null,
        verifiedFailed: checkoutWire?.payment == PaymentState.failed,
      );

      return Snapshot<CommerceSnapshot>(normalized, _clock().toUtc(), commerce);
    } catch (_) {
      return null;
    }
  }

  /// Fetches and normalizes wallet + official challenge reward eligibility snapshot.
  /// Returns `null` if session changes or mandatory reward lookup fails.
  Future<Snapshot<WalletSnapshot>?> fetchFreshWalletSnapshot({
    required String accountId,
    String? challengeId,
    String? expectedEligibilityId,
    bool requireChallengeEligibility = false,
  }) async {
    final normalized =
        EngagementIdentity.normalizeCanonicalProfileId(accountId);
    if (normalized == null || !_liveBackendVerified()) {
      return null;
    }
    if (EngagementIdentity.normalizeCanonicalProfileId(
          _activeAccountProvider(),
        ) !=
        normalized) {
      return null;
    }
    if (requireChallengeEligibility &&
        (challengeId == null ||
            !EngagementIdentity.isUuid(challengeId) ||
            expectedEligibilityId == null ||
            expectedEligibilityId.trim().isEmpty ||
            expectedEligibilityId == challengeId)) {
      return null;
    }
    try {
      final walletRaw = await _readApi.wallet(normalized);
      if (walletRaw is! Map) return null;
      String? claimableId;
      bool? claimable;
      if (challengeId != null) {
        if (!EngagementIdentity.isUuid(challengeId)) {
          return null;
        }
        final rewardsRaw = await _readApi.rewards(normalized, challengeId);
        final parsedRewards =
            HostContractNormalizer.parseChallengeRewardsClaimable(
          rewardsRaw,
          expectedChallengeId: challengeId,
          expectedEligibilityId: expectedEligibilityId,
        );
        claimableId = parsedRewards.eligibilityId;
        claimable = parsedRewards.claimable;
        if (claimable != true ||
            claimableId == null ||
            parsedRewards.challengeId != challengeId ||
            (expectedEligibilityId != null &&
                claimableId != expectedEligibilityId)) {
          return null;
        }
      }
      if (EngagementIdentity.normalizeCanonicalProfileId(
            _activeAccountProvider(),
          ) !=
          normalized) {
        return null;
      }
      final wallet = walletFromWire(
        Map<String, dynamic>.from(walletRaw),
        claimableId: claimableId,
        claimable: claimable,
      );
      return Snapshot<WalletSnapshot>(normalized, _clock().toUtc(), wallet);
    } catch (_) {
      return null;
    }
  }

  /// Fetches fresh snapshot bundle required by mandatory notification tap revalidation.
  ///
  /// - Cart route: fetches `/api/commerce/cart` and `/api/commerce/checkouts/active`
  ///   without treating any cart ID as a checkout ID.
  /// - Checkout / payment routes: requires an explicit non-cart checkout ID and
  ///   verifies `/api/commerce/checkouts/{checkout_id}`.
  /// - Reward route: requires verifiable explicit claimable state and matching
  ///   challenge/reward identifiers; fails closed when unverified.
  Future<DomainSnapshots?> revalidateForNotification({
    required String accountId,
    required RouteTarget route,
    String? entityId,
    String? challengeId,
  }) async {
    if (route == RouteTarget.cart) {
      final commerceSnap = await fetchFreshCommerceSnapshot(
        accountId: accountId,
        userInteraction: false,
        requireExplicitCheckout: false,
      );
      if (commerceSnap == null) return null;
      return DomainSnapshots(commerce: commerceSnap);
    }

    if (route == RouteTarget.checkout || route == RouteTarget.paymentStatus) {
      if (_isPlaceholderCartId(entityId)) {
        return null;
      }
      final commerceSnap = await fetchFreshCommerceSnapshot(
        accountId: accountId,
        userInteraction: false,
        expectedCheckoutId: entityId,
        requireExplicitCheckout: true,
      );
      if (commerceSnap == null) return null;
      return DomainSnapshots(commerce: commerceSnap);
    }

    if (route == RouteTarget.rewards) {
      // INT-08: Never substitute reward eligibilityId for challengeId.
      // Both explicit challengeId (UUID) and reward eligibilityId are mandatory.
      if (challengeId == null ||
          !EngagementIdentity.isUuid(challengeId) ||
          entityId == null ||
          entityId.trim().isEmpty ||
          entityId == challengeId) {
        return null;
      }
      final walletSnap = await fetchFreshWalletSnapshot(
        accountId: accountId,
        challengeId: challengeId,
        expectedEligibilityId: entityId,
        requireChallengeEligibility: true,
      );
      if (walletSnap == null) return null;
      return DomainSnapshots(wallet: walletSnap);
    }

    if (route == RouteTarget.wallet) {
      if (challengeId != null && !EngagementIdentity.isUuid(challengeId)) {
        return null;
      }
      final walletSnap = await fetchFreshWalletSnapshot(
        accountId: accountId,
        challengeId: challengeId,
        expectedEligibilityId: challengeId == null ? null : entityId,
        requireChallengeEligibility: challengeId != null,
      );
      if (walletSnap == null) return null;
      return DomainSnapshots(wallet: walletSnap);
    }

    return DomainSnapshots(
      health: Snapshot<HealthSnapshot>(
        accountId,
        _clock().toUtc(),
        const HealthSnapshot(),
      ),
    );
  }
}
