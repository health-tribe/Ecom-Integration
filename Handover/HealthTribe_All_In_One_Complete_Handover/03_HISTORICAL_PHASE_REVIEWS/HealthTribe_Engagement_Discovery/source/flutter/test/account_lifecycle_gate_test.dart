import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/auth/presentation/account_lifecycle_gate.dart';

class FakeApiClient extends ApiClient {
  FakeApiClient() : super(Dio());

  String status = 'active';
  bool failStatus = false;
  bool failCancellation = false;
  int statusCalls = 0;
  int cancelCalls = 0;

  static String _normalizePath(String path) {
    final clean = path.startsWith('/') ? path : '/$path';
    return clean.startsWith('/api/') ? clean : '/api$clean';
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    final normalized = _normalizePath(path);
    if (normalized != '/api/v1/account/status') {
      throw StateError('Unexpected GET: $path');
    }
    statusCalls++;
    if (failStatus) throw StateError('Status unavailable');

    return <String, dynamic>{
          'status': status,
          'deletion_scheduled_at': '2026-11-26T00:00:00Z',
        }
        as T;
  }

  @override
  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    final normalized = _normalizePath(path);
    if (normalized != '/api/v1/account/cancel-delete') {
      throw StateError('Unexpected POST: $path');
    }
    cancelCalls++;
    if (failCancellation) {
      throw StateError('Cancellation unavailable');
    }
    status = 'active';
    return <String, dynamic>{'status': 'active'} as T;
  }
}

Future<ProviderContainer> mountGate(
  WidgetTester tester,
  FakeApiClient api,
) async {
  final container = ProviderContainer(
    overrides: [apiClientProvider.overrideWithValue(api)],
  );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: AccountLifecycleGate(
          child: Scaffold(body: Text('PROTECTED_APP_CONTENT')),
        ),
      ),
    ),
  );

  await tester.pumpAndSettle();
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('active account can access application', (tester) async {
    final api = FakeApiClient();
    final container = await mountGate(tester, api);
    addTearDown(container.dispose);

    expect(find.text('PROTECTED_APP_CONTENT'), findsOneWidget);
    expect(find.text('Account deletion pending'), findsNothing);
  });

  testWidgets('pending deletion blocks application content', (tester) async {
    final api = FakeApiClient()..status = 'deletion_pending';
    final container = await mountGate(tester, api);
    addTearDown(container.dispose);

    expect(find.text('PROTECTED_APP_CONTENT'), findsNothing);
    expect(find.text('Account deletion pending'), findsOneWidget);
    expect(find.text('Cancel account deletion'), findsOneWidget);
  });

  testWidgets('status failure fails closed', (tester) async {
    final api = FakeApiClient()..failStatus = true;
    final container = await mountGate(tester, api);
    addTearDown(container.dispose);

    expect(find.text('PROTECTED_APP_CONTENT'), findsNothing);
    expect(find.text('Account status unavailable'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('cancellation restores access only after status check', (
    tester,
  ) async {
    final api = FakeApiClient()..status = 'deletion_pending';
    final container = await mountGate(tester, api);
    addTearDown(container.dispose);

    await tester.tap(find.text('Cancel account deletion'));
    await tester.pumpAndSettle();

    expect(find.text('Restore your account?'), findsOneWidget);

    await tester.tap(find.text('Cancel deletion'));
    await tester.pumpAndSettle();

    expect(api.cancelCalls, 1);
    expect(api.statusCalls, greaterThanOrEqualTo(2));
    expect(find.text('PROTECTED_APP_CONTENT'), findsOneWidget);
  });

  testWidgets('failed cancellation leaves account restricted', (tester) async {
    final api = FakeApiClient()
      ..status = 'deletion_pending'
      ..failCancellation = true;

    final container = await mountGate(tester, api);
    addTearDown(container.dispose);

    await tester.tap(find.text('Cancel account deletion'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel deletion'));
    await tester.pumpAndSettle();

    expect(find.text('PROTECTED_APP_CONTENT'), findsNothing);
    expect(find.text('Account deletion pending'), findsOneWidget);
  });

  testWidgets('lifecycle refresh immediately restricts existing session', (
    tester,
  ) async {
    final api = FakeApiClient();
    final container = await mountGate(tester, api);
    addTearDown(container.dispose);

    expect(find.text('PROTECTED_APP_CONTENT'), findsOneWidget);

    api.status = 'deletion_pending';

    container.read(accountLifecycleRefreshProvider.notifier).state++;

    await tester.pumpAndSettle();

    expect(api.statusCalls, greaterThanOrEqualTo(2));
    expect(find.text('PROTECTED_APP_CONTENT'), findsNothing);
    expect(find.text('Account deletion pending'), findsOneWidget);
  });
}
