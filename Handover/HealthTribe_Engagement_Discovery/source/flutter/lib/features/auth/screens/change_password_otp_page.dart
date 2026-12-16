import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:health_tribe_app/core/services/user_alias_service.dart';

/// OTP-based password change. Replaces the deprecated /api/auth/update-password
/// (which now returns 410 Gone) with the v4.2 two-step flow:
///   1. POST /api/user/changepassword/request-otp  → SMS OTP to registered mobile
///   2. POST /api/user/changepassword              → verify OTP + set new password
///
/// Stages:
///   _Stage.trigger — single CTA: "Send OTP"
///   _Stage.verify  — masked mobile + 6-box OTP + new password + confirm + countdown
///
/// Reachable from [EditProfilePage] via Navigator.push.
class ChangePasswordOtpPage extends StatefulWidget {
  const ChangePasswordOtpPage({super.key});

  @override
  State<ChangePasswordOtpPage> createState() => _ChangePasswordOtpPageState();
}

enum _Stage { trigger, verify }

class _ChangePasswordOtpPageState extends State<ChangePasswordOtpPage> {
  static const _surface = Color(0xFFF6F5F2);
  static const _primary = Color(0xFF26C86B);
  static const _disabled = Color(0xFF9EDDB8);
  static const _label = Color(0xFF333333);
  static const _muted = Color(0xFF6B6B6B);

  // OTP TTL = 5 minutes; resend cooldown = 60 s
  static const Duration _otpTtl = Duration(seconds: 300);
  static const int _resendAfter = 60;

  _Stage _stage = _Stage.trigger;
  bool _busy = false;
  String? _maskedMobile;

  // OTP entry
  final List<TextEditingController> _otpCtrls = List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _otpFocus = List.generate(6, (_) => FocusNode());

  // Password entry
  final TextEditingController _passwordCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  bool _obscurePwd = true;
  bool _obscureConfirm = true;

  // Countdown
  Timer? _ticker;
  DateTime? _expiresAt;
  int _resendIn = _resendAfter;

