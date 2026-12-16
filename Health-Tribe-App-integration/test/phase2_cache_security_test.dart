import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:health_tribe_app/core/models/buddy_model.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/services/buddy_service.dart';
import 'package:health_tribe_app/core/services/health_provider.dart';
import 'package:health_tribe_app/core/services/hive_service.dart';
import 'package:health_tribe_app/features/rewards/services/tribe_rewards_service.dart';

typedef _AdapterHandler = Future<ResponseBody> Function(RequestOptions options);

class _FakeHttpAdapter implements HttpClientAdapter {
  _AdapterHandler handler;
  _FakeHttpAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(
  Map<String, dynamic> data, {
  int statusCode = 200,
  Map<String, List<String>> headers = const {},
}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    },
  );
}

void main() {
  late Directory tempDir;
  late HttpClientAdapter originalAdapter;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tempDir = await Directory.systemTemp.createTemp('ht_phase2_cache_sec_');
    Hive.init(tempDir.path);
    DioClient.instance.init();
    originalAdapter = DioClient.instance.dio.httpClientAdapter;
  });

  tearDownAll(() async {
    DioClient.instance.dio.httpClientAdapter = originalAdapter;
    DioClient.instance.setAccountIdResolverForTesting(null);
    await Hive.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    DioClient.instance.setAccountIdResolverForTesting(null);
    await DioClient.instance.clearAuthSession(clearCache: true);
  });

  test('1. Same-account cache hit serves cached payload without extra network hit', () async {
    int networkHits = 0;
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'user': 'acct_A', 'hit': networkHits});
    });

    DioClient.instance.setAccountIdResolverForTesting(() async => 'uuid-account-a');
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');

    final r1 = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    final r2 = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );

    expect(networkHits, 1);
    expect(r1.data['hit'], 1);
    expect(r2.data['hit'], 1);
  });

  test('2 & 5. Different-account cache isolation and account switching', () async {
    int networkHits = 0;
    String activeUser = 'uuid-account-a';
    DioClient.instance.setAccountIdResolverForTesting(() async => activeUser);
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'owner': activeUser, 'hit': networkHits});
    });

    // Account A caches response
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    final resA = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    expect(resA.data['owner'], 'uuid-account-a');
    expect(networkHits, 1);

    // Switch to Account B (even without clearing box, key namespace is isolated)
    activeUser = 'uuid-account-b';
    DioClient.instance.setAuthSession(accountId: 'uuid-account-b');
    final resB = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_b'}),
    );
    expect(resB.data['owner'], 'uuid-account-b');
    expect(networkHits, 2);
  });

  test('3. Anonymous-to-authenticated cache isolation', () async {
    int networkHits = 0;
    String? activeUser;
    DioClient.instance.setAccountIdResolverForTesting(() async => activeUser);
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'scope': activeUser ?? 'anon', 'hit': networkHits});
    });

    // Unauthenticated request
    final anonRes = await DioClient.instance.get('/api/v1/feed');
    expect(anonRes.data['scope'], 'anon');
    expect(networkHits, 1);

    // Authenticated request to identical URL must NOT hit anon cache
    activeUser = 'uuid-account-a';
    DioClient.instance.setAuthSession(accountId: activeUser);
    final authRes = await DioClient.instance.get(
      '/api/v1/feed',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    expect(authRes.data['scope'], 'uuid-account-a');
    expect(networkHits, 2);
  });

  test('4. Logout cache invalidation clears api_http_cache', () async {
    int networkHits = 0;
    DioClient.instance.setAccountIdResolverForTesting(() async => 'uuid-account-a');
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'hit': networkHits});
    });

    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    expect(networkHits, 1);

    await DioClient.instance.clearAuthSession(clearCache: true);
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');

    final afterLogout = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    expect(networkHits, 2);
    expect(afterLogout.data['hit'], 2);
  });

  test('6 & 7. In-flight request and cache write completing after logout do not pollute cache', () async {
    int networkHits = 0;
    final gate = Completer<void>();
    String activeUser = 'uuid-account-a';
    DioClient.instance.setAccountIdResolverForTesting(() async => activeUser);
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      if (networkHits == 1) {
        await gate.future;
        return _jsonBody({'owner': 'stale_account_a'});
      }
      return _jsonBody({'owner': 'fresh_account_b'});
    });

    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    final inFlightA = DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );

    // Allow request A to enter adapter, then logout & switch to B before A responds
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await DioClient.instance.clearAuthSession(clearCache: true);
    activeUser = 'uuid-account-b';
    DioClient.instance.setAuthSession(accountId: 'uuid-account-b');

    gate.complete();
    await inFlightA;

    // Account B must fetch fresh and never see A's stale data
    final resB = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_b'}),
    );
    expect(resB.data['owner'], 'fresh_account_b');
    expect(networkHits, 2);
  });

  test('8. Same-account setAuthSession preserves sessionEpoch (token refresh safe)', () async {
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    final epochBefore = DioClient.instance.sessionEpoch;
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    expect(DioClient.instance.sessionEpoch, epochBefore);
  });

  test('9. Unresolved authenticated identity never reads or writes persistent cache', () async {
    int networkHits = 0;
    DioClient.instance.setAccountIdResolverForTesting(() async => null);
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'hit': networkHits});
    });

    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_unknown'}),
    );
    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_unknown'}),
    );

    expect(networkHits, 2);
    final box = await HiveService.instance.getBox('api_http_cache');
    expect(box.isEmpty, isTrue);
  });

  test('10. Cache-Control: no-store prevents persisting response', () async {
    int networkHits = 0;
    DioClient.instance.setAccountIdResolverForTesting(() async => 'uuid-account-a');
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody(
        {'hit': networkHits},
        headers: {
          'cache-control': ['private, no-store'],
        },
      );
    });

    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );

    expect(networkHits, 2);
  });

  test('11. Cache expiration respects TTL and Cache-Control max-age=0', () async {
    int networkHits = 0;
    DioClient.instance.setAccountIdResolverForTesting(() async => 'uuid-account-a');
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody(
        {'hit': networkHits},
        headers: {
          'cache-control': ['max-age=0'],
        },
      );
    });

    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );

    expect(networkHits, 2);
  });

  test('12. Legacy unscoped URI-only cache entries are never served', () async {
    int networkHits = 0;
    DioClient.instance.setAccountIdResolverForTesting(() async => 'uuid-account-a');
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'fresh': true});
    });

    final fullUri = '${DioClient.instance.dio.options.baseUrl}/api/v1/challenges';
    await HiveService.instance.putCache(
      'api_http_cache',
      fullUri,
      {'legacy_leaked': true},
    );

    final res = await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    expect(networkHits, 1);
    expect(res.data['fresh'], isTrue);
  });

  test('13. Legitimate public cache sharing works across accounts when cacheScope is public', () async {
    int networkHits = 0;
    String activeUser = 'uuid-account-a';
    DioClient.instance.setAccountIdResolverForTesting(() async => activeUser);
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      networkHits++;
      return _jsonBody({'offer': 'public_offer'});
    });

    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    await DioClient.instance.get(
      '/api/v1/public-offer',
      options: Options(extra: {'cacheScope': 'public'}),
    );

    activeUser = 'uuid-account-b';
    DioClient.instance.setAuthSession(accountId: 'uuid-account-b');
    final resB = await DioClient.instance.get(
      '/api/v1/public-offer',
      options: Options(extra: {'cacheScope': 'public'}),
    );

    expect(networkHits, 1);
    expect(resB.data['offer'], 'public_offer');
  });

  test('14. Concurrent cache operations do not corrupt or leak across scopes', () async {
    DioClient.instance.setAccountIdResolverForTesting(() async => 'uuid-account-a');
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      return _jsonBody({'path': opts.path});
    });

    final results = await Future.wait([
      DioClient.instance.get(
        '/api/v1/a',
        options: Options(headers: {'Authorization': 'Bearer tok_a'}),
      ),
      DioClient.instance.get(
        '/api/v1/b',
        options: Options(headers: {'Authorization': 'Bearer tok_a'}),
      ),
    ]);

    expect(results[0].data['path'], '/api/v1/a');
    expect(results[1].data['path'], '/api/v1/b');
  });

  test('15. Offline fallback serves cached data only for same-account cache-enabled GETs', () async {
    bool shouldFail = false;
    String activeUser = 'uuid-account-a';
    DioClient.instance.setAccountIdResolverForTesting(() async => activeUser);
    DioClient.instance.setAuthSession(accountId: 'uuid-account-a');
    DioClient.instance.dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
      if (shouldFail) {
        throw DioException(
          requestOptions: opts,
          type: DioExceptionType.connectionError,
        );
      }
      return _jsonBody({'offline_ok': 'account_a'});
    });

    // Seed cache for Account A
    await DioClient.instance.get(
      '/api/v1/challenges',
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );

    shouldFail = true;
    final offlineResA = await DioClient.instance.get(
      '/api/v1/challenges',
      useCache: true,
      options: Options(headers: {'Authorization': 'Bearer tok_a'}),
    );
    expect(offlineResA.data['offline_ok'], 'account_a');

    // useCache: false must NOT serve offline fallback
    await expectLater(
      DioClient.instance.get(
        '/api/v1/challenges',
        useCache: false,
        options: Options(headers: {'Authorization': 'Bearer tok_a'}),
      ),
      throwsA(isA<DioException>()),
    );

    // Account B offline must NOT receive Account A's offline fallback
    activeUser = 'uuid-account-b';
    DioClient.instance.setAuthSession(accountId: 'uuid-account-b');
    await expectLater(
      DioClient.instance.get(
        '/api/v1/challenges',
        useCache: true,
        options: Options(headers: {'Authorization': 'Bearer tok_b'}),
      ),
      throwsA(isA<DioException>()),
    );
  });

  test('16. HealthProvider discards delayed previous-session response and cache write across logout/account switch/re-login', () async {
    String? activeUser = 'acct-a';
    final completerA = Completer<ApiResponse>();
    final provider = HealthProvider(
      accountIdLoader: () async => activeUser,
      authGetOverride: (path, {params}) => completerA.future,
    );

    final fetchA = provider.fetchVitalsFast(forceReload: true);
    await Future<void>.delayed(Duration.zero);

    // Account A logs out and clears caches, then Account A re-logs in (new session epoch)
    activeUser = null;
    await HealthProvider.clearCache();
    provider.clearLocalState();
    activeUser = 'acct-a';

    completerA.complete(
      ApiResponse(
        success: true,
        statusCode: 200,
        data: [
          {'id': 'stale-vital-a', 'recorded_at': '2026-12-01T00:00:00Z'}
        ],
      ),
    );
    await fetchA;

    expect(provider.vitals, isEmpty);
    final cached = await HiveService.instance.getValidCache(
      'health_cache',
      'vitals_fast_cache_acct-a',
    );
    expect(cached, isNull);
  });

  test('17. TribeRewardsService discards delayed previous-session summary write after logout and Account B login', () async {
    String? activeUser = 'acct-a';
    final responseCompleter = Completer<ResponseBody>();
    final fakeDio = Dio(BaseOptions(baseUrl: 'https://api.healthtribe.co.in'));
    fakeDio.httpClientAdapter = _FakeHttpAdapter((opts) => responseCompleter.future);

    TribeRewardsService.accountIdLoaderForTesting = () async => activeUser;
    TribeRewardsService.dioOverrideForTesting = fakeDio;
    addTearDown(() {
      TribeRewardsService.accountIdLoaderForTesting = null;
      TribeRewardsService.dioOverrideForTesting = null;
      TribeRewardsService.clearCacheForTesting();
    });

    final fetchA = TribeRewardsService.getSummary(forceRefresh: true);
    await Future<void>.delayed(Duration.zero);

    activeUser = null;
    await TribeRewardsService.clearCache();
    activeUser = 'acct-b';

    responseCompleter.complete(
      _jsonBody({
        'data': {
          'available_balance': 999,
          'lifetime_points': 999,
          'recent_transactions': [],
        }
      }),
    );
    await fetchA;

    expect(TribeRewardsService.inMemorySummary, isNull);
    final box = await HiveService.instance.getBox('tribe_rewards_cache');
    expect(box.get('summary_acct-a'), isNull);
    expect(box.get('summary_acct-b'), isNull);
  });

  test('18. BuddyService discards delayed template write after clearChallengeCaches on logout', () async {
    final completer = Completer<List<ChallengeTemplate>>();
    BuddyService.templatesLoaderForTesting = () => completer.future;
    addTearDown(() async {
      BuddyService.templatesLoaderForTesting = null;
      await BuddyService.clearChallengeCaches();
    });

    final fetchA = BuddyService.getChallengeTemplates(forceRefresh: true);
    await Future<void>.delayed(Duration.zero);

    await BuddyService.clearChallengeCaches();

    completer.complete([
      const ChallengeTemplate(
        id: 'stale-tmpl',
        title: 'Stale Template',
        description: 'Should not persist',
      ),
    ]);
    final result = await fetchA;

    expect(result, isEmpty);
    expect(BuddyService.getCachedChallengeTemplates(), isNull);
    final box = await HiveService.instance.getBox('challenge_templates_cache');
    expect(box.get('templates'), isNull);
  });
}
