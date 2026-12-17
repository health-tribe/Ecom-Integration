import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:health_tribe_app/core/network/auth_interceptor.dart';
import 'package:health_tribe_app/core/storage/secure_store.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Group F: AuthInterceptor & TokenVault session isolation', () {
    late _MemorySecureStore memoryStore;
    late TokenVault vault;
    late int authFailureCalls;
    late List<String> failureReasons;

    setUp(() {
      memoryStore = _MemorySecureStore();
      vault = TokenVault(memoryStore);
      authFailureCalls = 0;
      failureReasons = [];
    });

    AuthTokens makeTokens(
      String userId, {
      String access = 'access-a',
      String refresh = 'refresh-a',
      Duration? expiresIn,
    }) => AuthTokens(
      accessToken: access,
      refreshToken: refresh,
      userId: userId,
      expiresAt: DateTime.now().toUtc().add(
        expiresIn ?? const Duration(hours: 1),
      ),
    );

    test(
      'F06: HTTP 401 with unchanged session refreshes once and replays request',
      () async {
        await vault.save(
          makeTokens('user-a', access: 'old-a', refresh: 'ref-a'),
        );

        final refreshAdapter = _MockHttpAdapter((options) async {
          if (options.path.endsWith('/api/auth/refresh')) {
            return _jsonResponse(200, {
              'access_token': 'new-a',
              'refresh_token': 'ref-a-2',
              'user': {'id': 'user-a'},
            });
          }
          return _jsonResponse(200, {
            'ok': true,
            'auth': options.headers['Authorization'],
          });
        });
        final refreshDio = Dio()..httpClientAdapter = refreshAdapter;
        final dio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            return _jsonResponse(401, {'detail': 'expired'});
          })
          ..interceptors.add(
            AuthInterceptor(
              vault: vault,
              refreshDio: refreshDio,
              onAuthFailure: (reason) async {
                authFailureCalls++;
                failureReasons.add(reason);
              },
            ),
          );

        final response = await dio.get('/api/v1/activity/running/history');
        expect(response.statusCode, 200);
        expect(response.data['auth'], 'Bearer new-a');
        expect(authFailureCalls, 0);
      },
    );

    test(
      'F07/F08/F11/F12: HTTP 401 after account switch or during refresh never replays A with B token, never wipes B vault, and never logs out B',
      () async {
        await vault.save(
          makeTokens('user-a', access: 'access-a', refresh: 'refresh-a'),
        );

        final refreshGate = Completer<void>();
        var refreshStatus = 401;
        final replayAttempts = <String?>[];

        final refreshDio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            if (options.path.endsWith('/api/auth/refresh')) {
              await refreshGate.future;
              if (refreshStatus == 200) {
                return _jsonResponse(200, {
                  'access_token': 'stale-refreshed-a',
                  'refresh_token': 'stale-ref-a',
                  'user': {'id': 'user-a'},
                });
              }
              return _jsonResponse(refreshStatus, {'detail': 'rejected'});
            }
            replayAttempts.add(options.headers['Authorization'] as String?);
            return _jsonResponse(200, {'replayed': true});
          });

        final apiGate = Completer<void>();
        final dio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            await apiGate.future;
            return _jsonResponse(401, {'detail': 'expired'});
          })
          ..interceptors.add(
            AuthInterceptor(
              vault: vault,
              refreshDio: refreshDio,
              onAuthFailure: (reason) async {
                authFailureCalls++;
                failureReasons.add(reason);
              },
            ),
          );

        // Start User A's request while A is authenticated.
        final futureA = dio.post('/api/v1/activity/running/complete').catchError(
          (Object e) => Response(
            requestOptions: RequestOptions(),
            statusCode: 499,
            data: e,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // User A logs out and User B logs in BEFORE A's 401 arrives.
        await vault.clear();
        await vault.save(
          makeTokens('user-b', access: 'access-b', refresh: 'refresh-b'),
        );
        apiGate.complete();
        refreshGate.complete();

        await futureA;
        expect(replayAttempts, isEmpty);
        expect(authFailureCalls, 0);
        expect((await vault.read())?.userId, 'user-b');
        expect((await vault.read())?.accessToken, 'access-b');

        // Also test F08/F11/F12 directly on TokenVault.refreshTokens():
        // Start refresh for User B, switch to User C mid-refresh, old B 401/403 must NOT clear C!
        final refreshGate2 = Completer<void>();
        final refreshDio2 = Dio(BaseOptions(validateStatus: (_) => true))
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            await refreshGate2.future;
            return _jsonResponse(401, {'detail': 'revoked'});
          });

        final refreshFutureB = vault.refreshTokens(dio: refreshDio2);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await vault.clear();
        await vault.save(
          makeTokens('user-c', access: 'access-c', refresh: 'refresh-c'),
        );
        refreshGate2.complete();

        expect(await refreshFutureB, isNull);
        expect((await vault.read())?.userId, 'user-c');
        expect((await vault.read())?.accessToken, 'access-c');
      },
    );

    test(
      'F09/F10: logout and same-account re-login during 401/refresh prevents stale replay and logout',
      () async {
        await vault.save(
          makeTokens('user-a', access: 'access-a-1', refresh: 'ref-a-1'),
        );
        final apiGate = Completer<void>();
        final replayAttempts = <String?>[];

        final refreshDio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            if (options.path.endsWith('/api/auth/refresh')) {
              return _jsonResponse(200, {
                'access_token': 'refreshed-old',
                'refresh_token': 'ref-old',
                'user': {'id': 'user-a'},
              });
            }
            replayAttempts.add(options.headers['Authorization'] as String?);
            return _jsonResponse(200, {'ok': true});
          });

        final dio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            await apiGate.future;
            return _jsonResponse(401, {'detail': 'expired'});
          })
          ..interceptors.add(
            AuthInterceptor(
              vault: vault,
              refreshDio: refreshDio,
              onAuthFailure: (reason) async {
                authFailureCalls++;
              },
            ),
          );

        final oldReq = dio.get('/api/v1/activity/running/history').catchError(
          (Object e) => Response(requestOptions: RequestOptions(), statusCode: 499),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Same user logs out and logs back in (new epoch!).
        await vault.clear();
        await vault.save(
          makeTokens('user-a', access: 'access-a-2', refresh: 'ref-a-2'),
        );
        apiGate.complete();
        await oldReq;

        expect(replayAttempts, isEmpty);
        expect(authFailureCalls, 0);
        expect((await vault.read())?.accessToken, 'access-a-2');
      },
    );

    test(
      'F13: concurrent unauthorized requests share single refresh via TokenVault',
      () async {
        await vault.save(
          makeTokens('user-a', access: 'old-a', refresh: 'ref-a'),
        );
        var refreshCount = 0;

        final refreshDio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            if (options.path.endsWith('/api/auth/refresh')) {
              refreshCount++;
              await Future<void>.delayed(const Duration(milliseconds: 20));
              return _jsonResponse(200, {
                'access_token': 'new-a',
                'refresh_token': 'ref-a-2',
                'user': {'id': 'user-a'},
              });
            }
            return _jsonResponse(200, {'ok': true});
          });

        final dio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            return _jsonResponse(401, {'detail': 'expired'});
          })
          ..interceptors.add(
            AuthInterceptor(
              vault: vault,
              refreshDio: refreshDio,
              onAuthFailure: (_) async {},
            ),
          );

        final results = await Future.wait([
          dio.get('/api/v1/activity/running/history'),
          dio.get('/api/v1/activity/running/history'),
        ]);

        expect(results.every((r) => r.statusCode == 200), isTrue);

        // Also verify TokenVault.refreshTokens() coalesces concurrent direct calls into 1 HTTP refresh.
        refreshCount = 0;
        final directResults = await Future.wait([
          vault.refreshTokens(dio: refreshDio),
          vault.refreshTokens(dio: refreshDio),
        ]);
        expect(directResults.every((t) => t?.accessToken == 'new-a'), isTrue);
        expect(refreshCount, 1);
      },
    );

    test(
      'AUTH-03/04/05/06/13: legitimate 401/403 refresh rejection invokes onAuthFailure once and clears credentials',
      () async {
        for (final statusCode in [401, 403]) {
          authFailureCalls = 0;
          failureReasons.clear();
          // Expired token triggers proactive refresh (AUTH-05)
          await vault.save(
            makeTokens(
              'user-a',
              access: 'exp-a',
              refresh: 'bad-ref',
              expiresIn: const Duration(minutes: -5),
            ),
          );

          final refreshDio = Dio(BaseOptions(validateStatus: (_) => true))
            ..httpClientAdapter = _MockHttpAdapter((options) async {
              return _jsonResponse(statusCode, {'detail': 'Refresh revoked'});
            });

          final dio = Dio()
            ..httpClientAdapter = _MockHttpAdapter((options) async {
              return _jsonResponse(200, {'ok': true});
            })
            ..interceptors.add(
              AuthInterceptor(
                vault: vault,
                refreshDio: refreshDio,
                onAuthFailure: (reason) async {
                  authFailureCalls++;
                  failureReasons.add(reason);
                },
              ),
            );

          await expectLater(
            dio.post('/api/v1/activity/running/complete'),
            throwsA(isA<DioException>()),
          );
          expect(authFailureCalls, 1);
          expect(failureReasons, ['REFRESH_REJECTED']);
          expect(await vault.read(), isNull);
        }

        // Reactive 401 rejection on concurrent requests calls onAuthFailure once (AUTH-06/AUTH-13)
        authFailureCalls = 0;
        failureReasons.clear();
        await vault.save(
          makeTokens('user-a', access: 'valid-looking', refresh: 'bad-ref'),
        );
        final reactiveRefreshDio = Dio(BaseOptions(validateStatus: (_) => true))
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            return _jsonResponse(401, {'detail': 'Refresh expired'});
          });
        final reactiveDio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            return _jsonResponse(401, {'detail': 'Access expired'});
          })
          ..interceptors.add(
            AuthInterceptor(
              vault: vault,
              refreshDio: reactiveRefreshDio,
              onAuthFailure: (reason) async {
                authFailureCalls++;
                failureReasons.add(reason);
              },
            ),
          );

        await Future.wait([
          reactiveDio.get('/api/v1/activity/running/history').catchError(
            (Object _) => Response(requestOptions: RequestOptions(), statusCode: 401),
          ),
          reactiveDio.get('/api/v1/activity/running/history').catchError(
            (Object _) => Response(requestOptions: RequestOptions(), statusCode: 401),
          ),
        ]);
        expect(authFailureCalls, 1);
        expect(await vault.read(), isNull);
      },
    );

    test(
      'AUTH-07/08/18: transient refresh error preserves credentials and skipAuth bypasses interceptor',
      () async {
        await vault.save(
          makeTokens(
            'user-a',
            access: 'exp-a',
            refresh: 'ref-a',
            expiresIn: const Duration(minutes: -5),
          ),
        );

        final refreshDio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            throw DioException.connectionTimeout(
              timeout: const Duration(seconds: 5),
              requestOptions: options,
            );
          });

        final dio = Dio()
          ..httpClientAdapter = _MockHttpAdapter((options) async {
            return _jsonResponse(200, {
              'hasAuth': options.headers.containsKey('Authorization'),
            });
          })
          ..interceptors.add(
            AuthInterceptor(
              vault: vault,
              refreshDio: refreshDio,
              onAuthFailure: (_) async {
                authFailureCalls++;
              },
            ),
          );

        final res = await dio.get('/api/v1/activity/running/history');
        expect(res.statusCode, 200);
        expect(authFailureCalls, 0);
        expect((await vault.read())?.userId, 'user-a');

        final skipRes = await dio.post(
          '/api/auth/login',
          options: Options(extra: {'skipAuth': true}),
        );
        expect(skipRes.data['hasAuth'], isFalse);
      },
    );
  });
}

ResponseBody _jsonResponse(int statusCode, Map<String, dynamic> body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

class _MockHttpAdapter implements HttpClientAdapter {
  _MockHttpAdapter(this._handler);
  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _handler(options);

  @override
  void close({bool force = false}) {}
}

class _MemorySecureStore implements SecureStore {
  final _data = <String, String>{};

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }

  @override
  Future<void> wipe() async {
    _data.clear();
  }
}