  @override
  void dispose() {
    _ticker?.cancel();
    for (final c in _otpCtrls) {
      c.dispose();
    }
    for (final f in _otpFocus) {
      f.dispose();
    }
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _startTimers() {
    _ticker?.cancel();
    _expiresAt = DateTime.now().add(_otpTtl);
    _resendIn = _resendAfter;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        if (_resendIn > 0) _resendIn -= 1;
      });
      if (_remainingMs <= 0) {
        _ticker?.cancel();
        if (mounted) setState(() {});
      }
    });
  }

  int get _remainingMs => _expiresAt == null ? 0 : _expiresAt!.difference(DateTime.now()).inMilliseconds;

  String get _countdownLabel {
    final ms = _remainingMs.clamp(0, _otpTtl.inMilliseconds);
    final s = (ms / 1000).floor();
    final m = (s ~/ 60).toString();
    final ss = (s % 60).toString().padLeft(2, '0');
    return '$m:$ss';
  }

  String get _otpString => _otpCtrls.map((c) => c.text.trim()).join();

  bool get _otpComplete => _otpString.length == 6 && RegExp(r'^\d{6}$').hasMatch(_otpString);
  bool get _passwordValid => _passwordCtrl.text.trim().length >= 6;
  bool get _confirmMatches => _passwordCtrl.text.trim() == _confirmCtrl.text.trim();
  bool get _canSubmit => _otpComplete && _passwordValid && _confirmMatches && _remainingMs > 0;

  // ---------- Stage A: trigger ----------

  Future<void> _sendOtp() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await UserAliasService.requestPasswordChangeOtp();
      if (!mounted) return;
      _maskedMobile = result.mobileMasked;
      setState(() {
        _stage = _Stage.verify;
        _busy = false;
      });
      _startTimers();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('OTP sent to $_maskedMobile')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(e);
    }
  }

  // ---------- Stage B: verify ----------

  Future<void> _resend() async {
    if (_resendIn > 0 || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await UserAliasService.requestPasswordChangeOtp();
      if (!mounted) return;
      _maskedMobile = result.mobileMasked;
      for (final c in _otpCtrls) {
        c.clear();
      }
      _otpFocus.first.requestFocus();
      _startTimers();
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('OTP resent.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(e);
    }
  }

  Future<void> _confirm() async {
    if (_busy || !_canSubmit) return;
    setState(() => _busy = true);
    try {
      await UserAliasService.changePassword(
        otp: _otpString,
        newPassword: _passwordCtrl.text.trim(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password updated.')),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _showError(e);
    }
  }

  void _showError(Object err) {
    final raw = err is Exception ? err.toString().replaceFirst('Exception: ', '') : err.toString();
    String msg;
    if (raw.contains('OTP_EXPIRED') || raw.contains('expired')) {
      msg = 'Code expired. Tap Resend to get a new one.';
      // Clear OTP boxes so user retypes
      for (final c in _otpCtrls) {
        c.clear();
      }
      _otpFocus.first.requestFocus();
    } else if (raw.contains('INVALID_OTP') || raw.contains('Invalid OTP')) {
      msg = 'Wrong code. Try again.';
      for (final c in _otpCtrls) {
        c.clear();
      }
      _otpFocus.first.requestFocus();
    } else if (raw.contains('TOO_MANY_ATTEMPTS') || raw.contains('Too many')) {
      msg = 'Too many wrong tries. Tap Resend for a new code.';
    } else if (raw.contains('mobile') || raw.contains('No mobile')) {
      msg = 'No mobile number is on your profile. Use Forgot password from sign-in instead.';
    } else if (raw.contains('Too many requests') || raw.contains('429')) {
      msg = 'Too many requests. Wait a minute before trying again.';
    } else {
      msg = raw.isEmpty ? 'Something went wrong. Try again.' : raw;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  // ---------- Build ----------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _surface,
      appBar: AppBar(
        backgroundColor: _surface,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: _label),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text(
          'Change Password',
          style: TextStyle(color: _label, fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          child: _stage == _Stage.trigger ? _buildTrigger() : _buildVerify(),
        ),
      ),
    );
  }

  Widget _buildTrigger() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        const Text(
          'Verify it\'s you',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: _label),
        ),
        const SizedBox(height: 10),
        const Text(
          'We\'ll send a 6-digit code to your registered mobile to confirm before changing your password.',
          style: TextStyle(fontSize: 14, color: _muted, height: 1.45),
        ),
        const Spacer(),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _busy ? null : _sendOtp,
            style: ElevatedButton.styleFrom(
              backgroundColor: _primary,
              disabledBackgroundColor: _disabled,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            child: _busy
                ? const SizedBox(
                    width: 22, height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  )
                : const Text(
                    'Send OTP',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildVerify() {
    final expired = _remainingMs <= 0;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          const Text(
            'Enter the code',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: _label),
          ),
          const SizedBox(height: 10),
          RichText(
            text: TextSpan(
              style: const TextStyle(fontSize: 14, color: _muted, height: 1.45),
              children: [
                const TextSpan(text: 'We sent a 6-digit code to '),
                TextSpan(
                  text: _maskedMobile ?? 'your mobile',
                  style: const TextStyle(color: _label, fontWeight: FontWeight.w700),
                ),
                const TextSpan(text: '. Enter it below to set a new password.'),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(6, (i) => _otpBox(i)),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                expired ? 'Code expired' : 'Code valid for $_countdownLabel',
                style: TextStyle(fontSize: 12, color: expired ? Colors.redAccent : _muted, fontWeight: FontWeight.w600),
              ),
              GestureDetector(
                onTap: _resendIn > 0 || _busy ? null : _resend,
                child: Text(
                  _resendIn > 0 ? 'Resend in ${_resendIn}s' : 'Resend OTP',
                  style: TextStyle(
                    fontSize: 12,
                    color: _resendIn > 0 ? _muted : _primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),
          _passwordField(
            controller: _passwordCtrl,
            label: 'New Password',
            obscure: _obscurePwd,
            onToggle: () => setState(() => _obscurePwd = !_obscurePwd),
          ),
          const SizedBox(height: 14),
          _passwordField(
            controller: _confirmCtrl,
            label: 'Confirm New Password',
            obscure: _obscureConfirm,
            onToggle: () => setState(() => _obscureConfirm = !_obscureConfirm),
            errorText: _confirmCtrl.text.isNotEmpty && !_confirmMatches ? 'Passwords don\'t match' : null,
          ),
          const SizedBox(height: 8),
          if (_passwordCtrl.text.isNotEmpty && !_passwordValid)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Text('At least 6 characters.', style: TextStyle(fontSize: 12, color: Colors.redAccent)),
            ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _busy || !_canSubmit ? null : _confirm,
              style: ElevatedButton.styleFrom(
                backgroundColor: _primary,
                disabledBackgroundColor: _disabled,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              ),
              child: _busy
                  ? const SizedBox(
                      width: 22, height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : const Text(
                      'Confirm',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _otpBox(int i) {
    return SizedBox(
      width: 46, height: 56,
      child: TextField(
        controller: _otpCtrls[i],
        focusNode: _otpFocus[i],
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(1)],
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: _label),
        decoration: InputDecoration(
          counterText: '',
          filled: true,
          fillColor: Colors.white,
          contentPadding: EdgeInsets.zero,
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.shade300),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _primary, width: 1.5),
          ),
        ),
        onChanged: (v) {
          if (v.isNotEmpty && i < 5) {
            _otpFocus[i + 1].requestFocus();
          } else if (v.isEmpty && i > 0) {
            _otpFocus[i - 1].requestFocus();
          }
          setState(() {});
        },
      ),
    );
  }

  Widget _passwordField({
    required TextEditingController controller,
    required String label,
    required bool obscure,
    required VoidCallback onToggle,
    String? errorText,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        filled: true,
        fillColor: Colors.white,
        errorText: errorText,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: _primary, width: 1.5),
        ),
        suffixIcon: IconButton(
          onPressed: onToggle,
          icon: Icon(obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined),
        ),
      ),
    );
  }
}
