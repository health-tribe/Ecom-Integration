import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/account_lifecycle/models/account_lifecycle_status.dart';

class AccountLifecycleService {
  AccountLifecycleService(this._api);

  final ApiClient _api;

  Future<AccountLifecycleStatus> getStatus() async {
    final data = await _api.get<Map<String, dynamic>>('/v1/account/status');

    return AccountLifecycleStatus.fromJson(data);
  }

  Future<OtpRequestResult> requestOtp({required String action}) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/v1/account/request-otp',
        body: <String, dynamic>{'action': action},
      );

      return OtpRequestResult(
        maskedMobile: _firstNonEmpty(data, const [
          'mobile_masked',
          'masked_mobile',
          'maskedMobile',
        ]),
        message: _firstNonEmpty(data, const ['message', 'detail']),
      );
    } catch (e) {
      rethrow;
    }
  }

  Future<void> deactivate() async {
    await _api.post<Map<String, dynamic>>(
      '/v1/account/deactivate',
      body: <String, dynamic>{},
    );
  }

  Future<void> reactivate() async {
    await _api.post<Map<String, dynamic>>(
      '/v1/account/reactivate',
      body: <String, dynamic>{},
    );
  }

  Future<void> requestDeletion({required String otp, String? reason}) async {
    await _api.post<Map<String, dynamic>>(
      '/v1/account/request-delete',
      body: <String, dynamic>{
        'otp': otp,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
  }

  Future<void> cancelDeletion() async {
    await _api.post<Map<String, dynamic>>(
      '/v1/account/cancel-delete',
      body: <String, dynamic>{},
    );
  }

  static String? _firstNonEmpty(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final value = data[key];

      if (value != null && value.toString().trim().isNotEmpty) {
        return value.toString().trim();
      }
    }

    return null;
  }
}

class OtpRequestResult {
  const OtpRequestResult({this.maskedMobile, this.message});

  final String? maskedMobile;
  final String? message;
}
