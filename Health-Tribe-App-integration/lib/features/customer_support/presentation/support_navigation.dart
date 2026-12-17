import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import '../../commerce/presentation/commerce_routes.dart';
import '../data/care_repository.dart';
import '../data/host_care_adapters.dart';
import '../domain/models/care_models.dart';
import '../providers/customer_support_providers.dart';
import 'customer_care_page.dart';

/// Enumerates all 17 mapped contextual Customer Care entry surfaces from
/// `CONTEXTUAL_ENTRY_POINT_MAPPING.md` without modifying visible layouts of
/// existing non-Support screens unless explicitly approved.
enum SupportEntrySurface {
  settingsSupport,
  orderHistory,
  orderDetails,
  checkout,
  paymentFailure,
  returnRequest,
  productDetails,
  walletActivity,
  challengeDetails,
  stepTracking,
  runningChallenge,
  mealTracking,
  healthSync,
  profileAccount,
  apiErrorFallback,
  notificationAction,
  deepLinkToken,
}

enum SupportEntryWiringState {
  /// Directly wired into existing host UI/services (`Settings`, Push, Deep Link).
  connected,

  /// Provisioned helper & context contract ready for opt-in screen buttons
  /// without altering existing non-support page layouts (CARE-04).
  provisioned,
}

class SupportEntryContract {
  const SupportEntryContract({
    required this.surface,
    required this.wiringState,
    required this.expectedEntityType,
    required this.hostLocation,
  });

  final SupportEntrySurface surface;
  final SupportEntryWiringState wiringState;
  final String expectedEntityType;
  final String hostLocation;
}

/// Centralized navigator binding the host app's session, verified contact,
/// evidence picker, and all 17 contextual entry points to CustomerCarePage.
class CustomerSupportNavigator {
  CustomerSupportNavigator._();

  static const int notificationIdRangeStart = 700000;
  static const int notificationIdRangeEnd = 799999;

  /// Explicit CARE-04 verification registry for all 17 contextual entry points.
  static const Map<SupportEntrySurface, SupportEntryContract> entryContracts = {
    SupportEntrySurface.settingsSupport: SupportEntryContract(
      surface: SupportEntrySurface.settingsSupport,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ACCOUNT',
      hostLocation:
          'lib/features/settings/presentation/screens/settings_page.dart',
    ),
    SupportEntrySurface.orderHistory: SupportEntryContract(
      surface: SupportEntrySurface.orderHistory,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'ORDER',
      hostLocation: 'CustomerSupportNavigator.openFromOrderHistory',
    ),
    SupportEntrySurface.orderDetails: SupportEntryContract(
      surface: SupportEntrySurface.orderDetails,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'ORDER',
      hostLocation: 'CustomerSupportNavigator.openFromOrderDetails',
    ),
    SupportEntrySurface.checkout: SupportEntryContract(
      surface: SupportEntrySurface.checkout,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'ORDER|PAYMENT',
      hostLocation: 'CustomerSupportNavigator.openFromCheckout',
    ),
    SupportEntrySurface.paymentFailure: SupportEntryContract(
      surface: SupportEntrySurface.paymentFailure,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'PAYMENT',
      hostLocation: 'CustomerSupportNavigator.openFromPaymentFailure',
    ),
    SupportEntrySurface.returnRequest: SupportEntryContract(
      surface: SupportEntrySurface.returnRequest,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'ORDER',
      hostLocation: 'CustomerSupportNavigator.openFromReturn',
    ),
    SupportEntrySurface.productDetails: SupportEntryContract(
      surface: SupportEntrySurface.productDetails,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'GENERAL',
      hostLocation: 'CustomerSupportNavigator.openFromProduct',
    ),
    SupportEntrySurface.walletActivity: SupportEntryContract(
      surface: SupportEntrySurface.walletActivity,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'WALLET|REWARD_TX',
      hostLocation: 'CustomerSupportNavigator.openFromWallet',
    ),
    SupportEntrySurface.challengeDetails: SupportEntryContract(
      surface: SupportEntrySurface.challengeDetails,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'CHALLENGE',
      hostLocation: 'CustomerSupportNavigator.openFromChallenge',
    ),
    SupportEntrySurface.stepTracking: SupportEntryContract(
      surface: SupportEntrySurface.stepTracking,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'CHALLENGE',
      hostLocation: 'CustomerSupportNavigator.openFromStepTracking',
    ),
    SupportEntrySurface.runningChallenge: SupportEntryContract(
      surface: SupportEntrySurface.runningChallenge,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'CHALLENGE',
      hostLocation: 'CustomerSupportNavigator.openFromRunningChallenge',
    ),
    SupportEntrySurface.mealTracking: SupportEntryContract(
      surface: SupportEntrySurface.mealTracking,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'GENERAL',
      hostLocation: 'CustomerSupportNavigator.openFromMealTracking',
    ),
    SupportEntrySurface.healthSync: SupportEntryContract(
      surface: SupportEntrySurface.healthSync,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'ACCOUNT',
      hostLocation: 'CustomerSupportNavigator.openFromHealthSync',
    ),
    SupportEntrySurface.profileAccount: SupportEntryContract(
      surface: SupportEntrySurface.profileAccount,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'ACCOUNT',
      hostLocation: 'CustomerSupportNavigator.openFromProfile',
    ),
    SupportEntrySurface.apiErrorFallback: SupportEntryContract(
      surface: SupportEntrySurface.apiErrorFallback,
      wiringState: SupportEntryWiringState.provisioned,
      expectedEntityType: 'GENERAL',
      hostLocation: 'CustomerSupportNavigator.open(surface: apiErrorFallback)',
    ),
    SupportEntrySurface.notificationAction: SupportEntryContract(
      surface: SupportEntrySurface.notificationAction,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'TICKET|CALLBACK|DEEP_LINK',
      hostLocation: 'lib/core/services/notification_action_coordinator.dart',
    ),
    SupportEntrySurface.deepLinkToken: SupportEntryContract(
      surface: SupportEntrySurface.deepLinkToken,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'TICKET|CALLBACK|DEEP_LINK',
      hostLocation: 'lib/core/services/deep_link_service.dart',
    ),
  };

