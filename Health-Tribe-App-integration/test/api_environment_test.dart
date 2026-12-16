import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/config/env.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/core/services/moderation/api_content_report_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_block_service.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';
import 'package:health_tribe_app/core/services/compliance/content_report_service.dart';
import 'package:health_tribe_app/features/auth/data/auth_api.dart';

const target = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
const expected = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://api.healthtribe.co.in',
);

class CaptureAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  int status = 200;
  Map<String, List<String>> extraHeaders = {};
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {
          'report_id': target,
          'access_token': 'test-access',
          'refresh_token': '',
          'user': {'id': target},
          'status': 'active',
        },
      }),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        ...extraHeaders,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (const bool.fromEnvironment('EXPECT_INVALID_API_ENV')) {
    test(
      'invalid compile-time environment fails without sending a request',
      () {
        expect(() => Env.apiBaseUrl, throwsFormatException);
      },
    );
    return;
  }
  final legacyRequests = <http.Request>[];
  String? redirect;
  var redirectStatus = 307;
  final mock = MockClient((request) async {
    legacyRequests.add(request);
    if (redirect != null)
      return http.Response('', redirectStatus, headers: {'location': redirect!});
    return http.Response(
      jsonEncode({
        'items': [],
        'user_id': target,
        'active': request.method != 'DELETE',
      }),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
  late ProviderContainer container;
  late CaptureAdapter adapter;
  late ApiClient client;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await TokenVault.instance.save(
      AuthTokens(
        accessToken: 'test-access',
        refreshToken: 'test-refresh',
        userId: target,
        expiresAt: DateTime.now().toUtc().add(const Duration(days: 1)),
      ),
    );
    // Client construction happens within this zone; no real network is used.
    await http.runWithClient(() => ApiService.get('/api/test'), () => mock);
    DioClient.instance.init();
  });
  setUp(() {
    legacyRequests.clear();
    redirect = null;
    redirectStatus = 307;
    container = ProviderContainer();
    adapter = CaptureAdapter();
    container.read(dioProvider).httpClientAdapter = adapter;
    client = container.read(apiClientProvider);
  });
  tearDown(() => container.dispose());

  test('default or compile-time host reaches every legacy alias', () {
    expect(Env.apiBaseUrl, expected.replaceFirst(RegExp(r'/$'), ''));
    expect(ApiConstants.apiBaseUrl, Env.apiBaseUrl);
    expect(ApiConstants.tribeBaseUrl, Env.apiBaseUrl);
    expect(ApiConstants.baseUrl, Env.apiBaseUrl);
    expect(ApiConstants.login, '${Env.apiBaseUrl}/api/auth/login');
    expect(ApiService.defaultBaseUrl, Env.apiBaseUrl);
    expect(DioClient.instance.dio.options.baseUrl, Env.apiBaseUrl);
  });
  test('invalid configuration fails closed without production fallback', () {
    for (final value in [
      '',
      'http://uat.example.test',
      'uat.example.test',
      'https://user:pass@uat.example.test',
      'https://uat.example.test/api',
      'https://uat.example.test?x=1',
      'https://uat.example.test/#x',
      ' https://uat.example.test',
      'https://uat.example.test:0',
      'https://uat.example.test:99999',
    ]) {
      expect(
        () => Env.validateApiBaseUrl(value),
        throwsFormatException,
        reason: value,
      );
    }
    expect(
      Env.validateApiBaseUrl(
        'https://uat.example.test/',
        flavorOverride: 'staging',
      ),
      'https://uat.example.test',
    );
    expect(
      Env.validateApiBaseUrl(
        'https://api.healthtribe.co.in/',
        flavorOverride: 'prod',
      ),
      'https://api.healthtribe.co.in',
    );
  });
  test(
    'report uses selected origin and preserves request idempotency',
    () async {
      final result = await ApiContentReportService(client).submitReport(
        ContentReportRequest(
          reportedUserId: target,
          contentId: target,
          contentType: ContentReportType.storyPost,
          reason: ContentReportReason.spam,
          clientRequestId: target,
        ),
      );
      expect(result.isServerConfirmed, isTrue);
      final request = adapter.requests.single;
      expect(
        request.uri.toString(),
        '${Env.apiBaseUrl}/api/moderation/reports',
      );
      expect(request.data['client_request_id'], target);
      expect(request.headers['Authorization'], 'Bearer test-access');
    },
  );
  test(
    'block list, block, unblock, mute list, mute and unmute use selected host',
    () async {
      final blocks = ApiUserBlockService();
      final mutes = ApiUserMuteService();
      await blocks.getBlockedUsers();
      expect(
        (await blocks.blockUser(
          userId: target,
          userName: 'Test',
        )).isServerConfirmed,
        isTrue,
      );
      expect((await blocks.unblockUser(target)).isServerConfirmed, isTrue);
      await mutes.getMutedUsers();
      await mutes.setMuted(target, true);
      await mutes.setMuted(target, false);
      expect(legacyRequests.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/moderation/blocks',
        'PUT /api/moderation/blocks/$target',
        'DELETE /api/moderation/blocks/$target',
        'GET /api/moderation/mutes',
        'PUT /api/moderation/mutes/$target',
        'DELETE /api/moderation/mutes/$target',
      ]);
      for (final r in legacyRequests) {
        expect(r.url.origin, Env.apiBaseUrl);
        expect(r.headers['Authorization'], 'Bearer test-access');
        expect(r.headers['x-user-id'], target);
      }
    },
  );
  test(
    'password, Apple and logout retain auth prefix and selected host',
    () async {
      final auth = AuthApi(client);
      await auth.signInWithPassword(
        email: 'test@example.test',
        password: 'test',
        deviceId: 'test',
      );
      await auth.signInWithApple(
        identityToken: 'test',
        authorizationCode: 'test',
        rawNonce: 'test',
        deviceId: 'test',
      );
      await auth.logout('test');
      expect(adapter.requests.map((r) => r.uri.path), [
        '/api/auth/login',
        '/api/auth/apple',
        '/api/auth/logout',
      ]);
      for (final r in adapter.requests) {
        expect(r.uri.origin, Env.apiBaseUrl);
      }
      expect(adapter.requests.first.extra['skipAuth'], isTrue);
    },
  );
  test(
    'account status, delete and cancellation retain exactly one api prefix',
    () async {
      await client.get('/api/v1/account/status');
      await client.post('/api/v1/account/request-otp');
      await client.post('/api/v1/account/deactivate');
      await client.patch('/api/v1/account/privacy', body: {});
      await client.post('/api/v1/account/request-delete');
      await client.post('/api/v1/account/cancel-delete');
      expect(adapter.requests.map((r) => r.uri.toString()), [
        '${Env.apiBaseUrl}/api/v1/account/status',
        '${Env.apiBaseUrl}/api/v1/account/request-otp',
        '${Env.apiBaseUrl}/api/v1/account/deactivate',
        '${Env.apiBaseUrl}/api/v1/account/privacy',
        '${Env.apiBaseUrl}/api/v1/account/request-delete',
        '${Env.apiBaseUrl}/api/v1/account/cancel-delete',
      ]);
    },
  );
  test('legacy authentication endpoints use selected environment', () async {
    for (final path in [
      'login',
      'signup',
      'forgot-password',
      'send-otp',
      'verify-otp',
      'resend-otp',
    ]) {
      await ApiService.post('api/auth/$path', body: {});
    }
    await ApiService.authGet('api/auth/session');
    expect(legacyRequests.length, 7);
    for (final request in legacyRequests) {
      expect(request.url.origin, Env.apiBaseUrl);
      expect(request.url.path, startsWith('/api/auth/'));
    }
  });
  test(
    'backend token refresh uses selected host and disables redirects',
    () async {
      final refresh = container.read(rawDioProvider);
      final capture = CaptureAdapter();
      refresh.httpClientAdapter = capture;
      await TokenVault.instance.refreshTokens(dio: refresh);
      expect(
        capture.requests.single.uri.toString(),
        '${Env.apiBaseUrl}/api/auth/refresh',
      );
      expect(capture.requests.single.followRedirects, isFalse);
    },
  );
  test(
    'legacy explicit host overrides and foreign redirects are rejected',
    () async {
      await expectLater(
        ApiService.authGet(
          '/api/test',
          baseUrl: 'https://foreign.example.test',
        ),
        throwsFormatException,
      );
      expect(legacyRequests, isEmpty);
      redirect = 'https://foreign.example.test/api/test';
      await expectLater(ApiService.authGet('/api/test'), throwsFormatException);
      expect(legacyRequests.length, 1);
      expect(legacyRequests.single.url.origin, Env.apiBaseUrl);
    },
  );
  test(
    'Dio main, refresh and legacy clients reject foreign absolute URLs',
    () async {
      for (final dio in [
        container.read(dioProvider),
        container.read(rawDioProvider),
        DioClient.instance.dio,
      ]) {
        final capture = CaptureAdapter();
        dio.httpClientAdapter = capture;
        await expectLater(
          dio.get('https://foreign.example.test/api/test'),
          throwsA(isA<DioException>()),
        );
        expect(capture.requests, isEmpty);
      }
    },
  );
  test(
    'Dio cannot follow a cross-environment redirect behind interceptors',
    () async {
      adapter.status = 307;
      adapter.extraHeaders = {
        'location': ['https://foreign.example.test/api/test'],
      };
      await client.get('/api/test');
      expect(adapter.requests.single.followRedirects, isFalse);
    },
  );
  test('non-redirect Location metadata does not cause a new request', () async {
    redirect = 'https://storage.example.test/object';
    redirectStatus = 201;
    final result = await ApiService.post('/api/test');
    expect(result.success, isTrue);
    expect(legacyRequests.length, 1);
  });

  group('Phase 8B Environment Security Policy', () {
    test('1 & 2. Development allows explicit local LAN HTTP and public HTTPS', () {
      expect(
        Env.validateApiBaseUrl(
          'http://192.168.1.15:8000/',
          flavorOverride: 'dev',
        ),
        'http://192.168.1.15:8000',
      );
      expect(
        Env.validateApiBaseUrl(
          'http://127.0.0.1:8000',
          flavorOverride: 'dev',
        ),
        'http://127.0.0.1:8000',
      );
      expect(
        Env.validateApiBaseUrl(
          'http://10.0.2.2:8000',
          flavorOverride: 'development',
        ),
        'http://10.0.2.2:8000',
      );
      expect(
        Env.validateApiBaseUrl(
          'https://dev-api.healthtribe.co.in',
          flavorOverride: 'dev',
        ),
        'https://dev-api.healthtribe.co.in',
      );
    });

    test('3. Development rejects arbitrary public HTTP endpoints', () {
      expect(
        () => Env.validateApiBaseUrl(
          'http://api.healthtribe.co.in',
          flavorOverride: 'dev',
        ),
        throwsFormatException,
      );
      expect(
        () => Env.validateApiBaseUrl(
          'http://uat.example.test',
          flavorOverride: 'dev',
        ),
        throwsFormatException,
      );
    });

    test('4 & 5. Staging requires HTTPS and rejects HTTP/localhost/LAN', () {
      expect(
        Env.validateApiBaseUrl(
          'https://staging-api.healthtribe.co.in/',
          flavorOverride: 'staging',
        ),
        'https://staging-api.healthtribe.co.in',
      );
      for (final bad in [
        'http://staging-api.healthtribe.co.in',
        'http://192.168.1.15:8000',
        'https://192.168.1.15:8000',
        'https://localhost:8000',
        '',
      ]) {
        expect(
          () => Env.validateApiBaseUrl(bad, flavorOverride: 'staging'),
          throwsFormatException,
          reason: bad,
        );
      }
    });

    test('6-11 & 13-14. Production enforces HTTPS public host without kDebugMode or silent fallback', () {
      expect(
        Env.validateApiBaseUrl(
          'https://api.healthtribe.co.in/',
          flavorOverride: 'prod',
        ),
        'https://api.healthtribe.co.in',
      );
      for (final bad in [
        'http://api.healthtribe.co.in',
        'http://localhost:8000',
        'https://localhost:8000',
        'http://127.0.0.1:8000',
        'https://127.0.0.1:8000',
        'http://192.168.1.15:8000',
        'https://192.168.1.15:8000',
        'https://10.0.2.2:8000',
        'https://172.16.0.1:8000',
        'https://user:pass@api.healthtribe.co.in',
        'ftp://api.healthtribe.co.in',
        '',
      ]) {
        expect(
          () => Env.validateApiBaseUrl(bad, flavorOverride: 'prod'),
          throwsFormatException,
          reason: bad,
        );
      }
      expect(
        () => Env.validateApiBaseUrl(
          'https://api.healthtribe.co.in',
          flavorOverride: 'unknown',
        ),
        throwsFormatException,
      );
    });

    test('Phase 8D 10.1: Production enforces approved origin allowlist while preserving staging and dev', () {
      for (final unapproved in [
        'https://uat.example.test',
        'https://evil.example.com',
        'https://staging-api.healthtribe.co.in',
        'https://healthtribe.up.railway.app',
      ]) {
        expect(
          () => Env.validateApiBaseUrl(unapproved, flavorOverride: 'prod'),
          throwsFormatException,
          reason: unapproved,
        );
      }
      expect(
        Env.validateApiBaseUrl(
          'https://staging-api.healthtribe.co.in',
          flavorOverride: 'staging',
        ),
        'https://staging-api.healthtribe.co.in',
      );
      expect(
        Env.validateApiBaseUrl(
          'http://192.168.1.15:8000',
          flavorOverride: 'dev',
        ),
        'http://192.168.1.15:8000',
      );
    });
  });

}
