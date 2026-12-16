import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth_darwin/types/auth_messages_ios.dart';

enum BiometricResult {
  success,
  failed,
  cancelled,
  lockedOut,
  permanentlyLockedOut,
  notAvailable,
  notEnrolled,
  passcodeNotSet,
}

enum BiometricKind { faceId, touchId, none }

class BiometricService {
  BiometricService(this._auth);
  final LocalAuthentication _auth;

  Future<BiometricKind> availableKind() async {
    if (!await _auth.isDeviceSupported()) return BiometricKind.none;
    if (!await _auth.canCheckBiometrics) return BiometricKind.none;
    final types = await _auth.getAvailableBiometrics();
    if (types.contains(BiometricType.face)) return BiometricKind.faceId;
    if (types.contains(BiometricType.fingerprint) ||
        types.contains(BiometricType.strong)) {
      return BiometricKind.touchId;
    }
    return BiometricKind.none;
  }

  Future<BiometricResult> authenticate({required String reason}) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false, // allow device passcode fallback
          stickyAuth: true, // survive app backgrounding mid-prompt
          useErrorDialogs: true,
        ),
        authMessages: const [
          IOSAuthMessages(
            cancelButton: 'Use password',
            goToSettingsButton: 'Settings',
            goToSettingsDescription:
                'Set up Face ID in Settings to unlock Health Tribe faster.',
            lockOut: 'Face ID is locked. Unlock your iPhone with your passcode.',
          ),
        ],
      );
      return ok ? BiometricResult.success : BiometricResult.failed;
    } on PlatformException catch (e) {
      return switch (e.code) {
        auth_error.notAvailable || 'NotAvailable' => BiometricResult.notAvailable,
        auth_error.notEnrolled || 'NotEnrolled' => BiometricResult.notEnrolled,
        auth_error.passcodeNotSet || 'PasscodeNotSet' => BiometricResult.passcodeNotSet,
        auth_error.lockedOut || 'LockedOut' => BiometricResult.lockedOut,
        auth_error.permanentlyLockedOut || 'PermanentlyLockedOut' => BiometricResult.permanentlyLockedOut,
        'Canceled' || 'UserCanceled' || 'UserCancel' || 'SystemCanceled' || 'SystemCancel' => BiometricResult.cancelled,
        _ => BiometricResult.failed,
      };
    }
  }
}

final biometricServiceProvider = Provider<BiometricService>((ref) {
  return BiometricService(LocalAuthentication());
});

final biometricKindProvider = FutureProvider<BiometricKind>((ref) {
  return ref.watch(biometricServiceProvider).availableKind();
});
