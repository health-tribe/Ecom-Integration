import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/core/services/notification_action_coordinator.dart';
import 'package:health_tribe_app/features/auth/domain/auth_controller.dart';
import 'package:health_tribe_app/features/auth/domain/auth_state.dart';
import 'package:health_tribe_app/features/commerce/data/models/cart_quote.dart';
import 'package:health_tribe_app/features/commerce/data/models/commerce_models.dart';
import 'package:health_tribe_app/features/commerce/data/models/delivery_address.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/commerce_repository.dart';
import 'package:health_tribe_app/features/commerce/data/repositories/delivery_address_repository.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/order_screens.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/product_screen.dart';
import 'package:health_tribe_app/features/commerce/presentation/screens/return_screen.dart';
import 'package:health_tribe_app/features/commerce/providers/commerce_provider.dart';
import 'package:health_tribe_app/features/customer_support/data/api_care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/care_repository.dart';
import 'package:health_tribe_app/features/customer_support/data/host_care_adapters.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/care_theme.dart';
import 'package:health_tribe_app/features/customer_support/presentation/customer_care_page.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/customer_support/providers/customer_support_providers.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/screens/wallet_activity_screen.dart';
import 'package:health_tribe_app/features/settings/account/account_management_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/settings_page.dart';
import 'package:health_tribe_app/shared/widgets/api_error_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthNotifier extends AuthController {
  _FakeAuthNotifier(this._initial);
  final AuthState _initial;

  @override
  AuthState build() => _initial;
}

class _FakeAuthProvider extends AuthProvider {
  _FakeAuthProvider({this.fakeProfile, this.fakePhone = ''});
  final Map<String, dynamic>? fakeProfile;
  final String fakePhone;

  @override
  Map<String, dynamic>? get profile => fakeProfile;

