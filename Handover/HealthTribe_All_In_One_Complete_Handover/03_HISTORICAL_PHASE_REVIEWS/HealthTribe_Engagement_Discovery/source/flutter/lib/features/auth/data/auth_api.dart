import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
 
class AuthApi {
  AuthApi(this._api);
  final ApiClient _api;
 
  Future<AuthTokens> signInWithPassword({
    required String email,
    required String password,
    required String deviceId,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/auth/login',
      body: {
        'email': email.trim().toLowerCase(),
        'password': password,
        'device_id': deviceId,
        'platform': 'ios',
      },
      skipAuth: true,
    );
    return AuthTokens.fromApi(data);
  }
 
  /// Railway verifies the Apple identity token against Apple's JWKS,
  /// then exchanges it for a Supabase session.
  Future<AuthTokens> signInWithApple({
    required String identityToken,
    required String authorizationCode,
    required String rawNonce,
    String? givenName,
    String? familyName,
    required String deviceId,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/auth/apple',
      body: {
        'identity_token': identityToken,
        'authorization_code': authorizationCode,
        'nonce': rawNonce,
        'given_name': givenName,
        'family_name': familyName,
        'device_id': deviceId,
      },
      skipAuth: true,
    );
    return AuthTokens.fromApi(data);
  }
 
  Future<void> logout(String refreshToken) =>
      _api.post('/auth/logout', body: {'refresh_token': refreshToken});
}
 
final authApiProvider = Provider<AuthApi>((ref) {
  return AuthApi(ref.watch(apiClientProvider));
});
