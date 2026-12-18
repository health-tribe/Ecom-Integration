import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/auth_provider.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/auth/screens/usernamepage.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_onboarding_page.dart';
import 'package:pinput/pinput.dart';

class OtpPage extends ConsumerStatefulWidget {
  final String mobile;

  const OtpPage({super.key, required this.mobile});

  @override
  ConsumerState<OtpPage> createState() => _OtpPageState();
}

class _OtpPageState extends ConsumerState<OtpPage> {
  static const MethodChannel _otpAutofillChannel = MethodChannel(
    'health_tribe_app/otp_autofill',
  );

  final TextEditingController _otpController = TextEditingController();
  final FocusNode _otpFocusNode = FocusNode();

  bool _isVerifying = false;
  bool _isResending = false;
  String? _lastVerifiedOtp;
  int _secondsRemaining = 20;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _startTimer();
    _otpAutofillChannel.setMethodCallHandler(_handleOtpAutofillCall);
    unawaited(_startOtpAutofill());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _otpFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _otpAutofillChannel.setMethodCallHandler(null);
    unawaited(_stopOtpAutofill());
    _otpController.dispose();
    _otpFocusNode.dispose();
    super.dispose();
  }

  String get _otpCode => _otpController.text.trim();
  bool get _isOtpComplete => _otpCode.length == 6;
  String get _displayMobile =>
      widget.mobile.startsWith('91') ? '+${widget.mobile}' : widget.mobile;

  Future<void> _startOtpAutofill() async {
    try {
      final appHash = await _otpAutofillChannel.invokeMethod<String>(
        'getAppSignatureHash',
      );
      debugPrint('Health Tribe OTP app hash: ${appHash ?? ''}');

      // Check if an OTP was already received while navigating / pre-started
      final pendingOtp = await _otpAutofillChannel.invokeMethod<String>(
        'getPendingOtp',
      );
      if (pendingOtp != null && pendingOtp.isNotEmpty && mounted) {
        final digits = pendingOtp.replaceAll(RegExp(r'\D'), '');
        if (digits.length == 6) {
          debugPrint(
            'Health Tribe OTP: applying pending OTP from pre-started retriever: $digits',
          );
          _applyOtpCode(digits);
          if (!_isVerifying && _lastVerifiedOtp != digits) {
            await _verifyOtp(digits);
          }
          return;
        }
      }

      await _otpAutofillChannel.invokeMethod<bool>('startSmsRetriever');
    } catch (_) {
      // SMS Retriever is Android-only. Manual OTP entry remains available.
    }
  }

  Future<void> _stopOtpAutofill() async {
    try {
      await _otpAutofillChannel.invokeMethod<bool>('stopSmsRetriever');
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  Future<void> _handleOtpAutofillCall(MethodCall call) async {
    if (call.method != 'onOtp') {
      return;
    }

    final code = call.arguments?.toString().trim() ?? '';
    final digits = code.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 6 || !mounted) {
      return;
    }

    _applyOtpCode(digits);
    if (!_isVerifying && _lastVerifiedOtp != digits) {
      await _verifyOtp(digits);
    }
  }

  void _applyOtpCode(String code) {
    _otpController.text = code;
    FocusScope.of(context).unfocus();
    setState(() {});
  }

  void _startTimer() {
    _timer?.cancel();
    _secondsRemaining = 20;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining == 0) {
        timer.cancel();
        return;
      }
      setState(() => _secondsRemaining -= 1);
    });
  }

  Future<void> _verifyOtp([String? explicitCode]) async {
    final targetCode = (explicitCode ?? _otpCode).trim();
    FocusScope.of(context).unfocus();

    if (targetCode.length != 6) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter the 6-digit OTP.')));
      return;
    }

    // Guard against duplicate concurrent verification requests
    if (_isVerifying || _lastVerifiedOtp == targetCode) {
      return;
    }

    _lastVerifiedOtp = targetCode;
    setState(() => _isVerifying = true);
    try {
      final auth = ref.read(authProvider);
      final response = await auth.verifyOtp(widget.mobile, targetCode);

      if (!mounted) return;

      if (response.success) {
        TextInput.finishAutofillContext();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Phone verified successfully.')),
        );
        _openNextPage(auth);
        return;
      }

      // If verification failed, allow retry with corrected/resubmitted code
      _lastVerifiedOtp = null;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(response.error ?? 'Invalid OTP.')));
    } catch (e) {
      _lastVerifiedOtp = null;
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to verify OTP: $e')));
    } finally {
      if (mounted) {
        setState(() => _isVerifying = false);
      }
    }
  }

  void _openNextPage(AuthProvider auth) {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => const AuthSwitchGate(),
      ),
      (route) => false,
    );
  }

  Future<void> _resendOtp() async {
    if (_secondsRemaining > 0 || _isResending) {
      return;
    }

    setState(() {
      _isResending = true;
      _lastVerifiedOtp = null;
    });
    try {
      final auth = ref.read(authProvider);
      final response = await auth.resendOtp(widget.mobile);

      if (!mounted) return;

      if (response.success) {
        final message = response.data is Map
            ? (response.data as Map)['message']?.toString()
            : null;
        _otpController.clear();
        _otpFocusNode.requestFocus();
        _startTimer();
        unawaited(_startOtpAutofill());
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message ?? 'OTP resent successfully.')),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.error ?? 'Failed to resend OTP.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to resend OTP: $e')));
    } finally {
      if (mounted) {
        setState(() => _isResending = false);
      }
    }
  }

  void _handleBack() {
    Navigator.of(context).maybePop();
  }

  Widget _buildBlurOrb({
    required Color color,
    required double size,
    double? top,
    double? left,
    double? right,
    double? bottom,
  }) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      child: IgnorePointer(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 72, sigmaY: 72),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.9),
            ),
          ),
        ),
      ),
    );
  }

  Widget _otpInput() {
    const textStyle = TextStyle(
      fontSize: 28,
      fontWeight: FontWeight.w600,
      color: Color(0xFF111111),
    );
    final defaultTheme = PinTheme(
      width: 36,
      height: 48,
      textStyle: textStyle,
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Color(0xFF4A4A4A), width: 1.1),
        ),
      ),
    );
    final focusedTheme = defaultTheme.copyDecorationWith(
      border: const Border(
        bottom: BorderSide(color: Color(0xFF1E7A4B), width: 1.6),
      ),
    );

    return AutofillGroup(
      child: Pinput(
        length: 6,
        controller: _otpController,
        focusNode: _otpFocusNode,
        defaultPinTheme: defaultTheme,
        focusedPinTheme: focusedTheme,
        submittedPinTheme: defaultTheme,
        followingPinTheme: defaultTheme,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        separatorBuilder: (index) => const SizedBox(width: 12),
        onChanged: (_) => setState(() {}),
        onCompleted: (pin) {
          FocusScope.of(context).unfocus();
          if (!_isVerifying && _lastVerifiedOtp != pin) {
            unawaited(_verifyOtp(pin));
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final timerLabel = '00:${_secondsRemaining.toString().padLeft(2, '0')}';

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: const Color(0xFFF7F6F2),
      body: Stack(
        children: [
          Positioned.fill(child: Container(color: const Color(0xFFF7F6F2))),
          _buildBlurOrb(
            color: const Color(0xFFF0B528),
            size: 210,
            top: -60,
            right: 72,
          ),
          _buildBlurOrb(
            color: const Color(0xFFF08A1C),
            size: 190,
            top: -58,
            left: -24,
          ),
          _buildBlurOrb(
            color: const Color(0xFF1F59E8),
            size: 245,
            top: 78,
            left: -70,
          ),
          _buildBlurOrb(
            color: const Color(0xFF1EAE59),
            size: 250,
            top: 112,
            right: -55,
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final keyboardInset = MediaQuery.of(context).viewInsets.bottom;

                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(14, 8, 14, 20 + keyboardInset),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight - 28,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                              onPressed: _handleBack,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(
                                Icons.arrow_back_ios_new_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Center(
                            child: SvgPicture.asset(
                              'assets/images/Logo.svg',
                              width: 112,
                              colorFilter: const ColorFilter.mode(
                                Color(0xFFF8EFD1),
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                          const SizedBox(height: 110),
                          const Text(
                            'ENTER THE OTP',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF101010),
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'sent to $_displayMobile',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xAA222222),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 34),
                          Center(child: _otpInput()),
                          const SizedBox(height: 50),

                          Text(
                            _secondsRemaining == 0
                                ? 'Didn\'t receive the code?'
                                : 'Resend code in $timerLabel',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Color(0xAA222222),
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextButton(
                            onPressed: (_secondsRemaining == 0 && !_isResending)
                                ? _resendOtp
                                : null,
                            style: TextButton.styleFrom(
                              foregroundColor: Color(0xFF14AE5C),
                            ),
                            child: Text(
                              _isResending ? 'Sending...' : 'Resend OTP',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 56),
                                backgroundColor: _isOtpComplete
                                    ? Color(0xFF14AE5C)
                                    : AppColors.primary400,
                                disabledBackgroundColor: const Color(
                                  0xFFA9D8B9,
                                ),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(28),
                                ),
                              ),
                              onPressed: (_isVerifying || !_isOtpComplete)
                                  ? null
                                  : _verifyOtp,
                              child: _isVerifying
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text(
                                      'CONFIRM',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
