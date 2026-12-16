import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_balance.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_transaction.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:health_tribe_app/features/rewards/screens/silver_conversion_screen.dart';
import 'package:health_tribe_app/features/rewards/screens/wallet_activity_screen.dart';
import 'package:health_tribe_app/features/rewards/services/wallet_conversion_service.dart';
import 'package:health_tribe_app/features/rewards/widgets/silver_coins_claim_dialog.dart';
import 'package:health_tribe_app/features/rewards/widgets/wallet/club_wallet_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = '168e36f2-4ddc-4596-8cb6-caee120820a1';

class _WalletApi extends ApiClient {
  _WalletApi() : super(Dio());

  final List<Map<String, dynamic>> attempts = [];
  bool loseResponse = false;
  int? executeErrorStatus;
  int converted = 0;

  Map<String, dynamic> get balance => {
    'denomination_balances_initialized': true,
    'silver_balance': 700 - converted,
    'gold_balance': 1100 + converted ~/ 10,
    'silver_per_gold': 10,
  };

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    expect(path, '/api/wallet/conversion/options');
    return <String, dynamic>{
      'available': true,
      'rate': 10,
      'minimum': 10,
      'maximum': 700,
      'currency_version': 1,
      'policy_version': 1,
    } as T;
  }

  @override
  Future<T> post<T>(String path, {Object? body, bool skipAuth = false}) async {
    final data = body! as Map<String, dynamic>;
    final amount = data['source_amount'] as int;
    if (path.endsWith('/preview')) {
      return <String, dynamic>{
        'source_amount': amount,
        'destination_amount': amount ~/ 10,
        'silver_per_gold_snapshot': 10,
        'currency_config_version': 1,
        'conversion_policy_version': 1,
      } as T;
    }
    expect(path, '/api/wallet/conversion/execute');
    attempts.add(data);
    final status = executeErrorStatus;
    if (status != null) {
      throw ApiException(
        code: 'TEST_EXECUTE_ERROR',
        message: 'Conversion execution failed.',
        status: status,
      );
    }
    converted = amount;
    if (loseResponse) {
      loseResponse = false;
      throw TimeoutException('Conversion response timed out');
    }
    return <String, dynamic>{
      'conversion': {
        'status': 'COMPLETED',
        'source_amount': amount,
        'destination_amount': amount ~/ 10,
        'idempotency_key': data['idempotency_key'],
      },
      'wallet': balance,
    } as T;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a timeout is retried with the same stored request', () async {
    final api = _WalletApi()..loseResponse = true;
    final first = WalletConversionService(api);
    final quote = await first.preview(500);
    await expectLater(
      first.convert(_account, quote),
      throwsA(isA<TimeoutException>()),
    );

    final reopened = WalletConversionService(api);
    final pending = await reopened.pending(_account);
    expect(pending?.id, quote.id);
    final receipt = await reopened.convert(_account, pending!);
    expect(api.attempts[0], api.attempts[1]);
    expect(api.attempts.last['expected_account'], _account);
    expect(receipt.balance.silver, 200);
    expect(receipt.balance.gold, 1150);
    expect(await reopened.pending(_account), isNull);
  });

  for (final status in [403, 409, 422]) {
    test('execute $status clears the saved request and allows a new quote', () async {
      final api = _WalletApi()..executeErrorStatus = status;
      final service = WalletConversionService(api);
      final rejected = await service.preview(500);

      await expectLater(
        service.convert(_account, rejected),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', status)),
      );

      final reopened = WalletConversionService(api);
      expect(await reopened.pending(_account), isNull);
      expect(api.converted, 0);

      api.executeErrorStatus = null;
      final fresh = await reopened.preview(300);
      final receipt = await reopened.convert(_account, fresh);

      expect(fresh.id, isNot(rejected.id));
      expect(api.attempts.last['idempotency_key'], fresh.id);
      expect(receipt.silver, 300);
      expect(await reopened.pending(_account), isNull);
    });
  }

  test('execute 503 preserves the exact request for retry', () async {
    final api = _WalletApi()..executeErrorStatus = 503;
    final service = WalletConversionService(api);
    final quote = await service.preview(500);

    await expectLater(
      service.convert(_account, quote),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 503)),
    );

    final reopened = WalletConversionService(api);
    final pending = await reopened.pending(_account);
    expect(pending?.id, quote.id);

    api.executeErrorStatus = null;
    await reopened.convert(_account, pending!);

    expect(api.attempts, hasLength(2));
    expect(api.attempts.last, api.attempts.first);
    expect(await reopened.pending(_account), isNull);
  });

  testWidgets(
    'silver wallet confirms conversion and returns from updated Gold wallet',
    (tester) async {
      final api = _WalletApi();
      final service = WalletConversionService(api);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletAccountProvider.overrideWithValue(_account),
            walletBalanceProvider.overrideWith(
              (ref) async => WalletBalance.fromJson(api.balance),
            ),
            walletConversionServiceProvider.overrideWithValue(service),
            walletConversionOptionsProvider.overrideWith(
              (ref) => service.options(),
            ),
            walletGoldOffersProvider.overrideWith((ref) async => []),
            for (final coin in WalletCoin.values)
              walletCoinActivityProvider((offset: 0, coin: coin)).overrideWith(
                (ref) async => const WalletActivityPage(
                  items: [],
                  total: 0,
                  limit: 20,
                  offset: 0,
                ),
              ),
          ],
          child: MaterialApp(
            home: Builder(
              builder: (context) {
                return Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            const WalletActivityScreen(coin: WalletCoin.silver),
                      ),
                    ),
                    child: const Text('Open wallet'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open wallet'));
      await tester.pumpAndSettle();
      expect(find.text('700'), findsOneWidget);
      await tester.tap(find.text('Convert to Gold Coins'));
      await tester.pumpAndSettle();

      expect(find.text('+50 Gold Coins'), findsOneWidget);
      await tester.ensureVisible(find.text('50%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('50%'));
      await tester.pump();
      expect(find.text('+35 Gold Coins'), findsOneWidget);
      await tester.tap(find.text('75%'));
      await tester.pump();
      expect(find.text('+52 Gold Coins'), findsOneWidget);

      Future<void> swipe() async {
        final slider = tester.getRect(find.byType(Slider));
        await tester.dragFrom(
          Offset(slider.left + 24, slider.center.dy),
          Offset(slider.width - 48, 0),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await swipe();
      expect(find.text('COLLECTING COINS…'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.attempts, isEmpty);

      await swipe();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(api.attempts.single['source_amount'], 520);
      expect(find.text('Conversion Successful!'), findsOneWidget);
      expect(find.text('+52 Gold Coins Added'), findsOneWidget);
      expect(find.text('1,152'), findsOneWidget);
      await tester.tap(find.text('Back to Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Open wallet'), findsOneWidget);
    },
  );

  testWidgets(
    'conversion screen still shows zero-state dialer when conversion is unavailable',
    (tester) async {
      final service = WalletConversionService(_WalletApi());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletAccountProvider.overrideWithValue(_account),
            walletBalanceProvider.overrideWith(
              (ref) async => const WalletBalance(
                silver: 0,
                gold: 0,
                hasSeparateBalances: true,
                silverPerGold: 10,
                lifetimeEarnedInr: 0,
              ),
            ),
            walletConversionServiceProvider.overrideWithValue(service),
            walletConversionOptionsProvider.overrideWith(
              (ref) async => const WalletConversionOptions(
                available: false,
                rate: 10,
                minimum: 10,
                maximum: 0,
                message: 'Earn at least 10 Silver Coins to convert.',
              ),
            ),
          ],
          child: const MaterialApp(
            home: SilverConversionScreen(account: _account, silverBalance: 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Earn at least 10 Silver Coins to convert.'),
        findsOneWidget,
      );
      expect(find.text('Silver Coins'), findsOneWidget);
      expect(find.text('+0 Gold Coins'), findsOneWidget);
      expect(find.text('Remaining Silver: 0'), findsOneWidget);
    },
  );

  testWidgets(
    'SilverCoinsClaimDialog displays breakdown, claims coins, and triggers Gold conversion',
    (tester) async {
      var confirmed = false;
      var converted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSilverCoinsClaimPopup(
                  context,
                  coinsToClaim: 50,
                  currentSilverBalance: 700,
                  rewardSourceTitle: 'Completed 7-day meal finisher challenge.',
                  onCoinsClaimed: () => confirmed,
                  onConvertToGold: () => converted = true,
                ),
                child: const Text('Show Claim'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Claim'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('SILVER COIN REWARD'), findsOneWidget);
      expect(find.text('TASK REWARD UNLOCKED'), findsOneWidget);
      expect(find.text('+50 Silver Coins'), findsNWidgets(2));
      expect(find.text('700'), findsOneWidget);
      expect(find.text('Updated Balance'), findsNothing);

      await tester.tap(find.text('Claim +50 Silver Coins'));
      await tester.pump();
      expect(find.text('Could not confirm this reward. Try again.'), findsOneWidget);
      expect(find.text('Added to Wallet!'), findsNothing);
      expect(converted, isFalse);
      confirmed = true;

      await tester.ensureVisible(find.text('Convert to Gold Coins →'));
      await tester.pump();
      await tester.tap(find.text('Convert to Gold Coins →'));
      await tester.pump();
      expect(find.text('Added to Wallet!'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 650));
      await tester.pump();
      expect(converted, isTrue);
    },
  );

  test('WalletConversionOptions.snap handles maximum < minimum safely', () {
    const options = WalletConversionOptions(
      available: true,
      rate: 10,
      minimum: 10,
      maximum: 5,
    );
    expect(options.snap(5), 0);

    const zeroMax = WalletConversionOptions(
      available: true,
      rate: 10,
      minimum: 10,
      maximum: 0,
    );
    expect(zeroMax.snap(10), 0);
  });

  testWidgets('ClubWalletCard routes Silver and Gold rows to matching coin', (
    tester,
  ) async {
    final tappedCoins = <WalletCoin>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          walletAccountProvider.overrideWithValue(_account),
          walletBalanceProvider.overrideWith(
            (ref) async => const WalletBalance(
              silver: 700,
              gold: 1100,
              hasSeparateBalances: true,
              silverPerGold: 10,
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ClubWalletCard(onActivityTap: tappedCoins.add),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Silver Coins balance'));
    await tester.tap(find.text('Gold Coins balance'));
    expect(tappedCoins, [WalletCoin.silver, WalletCoin.gold]);
  });

  testWidgets('WalletActivityScreen(coin: null) shows filter chips', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          walletAccountProvider.overrideWithValue(_account),
          walletActivityProvider(0).overrideWith(
            (ref) async => const WalletActivityPage(
              items: [],
              total: 0,
              limit: 20,
              offset: 0,
            ),
          ),
          walletFilteredActivityProvider((
            offset: 0,
            coin: null,
            filter: WalletActivityFilter.earned,
          )).overrideWith(
            (ref) async => const WalletActivityPage(
              items: [],
              total: 0,
              limit: 20,
              offset: 0,
            ),
          ),
        ],
        child: const MaterialApp(home: WalletActivityScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('All'), findsOneWidget);
    expect(find.text('Earned'), findsOneWidget);
    expect(find.text('Spent'), findsOneWidget);

    await tester.tap(find.text('Earned'));
    await tester.pumpAndSettle();
    expect(find.text('No wallet activity yet.'), findsOneWidget);
  });
}
