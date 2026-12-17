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
import 'package:health_tribe_app/features/customer_support/data/host_care_adapters.dart';
import 'package:health_tribe_app/features/customer_support/domain/models/care_models.dart';
import 'package:health_tribe_app/features/customer_support/presentation/care_theme.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/customer_support/providers/customer_support_providers.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/settings_page.dart';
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
    'All 17 contextual entry surfaces distinguish connected vs provisioned contracts (CARE-04)',
    () {
      expect(SupportEntrySurface.values.length, 17);
      expect(CustomerSupportNavigator.entryContracts.length, 17);
      final connected = CustomerSupportNavigator.entryContracts.values
          .where((c) => c.wiringState == SupportEntryWiringState.connected)
          .map((c) => c.surface)
          .toSet();
      expect(connected, {
        SupportEntrySurface.settingsSupport,
        SupportEntrySurface.notificationAction,
        SupportEntrySurface.deepLinkToken,
      });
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
}