  static bool isValidEntityId(String id) =>
      id.isNotEmpty &&
      id.length <= 128 &&
      RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(id);

  static Future<void> open(
    BuildContext context,
    WidgetRef ref, {
    required SupportEntrySurface surface,
    CareContext? entryContext,
    String? ticketId,
    String? callbackId,
    String? deepLinkToken,
    CareIntelligenceCoordinator? intelligenceCoordinator,
  }) async {
    await _push(
      context,
      () => ref.read(customerCareScopeProvider),
      () => ref.read(customerCareRepositoryProvider),
      () => ref.read(customerCareVerifiedContactProvider),
      ref.read(customerCareDraftPersistenceProvider),
      createCareScopeNotifier(ref),
      entryContext: entryContext,
      ticketId: ticketId,
      callbackId: callbackId,
      deepLinkToken: deepLinkToken,
      intelligenceCoordinator: ref.read(careIntelligenceCoordinatorProvider),
    );
  }

  /// Opens Customer Support using an explicit [NavigatorState] + [ProviderContainer]
  /// for push notifications and cold-start / warm-start deep links.
  static Future<void> openFromContainer(
    NavigatorState nav,
    ProviderContainer container, {
    required SupportEntrySurface surface,
    CareContext? entryContext,
    String? ticketId,
    String? callbackId,
    String? deepLinkToken,
    CareIntelligenceCoordinator? intelligenceCoordinator,
  }) async {
    final notifier = ValueNotifier<CareScope?>(
      container.read(customerCareScopeProvider),
    );
    final sub = container.listen<CareScope?>(customerCareScopeProvider, (
      _,
      next,
    ) {
      if (notifier.value != next) notifier.value = next;
    });

    final scope = container.read(customerCareScopeProvider);
    final repo = container.read(customerCareRepositoryProvider);
    final contact = container.read(customerCareVerifiedContactProvider);
    final persistence = container.read(customerCareDraftPersistenceProvider);
    final intelCoord = container.read(careIntelligenceCoordinatorProvider);

    if (scope == null || repo == null) {
      sub.close();
      notifier.dispose();
      return;
    }

    await nav.push<void>(
      MaterialPageRoute(
        builder: (careCtx) => CustomerCarePage(
          key: ValueKey(scope),
          repository: repo,
          scope: scope,
          currentScope: notifier,
          entryContext: entryContext,
          verifiedContact: contact,
          pickEvidence: HostCareEvidencePicker.pick,
          draftPersistence: persistence,
          textTheme: customerCareDmSansTextTheme(),
          initialTicketId: ticketId,
          initialCallbackId: callbackId,
          initialDeepLinkToken: deepLinkToken,
          intelligenceCoordinator: intelCoord,
          onOpenMarketplace: ({query, brand, category}) async {
            openCommerceShop(
              careCtx,
              initialQuery: query,
              initialBrand: brand,
              initialCategory: category,
              onReturnToSupport: () => Navigator.of(careCtx).pop(),
            );
          },
        ),
      ),
    );
    sub.close();
    notifier.dispose();
  }