  @override
  String get phoneNumber => fakePhone;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'selected_language_code': 'en'});
  });

  test(
    'HostCareTransport enforces explicit HTTP method & OpenAPI route templates and blocks traversal (CARE-03)',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:8765'));
      final transport = HostCareTransport(dio);
      for (final forbiddenGet in const [
        '/api/v1/support/admin/tickets',
        '/api/v1/support/internal/events/ingest',
        '/api/v1/support/partners/partner-1/cases',
        '/api/commerce/orders',
        '/api/v1/support/customer/self-service/check', // POST only!
        '/api/v1/support/customer/unknown-route',
        '/api/v1/support/customer/../admin/tickets',
        '/api/v1/support/customer/%2e%2e/admin/tickets',
        '/api/v1/support/customer/tickets?inject=1',
      ]) {
        await expectLater(
          transport.get(forbiddenGet),
          throwsA(
            isA<CareException>().having(
              (e) => e.code,
              'code',
              'FORBIDDEN_ROUTE',
            ),
          ),
        );
      }
      for (final forbiddenPost in const [
        '/api/v1/support/customer/bootstrap', // GET only!
        '/api/v1/support/customer/tickets/bad%2f../dispute',
        '/api/v1/support/admin/tickets/t1/transition',
      ]) {
        await expectLater(
          transport.post(forbiddenPost),
          throwsA(
            isA<CareException>().having(
              (e) => e.code,
              'code',
              'FORBIDDEN_ROUTE',
            ),
          ),
        );
      }
    },
  );

  test(
    'HostCareSignedUploader enforces trusted origins, disables redirects, checks object_key & strips Auth (CARE-02)',
    () async {
      final bareDio = Dio();
      final capturedHeaders = <String, dynamic>{};
      var followRedirects = true;
      bareDio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            capturedHeaders.addAll(options.headers);
            followRedirects = options.followRedirects;
            if (options.uri.path.contains('redirect-me')) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(requestOptions: options, statusCode: 302),
                  type: DioExceptionType.badResponse,
                ),
              );
              return;
            }
            handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: 'ok'),
            );
          },
        ),
      );
      final uploader = HostCareSignedUploader(bareDio: bareDio);
      final file = CareEvidenceFile(
        name: 'receipt.png',
        mimeType: 'image/png',
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2]),
      );

      // Arbitrary untrusted HTTPS origin AND remote HTTP must BOTH fail closed!
      for (final badUrl in const [
        'https://evil-storage.example.com/upload',
        'http://evil-storage.example.com/upload',
        'https://storage.healthtribe.co.in:8443/upload',
        'https://storage.healthtribe.co.in/../secret',
      ]) {
        await expectLater(
          uploader.upload({'upload_url': badUrl, 'method': 'PUT'}, file),
          throwsA(
            isA<CareException>().having((e) => e.code, 'code', 'UNSAFE_ORIGIN'),
          ),
        );
      }

      // Mismatched object_key must fail closed
      await expectLater(
        uploader.upload({
          'upload_url': 'https://storage.healthtribe.co.in/presigned/other-obj',
          'object_key': 'presigned/obj-1',
          'method': 'PUT',
        }, file),
        throwsA(
          isA<CareException>().having((e) => e.code, 'code', 'UNSAFE_ORIGIN'),
        ),
      );

      // Redirect response blocked explicitly with UNSAFE_REDIRECT
      await expectLater(
        uploader.upload({
          'upload_url': 'https://storage.healthtribe.co.in/redirect-me',
          'method': 'PUT',
        }, file),
        throwsA(
          isA<CareException>().having((e) => e.code, 'code', 'UNSAFE_REDIRECT'),
        ),
      );

      // Trusted host succeeds while stripping Authorization & Cookie and disabling redirects
      await uploader.upload({
        'upload_url': 'https://storage.healthtribe.co.in/presigned/obj-1',
        'object_key': 'presigned/obj-1',
        'method': 'PUT',
        'headers': {
          'Authorization': 'Bearer leak-attempt',
          'Cookie': 'session=secret',
          'x-amz-acl': 'private',
        },
      }, file);
      expect(followRedirects, isFalse);
      final keys = capturedHeaders.keys.map((k) => k.toLowerCase()).toSet();
      expect(keys, isNot(contains('authorization')));
      expect(keys, isNot(contains('cookie')));
    },
  );

  test(
    'customerCareScopeProvider fails closed without authenticated user & rotates on account switch',
    () {
      final containerA = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(
            () => _FakeAuthNotifier(const Unauthenticated()),
          ),
        ],
      );
      addTearDown(containerA.dispose);
      expect(containerA.read(customerCareScopeProvider), isNull);
      expect(containerA.read(customerCareRepositoryProvider), isNull);

      DioClient.instance.setAuthSession(accountId: 'cust-host-1');
      final containerB = ProviderContainer(
        overrides: [
          dioProvider.overrideWithValue(
            Dio(BaseOptions(baseUrl: 'https://api.healthtribe.co.in')),
          ),
          authControllerProvider.overrideWith(
            () => _FakeAuthNotifier(
              Authenticated(
                userId: 'cust-host-1',
                expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
              ),
            ),
          ),
        ],
      );
      addTearDown(containerB.dispose);
      final s1 = containerB.read(customerCareScopeProvider);
      expect(s1, isNotNull);
      expect(s1!.accountId, 'cust-host-1');
      expect(containerB.read(customerCareRepositoryProvider), isNotNull);
    },
  );

  test(
    'All 17 contextual entry surfaces are connected and wired to host screens (CARE-04)',
    () {
      expect(SupportEntrySurface.values.length, 17);
      expect(CustomerSupportNavigator.entryContracts.length, 17);
      final connected = CustomerSupportNavigator.entryContracts.values
          .where((c) => c.wiringState == SupportEntryWiringState.connected)
          .map((c) => c.surface)
          .toSet();
      expect(connected, SupportEntrySurface.values.toSet());
      expect(CustomerSupportNavigator.isValidEntityId('ord-123_a'), isTrue);
      expect(CustomerSupportNavigator.isValidEntityId('../admin'), isFalse);
    },
  );

  test(
    'customerCareVerifiedContactProvider never synthesizes client cref fallback (CARE-01)',
    () {
      final authState = Authenticated(
        userId: 'cust-1',
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );
      final cNoBackendRef = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(
            () => _FakeAuthNotifier(authState),
          ),
          authProvider.overrideWith(
            (ref) => _FakeAuthProvider(
              fakeProfile: const {'phone': '+919876543210'},
              fakePhone: '+919876543210',
            ),
          ),
        ],
      );
      addTearDown(cNoBackendRef.dispose);
      expect(cNoBackendRef.read(customerCareVerifiedContactProvider), isNull);

      final cBackendRef = ProviderContainer(
        overrides: [
          authControllerProvider.overrideWith(
            () => _FakeAuthNotifier(authState),
          ),
          authProvider.overrideWith(
            (ref) => _FakeAuthProvider(
              fakeProfile: const {
                'contact_ref': 'cref_backend_verified_99',
                'phone': '+919876543210',
              },
              fakePhone: '+919876543210',
            ),
          ),
        ],
      );
      addTearDown(cBackendRef.dispose);
      final contact = cBackendRef.read(customerCareVerifiedContactProvider);
      expect(contact, isNotNull);
      expect(contact!.reference, 'cref_backend_verified_99');
      expect(contact.maskedNumber, '•••• 3210');
    },
  );

  test(
    'CareTheme enforces Figma brand tokens without mutating base theme (CARE-06)',
    () {
      final themed = CareTheme.of(ThemeData.light());
      expect(CareTheme.primary, const Color(0xFF14AE5C));
      expect(CareTheme.buttonTextSize, 22.0);
      expect(CareTheme.buttonRadius, 20.0);
      expect(themed.colorScheme.primary, const Color(0xFF14AE5C));
      final textStyle = themed.filledButtonTheme.style?.textStyle?.resolve({});
      expect(textStyle?.fontSize, 22.0);
      expect(textStyle?.fontWeight, FontWeight.w700);
    },
  );

  testWidgets(
    'Settings Support fails closed cleanly when unauthenticated (zero demo fallback)',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(
              () => _FakeAuthNotifier(const Unauthenticated()),
            ),
          ],
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Support'));
      await tester.tap(find.text('Support'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sign in to access Health Tribe Customer Support.'),
        findsOneWidget,
      );
      expect(find.text('DEMO · synthetic data only'), findsNothing);
    },
  );

  test(
    'NotificationActionCoordinator clears queued support actions across account switch',
    () async {
      NotificationActionCoordinator.setAuthState(
        isAuthenticated: true,
        accountId: 'cust-1',
      );
      NotificationActionCoordinator.handleAction(
        actionId: 'open_support_ticket',
        data: {'ticket_id': 'tick-1'},
        notificationId: CustomerSupportNavigator.notificationIdRangeStart + 1,
      );
      NotificationActionCoordinator.setAuthState(
        isAuthenticated: true,
        accountId: 'cust-2',
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('ht_notification_pending_action_v2'), isNull);
    },
  );

  test('ApiCareRepository.createTicket forwards authoritative attribution without fabricating missing IDs', () async {
    final fake = _RecordingCareTransport();
    final repo = ApiCareRepository(transport: fake);
    const cat = CareCategory(
      id: 'cat-dmg',
      code: 'DAMAGED',
      label: 'Damaged product',
      domain: 'PRODUCT',
    );
    await repo.createTicket(
      CareTicketDraft(
        category: cat,
        description: 'Seal broken on delivery',
        idempotencyKey: 'idem-attr-1',
        context: const CareContext(
          entityType: 'ORDER',
          entityId: 'ord-forme-1',
          partnerId: 'partner-forme',
          lineId: 'oi-1',
          metadata: {
            'order_id': 'ord-forme-1',
            'order_line_id': 'oi-1',
            'product_id': 'prod-forme-bcaa',
            'sku_id': 'DEMO_FORME_BCAA_CL_300G',
            'brand_id': 'DEMO_FORME',
            'brand_name': 'FORME Nutrition',
            'partner_id': 'partner-forme',
          },
        ),
      ),
    );
    final body = fake.lastBody!;
    expect(body['entity_links'], [
      {
        'entity_type': 'ORDER',
        'entity_id': 'ord-forme-1',
        'partner_id': 'partner-forme',
        'line_id': 'oi-1',
      },
    ]);
    final meta = body['metadata'] as Map<String, dynamic>;
    final attr = meta['context_attribution'] as Map<String, dynamic>;
    expect(attr['order_id'], 'ord-forme-1');
    expect(attr['order_line_id'], 'oi-1');
    expect(attr['product_id'], 'prod-forme-bcaa');
    expect(attr['sku_id'], 'DEMO_FORME_BCAA_CL_300G');
    expect(attr['brand_id'], 'DEMO_FORME');
    expect(attr['partner_id'], 'partner-forme');
    expect(attr.containsKey('payment_id'), isFalse);
    expect(attr.containsKey('challenge_id'), isFalse);
  });

  testWidgets(
    'Host screens expose non-intrusive Customer Support entry points & preserve Report a Bug',
    (tester) async {
      final fakeCare = _RecordingCareRepository();
      final authState = Authenticated(
        userId: 'cust-demo-1',
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );
      final order = OrderSummary(
        id: 'ord-forme-99',
        number: 'HT-QA-1099',
        status: 'CONFIRMED',
        label: 'Confirmed',
        paid: 129900,
        savings: 20000,
        placedAt: DateTime(2026, 12, 17),
        partnerId: 'partner-forme',
        paymentId: 'pay_qa_99',
        items: const [
          OrderLine(
            id: 'oi-1',
            title: 'FORME BCAA',
            variant: 'Citrus Lime · 300g',
            quantity: 1,
            unitPrice: 129900,
            productId: 'prod-forme-bcaa',
            skuId: 'DEMO_FORME_BCAA_CL_300G',
            brandId: 'DEMO_FORME',
            brandName: 'FORME Nutrition',
            partnerId: 'partner-forme',
          ),
        ],
      );
      const prod = Product(
        id: 'prod-forme-bcaa',
        title: 'FORME BCAA',
        brand: 'FORME Nutrition',
        brandId: 'DEMO_FORME',
        partnerId: 'partner-forme',
        images: [],
        sections: {},
        listings: [
          Listing(
            'lst-bcaa-1',
            'Citrus Lime · 300g',
            129900,
            149900,
            5,
            0,
            skuId: 'DEMO_FORME_BCAA_CL_300G',
          ),
        ],
      );
      final stubCommerce = _StubCommerceRepository(order, product: prod);
      final overrides = [
        authControllerProvider.overrideWith(() => _FakeAuthNotifier(authState)),
        customerCareRepositoryProvider.overrideWithValue(fakeCare),
        customerCareScopeProvider.overrideWithValue(const CareScope('cust-demo-1', 1)),
        customerCareVerifiedContactProvider.overrideWithValue(
          const CareContact(reference: 'cref-demo-1', maskedNumber: '•••• 4821'),
        ),
        commerceRepositoryProvider.overrideWithValue(stubCommerce),
        deliveryAddressRepositoryProvider.overrideWith(
          (ref) => HiveDeliveryAddressRepository(
            ref.read(deliveryAddressProvider.notifier),
            null,
          ),
        ),
        deliveryAddressProvider.overrideWith((_) => DeliveryAddressNotifier()),
      ];

      // 1. Settings preserves Report a Bug alongside Support
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-settings'),
          overrides: overrides,
          child: const MaterialApp(home: SettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Support'), findsOneWidget);
      expect(find.text('Report a Bug'), findsOneWidget);

      // 2. ApiErrorState preserves Report button & adds Get Support -> opens CustomerCarePage
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-api-error'),
          overrides: overrides,
          child: const MaterialApp(
            home: Scaffold(
              body: ApiErrorState(
                apiEndpoint: '/api/commerce/orders',
                errorMessage: 'Timeout',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Get Support'), findsOneWidget);
      await tester.tap(find.text('Get Support'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerCarePage), findsOneWidget);

      // 3. CheckoutScreen (failed payment) passes payment_id & opens CustomerCarePage
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-checkout-fail'),
          overrides: overrides,
          child: MaterialApp(
            home: CheckoutScreen(
              initial: const CheckoutSession(
                'chk-fail-1',
                CheckoutStatus.failed,
                paymentOrderId: 'order_QA_fail1',
                paymentStatus: 'FAILED',
                paymentFailureReason: 'UPI declined',
              ),
              openHistory: () {},
              openOrder: (_) {},
              shop: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Payment help & dispute'), findsOneWidget);
      await tester.ensureVisible(find.text('Payment help & dispute'));
      await tester.tap(find.text('Payment help & dispute'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerCarePage), findsOneWidget);
      final page = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(page.entryContext?.entityType, 'PAYMENT');
      expect(page.entryContext?.entityId, 'order_QA_fail1');
      expect(page.entryContext?.metadata['checkout_session_id'], 'chk-fail-1');

      // 4. OrderDetailScreen passes authoritative order_id, order_line_id, sku_id, partner_id
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-order-detail'),
          overrides: overrides,
          child: MaterialApp(
            home: OrderDetailScreen(
              repository: stubCommerce,
              id: order.id,
              seed: order,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Order support'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerCarePage), findsOneWidget);
      final orderPage = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(orderPage.entryContext?.entityType, 'ORDER');
      expect(orderPage.entryContext?.entityId, 'ord-forme-99');
      expect(orderPage.entryContext?.partnerId, 'partner-forme');
      expect(orderPage.entryContext?.lineId, 'oi-1');
      expect(orderPage.entryContext?.metadata['sku_id'], 'DEMO_FORME_BCAA_CL_300G');
      expect(orderPage.entryContext?.metadata['payment_id'], 'pay_qa_99');

      // 5. ProductScreen passes SKU, brand, partner & urgent safety route
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-product'),
          overrides: overrides,
          child: MaterialApp(
            home: ProductScreen(
              id: prod.id,
              openCart: () {},
              openShop: () {},
              openChallenge: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final safetyBtn = find.byTooltip('Report safety or damaged product');
      expect(safetyBtn, findsOneWidget);
      await tester.drag(find.byType(ListView).first, const Offset(0, -350));
      await tester.pumpAndSettle();
      await tester.tap(safetyBtn);
      await tester.pumpAndSettle();
      expect(find.byType(CustomerCarePage), findsOneWidget);
      final prodPage = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(prodPage.entryContext?.entityType, 'GENERAL');
      expect(prodPage.entryContext?.entityId, 'prod-forme-bcaa');
      expect(prodPage.entryContext?.partnerId, 'partner-forme');
      expect(prodPage.entryContext?.metadata['sku_id'], 'DEMO_FORME_BCAA_CL_300G');
      expect(prodPage.entryContext?.metadata['brand_id'], 'DEMO_FORME');

      // 6. WalletActivityScreen & AccountManagementPage expose support icon
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-wallet'),
          overrides: overrides,
          child: const MaterialApp(
            home: WalletActivityScreen(coin: WalletCoin.silver),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byTooltip('Wallet & rewards support'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-account'),
          overrides: overrides,
          child: const MaterialApp(home: AccountManagementPage()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byTooltip('Account support'), findsOneWidget);
    },
  );

  testWidgets(
    'OrderHistoryScreen explicit multi-order/line selection avoids silent latest binding & general vs challenge run attribution',
    (tester) async {
      final order1 = OrderSummary(
        id: 'ord-hist-1',
        number: 'HT-1001',
        status: 'DELIVERED',
        label: 'Delivered',
        items: const [
          OrderLine(
            id: 'ln-h1',
            title: 'Cocoa Protein',
            variant: '500g',
            quantity: 1,
            unitPrice: 129900,
            productId: 'prod-cocoa',
            skuId: 'sku-cocoa',
            brandId: 'BRAND_HT',
            brandName: 'HealthTribe',
            partnerId: 'partner-1',
          ),
        ],
        paid: 129900,
        savings: 0,
        placedAt: DateTime(2026, 12, 16, 10),
        partnerId: 'partner-1',
      );
      final order2 = OrderSummary(
        id: 'ord-hist-2',
        number: 'HT-2002',
        status: 'SHIPPED',
        label: 'Shipped',
        items: const [
          OrderLine(
            id: 'ln-h2-a',
            title: 'Glass Sipper',
            variant: '500ml',
            quantity: 1,
            unitPrice: 30000,
            productId: 'prod-sipper',
            skuId: 'sku-sipper',
            brandId: 'BRAND_HT',
            brandName: 'HealthTribe',
            partnerId: 'partner-1',
          ),
          OrderLine(
            id: 'ln-h2-b',
            title: 'FORME BCAA',
            variant: '300g',
            quantity: 1,
            unitPrice: 119900,
            productId: 'DEMO_FORME_BCAA',
            skuId: 'DEMO_FORME_BCAA_CL_300G',
            brandId: 'DEMO_FORME',
            brandName: 'FORME Nutrition',
            partnerId: 'partner-forme',
          ),
        ],
        paid: 149900,
        savings: 0,
        placedAt: DateTime(2026, 12, 17, 9),
        partnerIds: const ['partner-1', 'partner-forme'],
        isMultiPartner: true,
      );

      final repo = _RecordingCareRepository();
      final emptyOrderRepo = _StubCommerceRepository(order1, ordersList: const []);
      final singleOrderRepo = _StubCommerceRepository(order1, ordersList: [order1]);
      final multiOrderRepo = _StubCommerceRepository(order1, ordersList: [order1, order2]);

      List<Override> makeOverrides(CommerceRepository cr) => [
        customerCareScopeProvider.overrideWithValue(const CareScope('cust-demo-1', 1)),
        customerCareRepositoryProvider.overrideWithValue(repo),
        customerCareVerifiedContactProvider.overrideWithValue(null),
        commerceRepositoryProvider.overrideWithValue(cr),
      ];

      // 0 orders -> opens CustomerCarePage with null entryContext (no fabricated order_id)
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-hist-empty'),
          overrides: makeOverrides(emptyOrderRepo),
          child: MaterialApp(home: OrderHistoryScreen(repository: emptyOrderRepo, shop: () {})),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Order support'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerCarePage), findsOneWidget);
      expect(tester.widget<CustomerCarePage>(find.byType(CustomerCarePage)).entryContext, isNull);

      // 1 order -> directly attaches that single authoritative order without sheet
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-hist-one'),
          overrides: makeOverrides(singleOrderRepo),
          child: MaterialApp(home: OrderHistoryScreen(repository: singleOrderRepo, shop: () {})),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Order support'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerCarePage), findsOneWidget);
      expect(tester.widget<CustomerCarePage>(find.byType(CustomerCarePage)).entryContext?.entityId, 'ord-hist-1');

      final overrides = makeOverrides(multiOrderRepo);

      // 1. Multiple orders: tapping Order support must open explicit picker sheet instead of silently attaching order1
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-hist-multi'),
          overrides: overrides,
          child: MaterialApp(home: OrderHistoryScreen(repository: multiOrderRepo, shop: () {})),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Order support'));
      await tester.pumpAndSettle();
      expect(find.text('Select an order for support'), findsOneWidget);
      expect(find.byType(CustomerCarePage), findsNothing);

      // Pick the 2nd order (multi-partner), then pick the 2nd line item (FORME BCAA)
      await tester.tap(find.byKey(const ValueKey('order-support-pick-ord-hist-2')));
      await tester.pumpAndSettle();
      expect(find.text('Select item in #HT-2002'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('order-line-pick-ln-h2-b')));
      await tester.pumpAndSettle();

      expect(find.byType(CustomerCarePage), findsOneWidget);
      final carePage = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(carePage.entryContext?.entityType, 'ORDER');
      expect(carePage.entryContext?.entityId, 'ord-hist-2');
      expect(carePage.entryContext?.lineId, 'ln-h2-b');
      expect(carePage.entryContext?.partnerId, 'partner-forme');
      expect(carePage.entryContext?.metadata['sku_id'], 'DEMO_FORME_BCAA_CL_300G');
      expect(carePage.entryContext?.metadata['brand_id'], 'DEMO_FORME');

      // 2. General run vs challenge-qualified run attribution
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-run-ctx'),
          overrides: overrides,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Column(
                  children: [
                    ElevatedButton(
                      key: const ValueKey('btn-general-run'),
                      onPressed: () => CustomerSupportNavigator.openFromRunningChallenge(
                        context,
                        ref,
                        sessionId: 'run-sess-42',
                        challengeId: null,
                        status: 'GENERAL_RUN',
                      ),
                      child: const Text('General Run'),
                    ),
                    ElevatedButton(
                      key: const ValueKey('btn-qualified-run'),
                      onPressed: () => CustomerSupportNavigator.openFromRunningChallenge(
                        context,
                        ref,
                        sessionId: 'run-sess-42',
                        challengeId: 'local_run_your_way',
                        status: 'ACTIVE',
                      ),
                      child: const Text('Qualified Run'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('btn-general-run')));
      await tester.pumpAndSettle();
      final genCare = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(genCare.entryContext?.entityType, 'GENERAL');
      expect(genCare.entryContext?.entityId, 'run-sess-42');
      expect(genCare.entryContext?.metadata.containsKey('challenge_id'), isFalse);
      expect(genCare.entryContext?.metadata['run_session_id'], 'run-sess-42');

      Navigator.of(tester.element(find.byType(CustomerCarePage))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn-qualified-run')));
      await tester.pumpAndSettle();
      final chgCare = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(chgCare.entryContext?.entityType, 'CHALLENGE');
      expect(chgCare.entryContext?.entityId, 'local_run_your_way');
      expect(chgCare.entryContext?.metadata['challenge_id'], 'local_run_your_way');
      expect(chgCare.entryContext?.metadata['run_session_id'], 'run-sess-42');

      // 3. Multiple general runs MUST prompt explicit selection instead of blindly picking latest
      Navigator.of(tester.element(find.byType(CustomerCarePage))).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('scope-multi-run-picker'),
          overrides: overrides,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: ElevatedButton(
                  key: const ValueKey('btn-multi-run'),
                  onPressed: () => CustomerSupportNavigator.openFromRunningSessionSelection(
                    context,
                    ref,
                    sessions: const [
                      (id: 'run-old-1', label: '2.10 km run (14m)', subtitle: '2026-12-15'),
                      (id: 'run-latest-2', label: '5.00 km run (29m)', subtitle: '2026-12-17'),
                    ],
                    challengeId: null,
                    status: 'GENERAL_RUN',
                  ),
                  child: const Text('Multi Run'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('btn-multi-run')));
      await tester.pumpAndSettle();
      expect(find.text('Select a run session for support'), findsOneWidget);
      await tester.tap(find.text('2.10 km run (14m)'));
      await tester.pumpAndSettle();
      final pickedRunCare = tester.widget<CustomerCarePage>(find.byType(CustomerCarePage));
      expect(pickedRunCare.entryContext?.entityType, 'GENERAL');
      expect(pickedRunCare.entryContext?.entityId, 'run-old-1');
      expect(pickedRunCare.entryContext?.metadata['run_session_id'], 'run-old-1');
      expect(pickedRunCare.entryContext?.metadata.containsKey('challenge_id'), isFalse);
    },
  );
}

class _RecordingCareTransport implements CareTransport {
  Map<String, dynamic>? lastBody;

  @override
  Future<Object?> get(String path, {Json? query}) async => const <String, dynamic>{};

  @override
  Future<Object?> post(String path, {Json? body}) async {
    lastBody = body;
    return {
      'id': 't-rec-1',
      'ticket_number': 'HT-REC-1',
      'domain_category': 'PRODUCT',
      'subject': 'Damaged product',
      'status_label': 'Received',
      'status': 'NEW',
      'updated_at': '2026-12-17T00:00:00Z',
      'row_version': 1,
      'entity_links': [],
    };
  }
}

class _RecordingCareRepository implements CareRepository {
  @override
  bool get isDemo => false;

  @override
  Future<CareBootstrap> bootstrap({bool requireLiveOrders = false}) async =>
      const CareBootstrap(
        orderContextAvailable: true,
        orderlessIntakeSupported: true,
        activeTicketCount: 0,
        recentOrders: [],
      );

  @override
  Future<CareCapabilities> capabilities({bool isSafetyUrgent = false}) async =>
      const CareCapabilities(callbackEnabled: true);

  @override
  Future<List<CareCategory>> categories() async => const [
        CareCategory(
          id: 'cat-safety',
          code: 'FOOD_SAFETY',
          label: 'Food safety',
          domain: 'FOOD_SAFETY',
          isSafetyCritical: true,
        ),
      ];

  @override
  Future<List<CareContext>> contexts({String? domain, String? entityType}) async =>
      const [];

  @override
  Future<List<CareContext>> recentOrders() async => const [];

  @override
  Future<CareSelfServiceResult> selfServiceCheck(
    String categoryCode,
    List<CareContext> entityLinks,
  ) async =>
      const CareSelfServiceResult(
        categoryCode: 'COMMERCE',
        safetyBypassed: false,
        selfServiceEligible: false,
        advisoryMessage: '',
        activeMatchingTickets: [],
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCommerceRepository implements CommerceRepository {
  _StubCommerceRepository(
    this._order, {
    Product? product,
    List<OrderSummary>? ordersList,
  })  : _product = product,
        _ordersList = ordersList ?? [_order];

  final OrderSummary _order;
  final Product? _product;
  final List<OrderSummary> _ordersList;

  @override
  Future<OrderPage> orders(OrderFilter filter, {String? cursor}) async =>
      OrderPage(_ordersList, null);

  @override
  Future<OrderDetails> order(String id) async =>
      OrderDetails(_order, const [], const [], DateTime(2026, 12, 17));

  @override
  Future<Product> product(String id) async => _product!;

  @override
  Future<List<Product>> catalog({
    String? query,
    String? brandId,
    String? categoryId,
  }) async =>
      _product == null ? const [] : [_product];

  @override
  Future<CartQuote> cart() async => CartQuote.fromJson(const {
        'items': <Object>[],
        'subtotal_paise': 0,
        'payable_paise': 0,
        'mrp_savings_paise': 0,
        'gross_savings_paise': 0,
        'bill': <Object>[],
        'savings': <Object>[],
        'available_coupons': <Object>[],
        'notices': <Object>[],
        'can_enter_coupon': false,
        'can_checkout': false,
        'all_eligible': true,
      });

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
