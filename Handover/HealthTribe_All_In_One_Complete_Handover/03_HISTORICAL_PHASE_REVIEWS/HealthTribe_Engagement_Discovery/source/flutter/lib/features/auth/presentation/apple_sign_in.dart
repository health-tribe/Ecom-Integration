import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import '../data/auth_api.dart';
import '../domain/auth_controller.dart';

String _randomNonce([int length = 32]) {
  const chars =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
  final rnd = Random.secure();
  return List.generate(length, (_) => chars[rnd.nextInt(chars.length)]).join();
}

String _sha256(String input) =>
    sha256.convert(utf8.encode(input)).toString();

class AppleSignInService {
  AppleSignInService(this._ref);
  final Ref _ref;

  Future<void> signIn() async {
    final rawNonce = _randomNonce();

    AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: _sha256(rawNonce), // hashed nonce goes to Apple
      );
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        return; // User canceled the sign-in modal
      }
      rethrow;
    }

    if (credential.identityToken == null) {
      throw StateError('Apple returned no identity token');
    }

    final tokens = await _ref.read(authApiProvider).signInWithApple(
      identityToken: credential.identityToken!,
      authorizationCode: credential.authorizationCode,
      rawNonce: rawNonce, // raw nonce goes to our server
      givenName: credential.givenName,
      familyName: credential.familyName,
      deviceId: await _ref.read(deviceIdProvider.future),
    );

    await _ref
        .read(authControllerProvider.notifier)
        .completeAppleSignIn(tokens);
  }
}

final appleSignInProvider = Provider((ref) => AppleSignInService(ref));
