import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import '../domain/auth_controller.dart';
import '../presentation/biometric_service.dart';

class BiometricLockScreen extends ConsumerStatefulWidget {
  final VoidCallback onUnlocked;
  const BiometricLockScreen({Key? key, required this.onUnlocked}) : super(key: key);

  @override
  ConsumerState<BiometricLockScreen> createState() => _BiometricLockScreenState();
}

class _BiometricLockScreenState extends ConsumerState<BiometricLockScreen> with WidgetsBindingObserver {
  bool _isAuthenticating = false;
  int _failures = 0;
  BiometricResult? _lastResult;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Trigger authentication after first frame to avoid dialog collision on start
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _authenticate();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Silently retry when app resumes after backgrounding/system cancellation
      if (_lastResult == BiometricResult.cancelled && !_isAuthenticating) {
        _authenticate();
      }
    }
  }

  Future<void> _authenticate() async {
    if (_isAuthenticating) return;
    setState(() {
      _isAuthenticating = true;
    });

    try {
      final bioService = ref.read(biometricServiceProvider);
      final result = await bioService.authenticate(
        reason: 'Unlock Health Tribe to see your health data',
      );

      _lastResult = result;

      if (!mounted) return;

      switch (result) {
        case BiometricResult.success:
          _failures = 0;
          widget.onUnlocked();
          break;

        case BiometricResult.notAvailable:
          // Disable the setting and fall through to normal login
          final secureStore = ref.read(tokenVaultProvider);
          await secureStore.setBiometricEnabled(false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Biometric hardware is not available. Please log in with password.')),
          );
          await ref.read(authControllerProvider.notifier).logout();
          break;

        case BiometricResult.notEnrolled:
          // Show "Set up Face ID in Settings" with a deep link
          _showSetupBiometricsDialog();
          break;

        case BiometricResult.passcodeNotSet:
          // Block the feature, explain the requirement
          _showPasscodeRequiredDialog();
          break;

        case BiometricResult.lockedOut:
          // 5 failed attempts: Show "Unlock iPhone with passcode", keep session
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Face ID is locked. Please unlock your device with your passcode.'),
              duration: Duration(seconds: 4),
            ),
          );
          break;

        case BiometricResult.permanentlyLockedOut:
          // Device requires passcode unlock -> force password login
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Biometrics permanently locked. Please log in with password.')),
          );
          await ref.read(authControllerProvider.notifier).logout();
          break;

        case BiometricResult.cancelled:
          // Stay on gate screen, show retry button
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Authentication cancelled.'), duration: Duration(seconds: 2)),
          );
          break;

        case BiometricResult.failed:
          _failures++;
          if (_failures >= 3) {
            _failures = 0;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Too many failed biometric attempts. Redirecting to password login.')),
            );
            await ref.read(authControllerProvider.notifier).logout();
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Biometric authentication failed. Attempt $_failures/3.')),
            );
          }
          break;
      }
    } finally {
      if (mounted) {
        setState(() {
          _isAuthenticating = false;
        });
      }
    }
  }

  void _showSetupBiometricsDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Setup Biometrics'),
        content: const Text(
          'Face ID / Touch ID is not set up on your device. Set up biometrics in your system Settings to unlock Health Tribe faster.',
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              final secureStore = ref.read(tokenVaultProvider);
              await secureStore.setBiometricEnabled(false);
              await ref.read(authControllerProvider.notifier).logout();
            },
            child: const Text('Use Password'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await openAppSettings();
            },
            style: TextButton.styleFrom(
              textStyle: const TextStyle(fontWeight: FontWeight.bold),
            ),
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  void _showPasscodeRequiredDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Passcode Required'),
        content: const Text(
          'A device passcode is required to use biometric unlock. Please set up a passcode in your system Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              final secureStore = ref.read(tokenVaultProvider);
              await secureStore.setBiometricEnabled(false);
              await ref.read(authControllerProvider.notifier).logout();
            },
            style: TextButton.styleFrom(
              textStyle: const TextStyle(fontWeight: FontWeight.bold),
            ),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: theme.primaryColor.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.fingerprint_rounded,
                    size: 72,
                    color: theme.primaryColor,
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  'Health Tribe Locked',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Authenticate using Face ID or Touch ID to access your health data.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
                  ),
                ),
                const SizedBox(height: 40),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _isAuthenticating ? null : _authenticate,
                    icon: _isAuthenticating
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.lock_open_rounded),
                    label: Text(
                      _isAuthenticating ? 'Verifying...' : 'Unlock with Biometrics',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