  static Future<void> _push(
    BuildContext context,
    CareScope? Function() readScope,
    CareRepository? Function() readRepo,
    CareContact? Function() readContact,
    CareDraftPersistence? persistence,
    ValueNotifier<CareScope?> scopeNotifier, {
    CareContext? entryContext,
    String? ticketId,
    String? callbackId,
    String? deepLinkToken,
    CareIntelligenceCoordinator? intelligenceCoordinator,
  }) async {
    final scope = readScope();
    final repo = readRepo();
    if (scope == null || repo == null) {
      scopeNotifier.dispose();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in to access Health Tribe Customer Support.'),
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (careCtx) => CustomerCarePage(
          key: ValueKey(scope),
          repository: repo,
          scope: scope,
          currentScope: scopeNotifier,
          entryContext: entryContext,
          verifiedContact: readContact(),
          pickEvidence: HostCareEvidencePicker.pick,
          draftPersistence: persistence,
          textTheme: customerCareDmSansTextTheme(),
          initialTicketId: ticketId,
          initialCallbackId: callbackId,
          initialDeepLinkToken: deepLinkToken,
          intelligenceCoordinator: intelligenceCoordinator,
          onOpenMarketplace: ({query, brand, category}) async {
            openCommerceShop(
              careCtx,
              initialQuery: query,
              initialBrand: brand,
              initialCategory: category,
              onReturnToSupport: () => Navigator.of(careCtx).pop(),
            );
          },
        ),
      ),
    );
    scopeNotifier.dispose();
  }

  // ---- Typed helpers for each of the 17 mapped entry surfaces ----

  static Future<void> openFromSettings(BuildContext context, WidgetRef ref) =>
      open(context, ref, surface: SupportEntrySurface.settingsSupport);

  static Future<void> openFromOrderHistory(
    BuildContext context,
    WidgetRef ref, {
    String? orderId,
    String? orderNumber,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.orderHistory,
    entryContext: orderId == null
        ? null
        : CareContext(
            entityType: 'ORDER',
            entityId: orderId,
            label: orderNumber ?? 'Order $orderId',
          ),
  );

  static Future<void> openFromOrderDetails(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    String? orderNumber,
    String? status,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.orderDetails,
    entryContext: CareContext(
      entityType: 'ORDER',
      entityId: orderId,
      label: orderNumber ?? 'Order $orderId',
      status: status,
    ),
  );

  static Future<void> openFromCheckout(
    BuildContext context,
    WidgetRef ref, {
    required String checkoutSessionId,
    String? orderId,
    String? status,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.checkout,
    entryContext: CareContext(
      entityType: orderId != null && orderId.isNotEmpty ? 'ORDER' : 'PAYMENT',
      entityId: orderId != null && orderId.isNotEmpty
          ? orderId
          : checkoutSessionId,
      label: 'Checkout $checkoutSessionId',
      status: status,
    ),
  );

  static Future<void> openFromPaymentFailure(
    BuildContext context,
    WidgetRef ref, {
    required String paymentId,
    String? failureReason,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.paymentFailure,
    entryContext: CareContext(
      entityType: 'PAYMENT',
      entityId: paymentId,
      label: 'Payment $paymentId',
      status: failureReason ?? 'PAYMENT_FAILED',
    ),
  );

  static Future<void> openFromReturn(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    String? lineId,
    String? returnId,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.returnRequest,
    entryContext: CareContext(
      entityType: 'ORDER',
      entityId: orderId,
      lineId: lineId,
      label: returnId != null ? 'Return $returnId' : 'Order $orderId',
    ),
  );

  static Future<void> openFromProduct(
    BuildContext context,
    WidgetRef ref, {
    required String productId,
    String? title,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.productDetails,
    entryContext: CareContext(
      entityType: 'GENERAL',
      entityId: productId,
      label: title ?? 'Product $productId',
    ),
  );

  static Future<void> openFromWallet(
    BuildContext context,
    WidgetRef ref, {
    required String walletAccountId,
    String? transactionId,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.walletActivity,
    entryContext: CareContext(
      entityType: transactionId != null ? 'REWARD_TX' : 'WALLET',
      entityId: transactionId ?? walletAccountId,
      label: transactionId != null ? 'Reward $transactionId' : 'Wallet',
    ),
  );

  static Future<void> openFromChallenge(
    BuildContext context,
    WidgetRef ref, {
    required String challengeId,
    String? status,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.challengeDetails,
    entryContext: CareContext(
      entityType: 'CHALLENGE',
      entityId: challengeId,
      label: 'Challenge $challengeId',
      status: status,
    ),
  );

  static Future<void> openFromStepTracking(
    BuildContext context,
    WidgetRef ref, {
    required String challengeId,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.stepTracking,
    entryContext: CareContext(
      entityType: 'CHALLENGE',
      entityId: challengeId,
      label: 'Step tracking · $challengeId',
    ),
  );

  static Future<void> openFromRunningChallenge(
    BuildContext context,
    WidgetRef ref, {
    required String sessionId,
    String? status,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.runningChallenge,
    entryContext: CareContext(
      entityType: 'CHALLENGE',
      entityId: sessionId,
      label: 'Run session $sessionId',
      status: status,
    ),
  );

  static Future<void> openFromMealTracking(
    BuildContext context,
    WidgetRef ref, {
    String? entryId,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.mealTracking,
    entryContext: entryId == null
        ? null
        : CareContext(
            entityType: 'GENERAL',
            entityId: entryId,
            label: 'Meal entry $entryId',
          ),
  );

  static Future<void> openFromHealthSync(
    BuildContext context,
    WidgetRef ref, {
    String? accountId,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.healthSync,
    entryContext: CareContext(
      entityType: 'ACCOUNT',
      entityId: accountId ?? 'health-sync',
      label: 'Health Sync',
    ),
  );

  static Future<void> openFromProfile(
    BuildContext context,
    WidgetRef ref, {
    required String accountId,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.profileAccount,
    entryContext: CareContext(
      entityType: 'ACCOUNT',
      entityId: accountId,
      label: 'Account Support',
    ),
  );
}
