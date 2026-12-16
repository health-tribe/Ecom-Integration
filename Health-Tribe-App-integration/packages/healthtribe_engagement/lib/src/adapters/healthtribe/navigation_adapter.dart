import '../../models/models.dart';
import '../contracts.dart';

/// Named host destinations derived from the exported navigation registry.
/// These are typed integration keys, NOT invented deep-link URL strings.
enum HostDestination {
  onboardingGate,
  nutrition,
  healthDashboard,
  challengeHub,
  running,
  walletActivity,
  tribeRewards,
  commerceCart,
  checkoutReview,
  paymentStatusReview,
  home
}

/// Routes notifications only to existing Health Tribe destinations via host
/// verification. If an existing destination is unavailable, navigates to an
/// approved existing fallback destination or returns false without inventing
/// replacement screens.
class HealthTribeNavigationAdapter implements ActionPort {
  final String? Function() currentAccount;
  final Future<bool> Function(
          HostDestination destination, String account, String? entityId)
      openVerified;
  final Set<HostDestination> unavailableDestinations;
  final Map<HostDestination, HostDestination> fallbackDestinations;

  HealthTribeNavigationAdapter({
    required this.currentAccount,
    required this.openVerified,
    this.unavailableDestinations = const {},
    this.fallbackDestinations = const {},
  });

  @override
  Future<bool> open(String accountId, RouteTarget target,
      {String? entityId}) async {
    if (accountId.isEmpty || currentAccount() != accountId) {
      return false;
    }
    var destination = switch (target) {
      RouteTarget.onboarding => HostDestination.onboardingGate,
      RouteTarget.nutrition => HostDestination.nutrition,
      RouteTarget.healthConnection ||
      RouteTarget.activity ||
      RouteTarget.recap =>
        HostDestination.healthDashboard,
      RouteTarget.steps ||
      RouteTarget.challenge =>
        HostDestination.challengeHub,
      RouteTarget.running => HostDestination.running,
      RouteTarget.wallet => HostDestination.walletActivity,
      RouteTarget.rewards => HostDestination.tribeRewards,
      RouteTarget.cart => HostDestination.commerceCart,
      RouteTarget.checkout => HostDestination.checkoutReview,
      RouteTarget.paymentStatus => HostDestination.paymentStatusReview,
      RouteTarget.home => HostDestination.home,
    };

    if (unavailableDestinations.contains(destination)) {
      final fallback = fallbackDestinations[destination];
      if (fallback == null || unavailableDestinations.contains(fallback)) {
        return false;
      }
      destination = fallback;
    }

    if ((destination == HostDestination.checkoutReview ||
            destination == HostDestination.paymentStatusReview) &&
        entityId == null) {
      return false;
    }
    // Host must revalidate account, entity ownership, current checkout/order and
    // authentication before navigation. Payment review must not launch payment.
    return openVerified(destination, accountId, entityId);
  }
}
