import 'package:health_tribe_app/core/storage/secure_store.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';

class SecureStorageService {
  Future<void> saveAuthSession({
    required String accessToken,
    required String refreshToken,
    required String userId,
  }) async {
    final tokens = AuthTokens.fromApi({
      'access_token': accessToken,
      'refresh_token': refreshToken,
      'user': {'id': userId},
    });
    await TokenVault.instance.save(tokens);
  }

  Future<String?> getAccessToken() async {
    final tokens = await TokenVault.instance.read();
    return tokens?.accessToken;
  }

  Future<String?> getRefreshToken() async {
    final tokens = await TokenVault.instance.read();
    return tokens?.refreshToken;
  }

  Future<String?> getUserId() async {
    final tokens = await TokenVault.instance.read();
    return tokens?.userId;
  }

  Future<bool> isBiometricEnabled() async {
    return await TokenVault.instance.biometricEnabled;
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    await TokenVault.instance.setBiometricEnabled(enabled);
  }

  Future<void> clearAuth() async {
    await TokenVault.instance.clear();
  }
}

