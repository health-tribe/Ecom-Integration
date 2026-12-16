import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_hooks.dart';
import 'package:health_tribe_app/core/utils/request_id.dart';
import 'package:health_tribe_app/features/rewards/models/wallet_conversion.dart';
import 'package:health_tribe_app/features/rewards/providers/wallet_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final walletConversionServiceProvider = Provider<WalletConversionService>((
  ref,
) {
  return WalletConversionService(ref.watch(apiClientProvider));
});

final walletConversionOptionsProvider =
    FutureProvider.autoDispose<WalletConversionOptions?>((ref) {
      if (ref.watch(walletAccountProvider) == null) return null;
      return ref.watch(walletConversionServiceProvider).options();
    });

class WalletConversionService {
  WalletConversionService(this._client);

  final ApiClient _client;
  final Set<String> _inFlight = {};
  static const _path = '/api/wallet/conversion';

  static bool isExecutionRejection(int? status) =>
      status == 403 || status == 409 || status == 422;

  Future<WalletConversionOptions> options() async =>
      WalletConversionOptions.fromJson(
        await _client.get<Map<String, dynamic>>('$_path/options'),
      );

  Future<WalletConversionRequest> preview(int silver) async =>
      WalletConversionRequest.fromQuote(
        RequestId.generate(),
        await _client.post<Map<String, dynamic>>(
          '$_path/preview',
          body: {'source_amount': silver},
        ),
      );

  String _key(String account) => 'wallet_conversion_pending_v1_$account';

  WalletConversionRequest? _stored(SharedPreferences prefs, String account) {
    final raw = prefs.getString(_key(account));
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return WalletConversionRequest.fromQuote(
      json['idempotency_key'] as String,
      json,
    );
  }

  Future<WalletConversionRequest?> pending(String account) async =>
      _stored(await SharedPreferences.getInstance(), account);

  Future<WalletConversionReceipt> convert(
    String account,
    WalletConversionRequest request,
  ) async {
    if (!_inFlight.add(account))
      throw StateError('A conversion is already running.');
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = _stored(prefs, account);
      if (existing != null && existing.id != request.id) {
        throw StateError('Finish the previous conversion first.');
      }
      if (existing == null &&
          !await prefs.setString(_key(account), jsonEncode(request.toJson()))) {
        throw StateError('Could not secure the conversion for retry.');
      }
      try {
        final json = await _client.post<Map<String, dynamic>>(
          '$_path/execute',
          body: request.executeBody(account),
        );
        final result = WalletConversionReceipt.fromJson(json, request);
        await prefs.remove(_key(account));
        unawaited(EngagementHooks.onWalletUpdated());
        return result;
      } on ApiException catch (error) {
        if (isExecutionRejection(error.status)) {
          await prefs.remove(_key(account));
        }
        rethrow;
      }
    } finally {
      _inFlight.remove(account);
    }
  }
}
