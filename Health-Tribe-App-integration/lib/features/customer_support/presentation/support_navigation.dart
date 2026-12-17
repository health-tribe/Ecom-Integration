import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:healthtribe_care_intelligence/healthtribe_care_intelligence.dart';
import '../../commerce/presentation/commerce_routes.dart';
import '../data/care_repository.dart';
import '../data/host_care_adapters.dart';
import '../domain/models/care_models.dart';
import '../providers/customer_support_providers.dart';
import 'care_controller.dart';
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
  /// Directly wired into existing host UI/services (`Settings`, Push, Deep Link, Commerce, Rewards, Challenges, Health, Account).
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
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ORDER',
      hostLocation:
          'lib/features/commerce/presentation/screens/order_screens.dart',
    ),
    SupportEntrySurface.orderDetails: SupportEntryContract(
      surface: SupportEntrySurface.orderDetails,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ORDER',
      hostLocation:
          'lib/features/commerce/presentation/screens/order_screens.dart',
    ),
    SupportEntrySurface.checkout: SupportEntryContract(
      surface: SupportEntrySurface.checkout,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ORDER|PAYMENT|GENERAL',
      hostLocation:
          'lib/features/commerce/presentation/screens/order_screens.dart',
    ),
    SupportEntrySurface.paymentFailure: SupportEntryContract(
      surface: SupportEntrySurface.paymentFailure,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'PAYMENT|ORDER',
      hostLocation:
          'lib/features/commerce/presentation/screens/order_screens.dart',
    ),
    SupportEntrySurface.returnRequest: SupportEntryContract(
      surface: SupportEntrySurface.returnRequest,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ORDER',
      hostLocation:
          'lib/features/commerce/presentation/screens/return_screen.dart',
    ),
    SupportEntrySurface.productDetails: SupportEntryContract(
      surface: SupportEntrySurface.productDetails,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'GENERAL',
      hostLocation:
          'lib/features/commerce/presentation/screens/product_screen.dart',
    ),
    SupportEntrySurface.walletActivity: SupportEntryContract(
      surface: SupportEntrySurface.walletActivity,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'WALLET|REWARD_TX',
      hostLocation:
          'lib/features/rewards/screens/wallet_activity_screen.dart',
    ),
    SupportEntrySurface.challengeDetails: SupportEntryContract(
      surface: SupportEntrySurface.challengeDetails,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'CHALLENGE',
      hostLocation:
          'lib/features/challenges/presentation/screens/ongoing_challenge_page.dart',
    ),
    SupportEntrySurface.stepTracking: SupportEntryContract(
      surface: SupportEntrySurface.stepTracking,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'CHALLENGE',
      hostLocation:
          'lib/features/challenges/presentation/screens/challenge_hub_page.dart',
    ),
    SupportEntrySurface.runningChallenge: SupportEntryContract(
      surface: SupportEntrySurface.runningChallenge,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'CHALLENGE',
      hostLocation:
          'lib/features/challenges/presentation/screens/run_challenge_page.dart',
    ),
    SupportEntrySurface.mealTracking: SupportEntryContract(
      surface: SupportEntrySurface.mealTracking,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'GENERAL',
      hostLocation:
          'lib/features/nutrition/presentation/screens/nutritionpage.dart',
    ),
    SupportEntrySurface.healthSync: SupportEntryContract(
      surface: SupportEntrySurface.healthSync,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ACCOUNT',
      hostLocation:
          'lib/features/health_vitals/presentation/screens/health_dashboard_screen.dart',
    ),
    SupportEntrySurface.profileAccount: SupportEntryContract(
      surface: SupportEntrySurface.profileAccount,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'ACCOUNT',
      hostLocation:
          'lib/features/settings/account/account_management_page.dart',
    ),
    SupportEntrySurface.apiErrorFallback: SupportEntryContract(
      surface: SupportEntrySurface.apiErrorFallback,
      wiringState: SupportEntryWiringState.connected,
      expectedEntityType: 'GENERAL',
      hostLocation: 'lib/shared/widgets/api_error_state.dart',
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

  static String? _clean(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  static Map<String, dynamic> _buildMetadata({
    String? orderId,
    String? orderLineId,
    String? productId,
    String? skuId,
    String? paymentId,
    String? challengeId,
    String? runSessionId,
    String? ticketId,
    String? brandId,
    String? brandName,
    String? partnerId,
    String? checkoutSessionId,
    String? returnId,
    String? surfaceName,
  }) {
    return <String, dynamic>{
      if (_clean(orderId) != null) 'order_id': _clean(orderId),
      if (_clean(orderLineId) != null) 'order_line_id': _clean(orderLineId),
      if (_clean(productId) != null) 'product_id': _clean(productId),
      if (_clean(skuId) != null) 'sku_id': _clean(skuId),
      if (_clean(paymentId) != null) 'payment_id': _clean(paymentId),
      if (_clean(challengeId) != null) 'challenge_id': _clean(challengeId),
      if (_clean(runSessionId) != null) 'run_session_id': _clean(runSessionId),
      if (_clean(ticketId) != null) 'ticket_id': _clean(ticketId),
      if (_clean(brandId) != null) 'brand_id': _clean(brandId),
      if (_clean(brandName) != null) 'brand_name': _clean(brandName),
      if (_clean(partnerId) != null) 'partner_id': _clean(partnerId),
      if (_clean(checkoutSessionId) != null)
        'checkout_session_id': _clean(checkoutSessionId),
      if (_clean(returnId) != null) 'return_id': _clean(returnId),
      if (_clean(surfaceName) != null) 'entry_surface': _clean(surfaceName),
    };
  }

  static Future<void> open(
    BuildContext context,
    WidgetRef ref, {
    required SupportEntrySurface surface,
    CareContext? entryContext,
    String? ticketId,
    String? callbackId,
    String? deepLinkToken,
    CareScreen? initialScreen,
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
      initialScreen: initialScreen,
      intelligenceCoordinator:
          intelligenceCoordinator ?? ref.read(careIntelligenceCoordinatorProvider),
    );
  }

  /// Opens Customer Support from a non-Consumer widget using [ProviderScope.containerOf].
  static Future<void> openWithContext(
    BuildContext context, {
    required SupportEntrySurface surface,
    CareContext? entryContext,
    String? ticketId,
    String? callbackId,
    String? deepLinkToken,
    CareScreen? initialScreen,
  }) async {
    ProviderContainer? container;
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } catch (_) {
      container = null;
    }
    final nav = Navigator.maybeOf(context);
    if (container == null || nav == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Sign in to access Health Tribe Customer Support.'),
        ),
      );
      return;
    }
    final scope = container.read(customerCareScopeProvider);
    final repo = container.read(customerCareRepositoryProvider);
    if (scope == null || repo == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Sign in to access Health Tribe Customer Support.'),
        ),
      );
      return;
    }
    await openFromContainer(
      nav,
      container,
      surface: surface,
      entryContext: entryContext,
      ticketId: ticketId,
      callbackId: callbackId,
      deepLinkToken: deepLinkToken,
      initialScreen: initialScreen,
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
    CareScreen? initialScreen,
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
    final intelCoord =
        intelligenceCoordinator ?? container.read(careIntelligenceCoordinatorProvider);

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
          initialScreen: initialScreen,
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
    CareScreen? initialScreen,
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
          initialScreen: initialScreen,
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

  static Future<void> openSupportHome(BuildContext context, WidgetRef ref) =>
      open(context, ref, surface: SupportEntrySurface.settingsSupport);

  static Future<void> openCallbacks(
    BuildContext context,
    WidgetRef ref, {
    CareContext? entryContext,
  }) => open(
    context,
    ref,
    surface: SupportEntrySurface.settingsSupport,
    entryContext: entryContext,
    initialScreen: CareScreen.human,
  );

  static Future<void> openFromSettings(BuildContext context, WidgetRef ref) =>
      open(context, ref, surface: SupportEntrySurface.settingsSupport);

  static Future<void> openFromOrderHistory(
    BuildContext context,
    WidgetRef ref, {
    String? orderId,
    String? orderNumber,
    String? partnerId,
    String? brandId,
    String? brandName,
  }) {
    final cleanOrderId = _clean(orderId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.orderHistory,
      initialScreen: CareScreen.orderHelp,
      entryContext: cleanOrderId == null || !isValidEntityId(cleanOrderId)
          ? null
          : CareContext(
              entityType: 'ORDER',
              entityId: cleanOrderId,
              label: _clean(orderNumber) ?? 'Order $cleanOrderId',
              partnerId: _clean(partnerId),
              metadata: _buildMetadata(
                orderId: cleanOrderId,
                partnerId: partnerId,
                brandId: brandId,
                brandName: brandName,
                surfaceName: SupportEntrySurface.orderHistory.name,
              ),
            ),
    );
  }

  static Future<void> openFromOrderDetails(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    String? orderNumber,
    String? status,
    String? partnerId,
    String? lineId,
    String? productId,
    String? skuId,
    String? brandId,
    String? brandName,
    String? paymentId,
    CareScreen? initialScreen,
  }) {
    final cleanOrderId = _clean(orderId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.orderDetails,
      initialScreen: initialScreen ?? CareScreen.orderHelp,
      entryContext: cleanOrderId == null || !isValidEntityId(cleanOrderId)
          ? null
          : CareContext(
              entityType: 'ORDER',
              entityId: cleanOrderId,
              label: _clean(orderNumber) ?? 'Order $cleanOrderId',
              status: _clean(status),
              partnerId: _clean(partnerId),
              lineId: _clean(lineId),
              metadata: _buildMetadata(
                orderId: cleanOrderId,
                orderLineId: lineId,
                productId: productId,
                skuId: skuId,
                paymentId: paymentId,
                brandId: brandId,
                brandName: brandName,
                partnerId: partnerId,
                surfaceName: SupportEntrySurface.orderDetails.name,
              ),
            ),
    );
  }

  static Future<void> openOrderHelp(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    String? orderNumber,
    String? status,
    String? partnerId,
    String? lineId,
    String? productId,
    String? skuId,
    String? brandId,
    String? brandName,
    String? paymentId,
  }) => openFromOrderDetails(
    context,
    ref,
    orderId: orderId,
    orderNumber: orderNumber,
    status: status,
    partnerId: partnerId,
    lineId: lineId,
    productId: productId,
    skuId: skuId,
    brandId: brandId,
    brandName: brandName,
    paymentId: paymentId,
  );

  static Future<void> openFromCheckout(
    BuildContext context,
    WidgetRef ref, {
    required String checkoutSessionId,
    String? orderId,
    String? paymentId,
    String? status,
    String? partnerId,
  }) {
    final cleanOrderId = _clean(orderId);
    final cleanPaymentId = _clean(paymentId);
    final cleanSessionId = _clean(checkoutSessionId);
    CareContext? ctx;
    if (cleanOrderId != null && isValidEntityId(cleanOrderId)) {
      ctx = CareContext(
        entityType: 'ORDER',
        entityId: cleanOrderId,
        label: 'Checkout · Order $cleanOrderId',
        status: _clean(status),
        partnerId: _clean(partnerId),
        metadata: _buildMetadata(
          orderId: cleanOrderId,
          paymentId: cleanPaymentId,
          partnerId: partnerId,
          checkoutSessionId: cleanSessionId,
          surfaceName: SupportEntrySurface.checkout.name,
        ),
      );
    } else if (cleanPaymentId != null && isValidEntityId(cleanPaymentId)) {
      ctx = CareContext(
        entityType: 'PAYMENT',
        entityId: cleanPaymentId,
        label: 'Checkout $cleanSessionId',
        status: _clean(status),
        partnerId: _clean(partnerId),
        metadata: _buildMetadata(
          paymentId: cleanPaymentId,
          partnerId: partnerId,
          checkoutSessionId: cleanSessionId,
          surfaceName: SupportEntrySurface.checkout.name,
        ),
      );
    } else if (cleanSessionId != null && isValidEntityId(cleanSessionId)) {
      ctx = CareContext(
        entityType: 'GENERAL',
        entityId: cleanSessionId,
        label: 'Checkout $cleanSessionId',
        status: _clean(status),
        partnerId: _clean(partnerId),
        metadata: _buildMetadata(
          partnerId: partnerId,
          checkoutSessionId: cleanSessionId,
          surfaceName: SupportEntrySurface.checkout.name,
        ),
      );
    }
    return open(
      context,
      ref,
      surface: SupportEntrySurface.checkout,
      entryContext: ctx,
    );
  }

  static Future<void> openFromPaymentFailure(
    BuildContext context,
    WidgetRef ref, {
    String? paymentId,
    String? orderId,
    String? checkoutSessionId,
    String? failureReason,
    String? partnerId,
  }) {
    final cleanPaymentId = _clean(paymentId);
    final cleanOrderId = _clean(orderId);
    final cleanSessionId = _clean(checkoutSessionId);
    CareContext? ctx;
    if (cleanPaymentId != null && isValidEntityId(cleanPaymentId)) {
      ctx = CareContext(
        entityType: 'PAYMENT',
        entityId: cleanPaymentId,
        label: 'Payment $cleanPaymentId',
        status: _clean(failureReason) ?? 'PAYMENT_FAILED',
        partnerId: _clean(partnerId),
        metadata: _buildMetadata(
          orderId: cleanOrderId,
          paymentId: cleanPaymentId,
          partnerId: partnerId,
          checkoutSessionId: cleanSessionId,
          surfaceName: SupportEntrySurface.paymentFailure.name,
        ),
      );
    } else if (cleanOrderId != null && isValidEntityId(cleanOrderId)) {
      ctx = CareContext(
        entityType: 'ORDER',
        entityId: cleanOrderId,
        label: 'Order $cleanOrderId',
        status: _clean(failureReason) ?? 'PAYMENT_FAILED',
        partnerId: _clean(partnerId),
        metadata: _buildMetadata(
          orderId: cleanOrderId,
          partnerId: partnerId,
          checkoutSessionId: cleanSessionId,
          surfaceName: SupportEntrySurface.paymentFailure.name,
        ),
      );
    } else if (cleanSessionId != null && isValidEntityId(cleanSessionId)) {
      ctx = CareContext(
        entityType: 'GENERAL',
        entityId: cleanSessionId,
        label: 'Checkout payment issue',
        status: _clean(failureReason) ?? 'PAYMENT_FAILED',
        partnerId: _clean(partnerId),
        metadata: _buildMetadata(
          partnerId: partnerId,
          checkoutSessionId: cleanSessionId,
          surfaceName: SupportEntrySurface.paymentFailure.name,
        ),
      );
    }
    return open(
      context,
      ref,
      surface: SupportEntrySurface.paymentFailure,
      entryContext: ctx,
    );
  }

  static Future<void> openPaymentDisputeHelp(
    BuildContext context,
    WidgetRef ref, {
    String? paymentId,
    String? orderId,
    String? checkoutSessionId,
    String? reason,
    String? partnerId,
  }) => openFromPaymentFailure(
    context,
    ref,
    paymentId: paymentId,
    orderId: orderId,
    checkoutSessionId: checkoutSessionId,
    failureReason: reason ?? 'PAYMENT_DISPUTE',
    partnerId: partnerId,
  );

  static Future<void> openFromReturn(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    String? lineId,
    String? returnId,
    String? productId,
    String? skuId,
    String? brandId,
    String? brandName,
    String? partnerId,
  }) {
    final cleanOrderId = _clean(orderId);
    final cleanReturnId = _clean(returnId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.returnRequest,
      initialScreen: CareScreen.orderHelp,
      entryContext: cleanOrderId == null || !isValidEntityId(cleanOrderId)
          ? null
          : CareContext(
              entityType: 'ORDER',
              entityId: cleanOrderId,
              lineId: _clean(lineId),
              partnerId: _clean(partnerId),
              label: cleanReturnId != null
                  ? 'Return $cleanReturnId'
                  : 'Order $cleanOrderId',
              metadata: _buildMetadata(
                orderId: cleanOrderId,
                orderLineId: lineId,
                productId: productId,
                skuId: skuId,
                brandId: brandId,
                brandName: brandName,
                partnerId: partnerId,
                returnId: cleanReturnId,
                surfaceName: SupportEntrySurface.returnRequest.name,
              ),
            ),
    );
  }

  static Future<void> openReturnHelp(
    BuildContext context,
    WidgetRef ref, {
    required String orderId,
    String? lineId,
    String? returnId,
    String? productId,
    String? skuId,
    String? brandId,
    String? brandName,
    String? partnerId,
  }) => openFromReturn(
    context,
    ref,
    orderId: orderId,
    lineId: lineId,
    returnId: returnId,
    productId: productId,
    skuId: skuId,
    brandId: brandId,
    brandName: brandName,
    partnerId: partnerId,
  );

  static Future<void> openFromProduct(
    BuildContext context,
    WidgetRef ref, {
    required String productId,
    String? title,
    String? skuId,
    String? brandId,
    String? brandName,
    String? partnerId,
    CareScreen? initialScreen,
  }) {
    final cleanProductId = _clean(productId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.productDetails,
      initialScreen: initialScreen,
      entryContext: cleanProductId == null || !isValidEntityId(cleanProductId)
          ? null
          : CareContext(
              entityType: 'GENERAL',
              entityId: cleanProductId,
              label: _clean(title) ?? 'Product $cleanProductId',
              partnerId: _clean(partnerId),
              metadata: _buildMetadata(
                productId: cleanProductId,
                skuId: skuId,
                brandId: brandId,
                brandName: brandName,
                partnerId: partnerId,
                surfaceName: SupportEntrySurface.productDetails.name,
              ),
            ),
    );
  }

  static Future<void> openProductSafetyOrDamageHelp(
    BuildContext context,
    WidgetRef ref, {
    required String productId,
    String? title,
    String? skuId,
    String? brandId,
    String? brandName,
    String? partnerId,
    bool safetyUrgent = false,
  }) => openFromProduct(
    context,
    ref,
    productId: productId,
    title: title,
    skuId: skuId,
    brandId: brandId,
    brandName: brandName,
    partnerId: partnerId,
    initialScreen: safetyUrgent ? CareScreen.safety : CareScreen.categories,
  );

  static Future<void> openFromWallet(
    BuildContext context,
    WidgetRef ref, {
    required String walletAccountId,
    String? transactionId,
  }) {
    final cleanTx = _clean(transactionId);
    final cleanAccount = _clean(walletAccountId);
    CareContext? ctx;
    if (cleanTx != null && isValidEntityId(cleanTx)) {
      ctx = CareContext(
        entityType: 'REWARD_TX',
        entityId: cleanTx,
        label: 'Reward $cleanTx',
        metadata: _buildMetadata(
          surfaceName: SupportEntrySurface.walletActivity.name,
        ),
      );
    } else if (cleanAccount != null && isValidEntityId(cleanAccount)) {
      ctx = CareContext(
        entityType: 'WALLET',
        entityId: cleanAccount,
        label: 'Wallet',
        metadata: _buildMetadata(
          surfaceName: SupportEntrySurface.walletActivity.name,
        ),
      );
    }
    return open(
      context,
      ref,
      surface: SupportEntrySurface.walletActivity,
      entryContext: ctx,
    );
  }

  static Future<void> openRewardsHelp(
    BuildContext context,
    WidgetRef ref, {
    required String walletAccountId,
    String? transactionId,
  }) => openFromWallet(
    context,
    ref,
    walletAccountId: walletAccountId,
    transactionId: transactionId,
  );

  static Future<void> openFromChallenge(
    BuildContext context,
    WidgetRef ref, {
    required String challengeId,
    String? status,
    String? title,
  }) {
    final cleanId = _clean(challengeId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.challengeDetails,
      entryContext: cleanId == null || !isValidEntityId(cleanId)
          ? null
          : CareContext(
              entityType: 'CHALLENGE',
              entityId: cleanId,
              label: _clean(title) ?? 'Challenge $cleanId',
              status: _clean(status),
              metadata: _buildMetadata(
                challengeId: cleanId,
                surfaceName: SupportEntrySurface.challengeDetails.name,
              ),
            ),
    );
  }

  static Future<void> openFromStepTracking(
    BuildContext context,
    WidgetRef ref, {
    required String challengeId,
    String? title,
  }) {
    final cleanId = _clean(challengeId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.stepTracking,
      entryContext: cleanId == null || !isValidEntityId(cleanId)
          ? null
          : CareContext(
              entityType: 'CHALLENGE',
              entityId: cleanId,
              label: _clean(title) ?? 'Step tracking · $cleanId',
              metadata: _buildMetadata(
                challengeId: cleanId,
                surfaceName: SupportEntrySurface.stepTracking.name,
              ),
            ),
    );
  }

  static Future<void> openFromRunningChallenge(
    BuildContext context,
    WidgetRef ref, {
    required String sessionId,
    String? challengeId,
    String? status,
  }) {
    final cleanChallengeId = _clean(challengeId);
    final validChallengeId =
        cleanChallengeId != null && isValidEntityId(cleanChallengeId)
            ? cleanChallengeId
            : null;
    final cleanSessionId = _clean(sessionId);
    final validSessionId =
        cleanSessionId != null && isValidEntityId(cleanSessionId)
            ? cleanSessionId
            : null;

    // Never fabricate challenge_id for a general (non-challenge) run session.
    CareContext? resolvedContext;
    if (validChallengeId != null) {
      resolvedContext = CareContext(
        entityType: 'CHALLENGE',
        entityId: validChallengeId,
        label: 'Running challenge $validChallengeId',
        status: _clean(status),
        metadata: _buildMetadata(
          challengeId: validChallengeId,
          runSessionId: validSessionId,
          surfaceName: SupportEntrySurface.runningChallenge.name,
        ),
      );
    } else if (validSessionId != null) {
      resolvedContext = CareContext(
        entityType: 'GENERAL',
        entityId: validSessionId,
        label: 'Run session $validSessionId',
        status: _clean(status),
        metadata: _buildMetadata(
          runSessionId: validSessionId,
          surfaceName: SupportEntrySurface.runningChallenge.name,
        ),
      );
    }

    return open(
      context,
      ref,
      surface: SupportEntrySurface.runningChallenge,
      entryContext: resolvedContext,
    );
  }

  /// Opens Running support without blindly binding to the latest run when multiple
  /// sessions exist. Prompts the user to select the specific run or opt into general
  /// running help; cancelling the sheet aborts navigation safely.
  static Future<void> openFromRunningSessionSelection(
    BuildContext context,
    WidgetRef ref, {
    required List<({String id, String label, String subtitle})> sessions,
    String? challengeId,
    String? status,
  }) async {
    if (sessions.isEmpty) {
      await openFromRunningChallenge(
        context,
        ref,
        sessionId: '',
        challengeId: challengeId,
        status: status,
      );
      return;
    }
    if (sessions.length == 1) {
      await openFromRunningChallenge(
        context,
        ref,
        sessionId: sessions.single.id,
        challengeId: challengeId,
        status: status,
      );
      return;
    }

    final selection = await showModalBottomSheet<({bool general, String? sessionId})>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select a run session for support',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final s in sessions.reversed)
                      ListTile(
                        title: Text(s.label),
                        subtitle: Text(s.subtitle),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(ctx).pop((general: false, sessionId: s.id)),
                      ),
                    ListTile(
                      leading: const Icon(Icons.support_agent_outlined),
                      title: const Text('General running help (no specific run)'),
                      onTap: () => Navigator.of(ctx).pop((general: true, sessionId: null)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (selection == null || !context.mounted) return;
    await openFromRunningChallenge(
      context,
      ref,
      sessionId: selection.general ? '' : (selection.sessionId ?? ''),
      challengeId: challengeId,
      status: status,
    );
  }

  static Future<void> openFromMealTracking(
    BuildContext context,
    WidgetRef ref, {
    String? entryId,
  }) {
    final cleanEntryId = _clean(entryId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.mealTracking,
      entryContext: cleanEntryId == null || !isValidEntityId(cleanEntryId)
          ? null
          : CareContext(
              entityType: 'GENERAL',
              entityId: cleanEntryId,
              label: 'Meal entry $cleanEntryId',
              metadata: _buildMetadata(
                surfaceName: SupportEntrySurface.mealTracking.name,
              ),
            ),
    );
  }

  static Future<void> openFromHealthSync(
    BuildContext context,
    WidgetRef ref, {
    String? accountId,
  }) {
    final cleanAccount = _clean(accountId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.healthSync,
      entryContext: cleanAccount == null || !isValidEntityId(cleanAccount)
          ? null
          : CareContext(
              entityType: 'ACCOUNT',
              entityId: cleanAccount,
              label: 'Health Sync',
              metadata: _buildMetadata(
                surfaceName: SupportEntrySurface.healthSync.name,
              ),
            ),
    );
  }

  static Future<void> openFromProfile(
    BuildContext context,
    WidgetRef ref, {
    required String accountId,
  }) {
    final cleanAccount = _clean(accountId);
    return open(
      context,
      ref,
      surface: SupportEntrySurface.profileAccount,
      entryContext: cleanAccount == null || !isValidEntityId(cleanAccount)
          ? null
          : CareContext(
              entityType: 'ACCOUNT',
              entityId: cleanAccount,
              label: 'Account Support',
              metadata: _buildMetadata(
                surfaceName: SupportEntrySurface.profileAccount.name,
              ),
            ),
    );
  }
}
