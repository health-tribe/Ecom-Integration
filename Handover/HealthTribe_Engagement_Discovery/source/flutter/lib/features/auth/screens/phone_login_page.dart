import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:country_flags/country_flags.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/utils/phone_number_formatter.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/community_guidelines_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/privacy_policy_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/terms_conditions_page.dart';
import 'package:health_tribe_app/features/auth/screens/legal_document_page.dart';
import 'package:health_tribe_app/features/auth/screens/otp_page.dart';
import 'package:smart_auth/smart_auth.dart';

class PhoneLoginPage extends ConsumerStatefulWidget {
  const PhoneLoginPage({super.key});

  @override
  ConsumerState<PhoneLoginPage> createState() => _PhoneLoginPageState();
}

class _PhoneLoginPageState extends ConsumerState<PhoneLoginPage> {
  static const String _privacyPolicyText =
      'This is Privacy Policy content for the app. We collect your phone number to verify your account and support secure OTP login.\n\n'
      'We may use basic account and device information to improve app stability, user experience, and support operations. We do not sell your personal data.\n\n'
      'Your information may be processed by trusted service providers only where necessary for authentication, app performance monitoring, and essential communication related to your account.\n\n'
      'By continuing, you agree that your information may be used for verification, account protection, support, and other app-related purposes. You may request clarification or deletion support through the app team.\n';

  static const String _termsAndConditionsText = '''
Welcome to The Health Tribe. These Terms and Conditions govern your use of our website, mobile applications, and services (collectively, the “Services”). By accessing or using The Health Tribe, you agree to comply with and be bound by these Terms. If you do not agree, you must not use our Services.

You must be at least 18 years old to use our Services. By using The Health Tribe, you confirm that you are legally capable of entering into binding contracts and that all information you provide is accurate and complete.

The Health Tribe provides health and wellness content, fitness and nutrition guidance, community forums and support groups, and digital tools for tracking health metrics. All content provided is for informational purposes only and does not constitute medical advice. You should always consult a qualified healthcare professional before making any health-related decisions.

To access certain features, you may be required to create an account. You agree to keep your login credentials confidential, notify us immediately of any unauthorized access, and accept responsibility for all activities under your account. The Health Tribe reserves the right to suspend or terminate accounts that violate these Terms.

You agree not to post false, misleading, or harmful health information, upload viruses or malicious code, harass or harm other users, or use the platform for illegal purposes. The Health Tribe may remove content or restrict access at its sole discretion.

All content on The Health Tribe is provided “as is” for informational purposes. We do not guarantee the accuracy or completeness of the content or any results from fitness or diet programs. Your use of the platform is at your own risk, and The Health Tribe shall not be liable for any injuries, health complications, or misuse of information.

Some services may require payment. By subscribing, you agree that fees are billed in advance, payments are non-refundable unless stated otherwise, and subscriptions may automatically renew unless canceled. The Health Tribe reserves the right to modify pricing with prior notice.

All content, including logos, text, graphics, and software, is the property of The Health Tribe or its licensors and is protected by intellectual property laws. You may not copy, reproduce, or distribute any content without prior permission.

Your use of the Services is also governed by our Privacy Policy, which outlines how your data is collected and used. The Health Tribe may include links to third-party platforms, and we are not responsible for their content, privacy practices, or any resulting damages.

To the maximum extent permitted by law, The Health Tribe shall not be liable for any indirect, incidental, or consequential damages, including loss of data, profits, or personal injury resulting from your use of the Services.

The Health Tribe may suspend or terminate your access if you violate these Terms or if required by law. You may stop using the Services at any time. These Terms shall be governed by the laws of India, and any disputes shall fall under the jurisdiction of the courts in Mumbai, Maharashtra.

We may update these Terms from time to time, and continued use of the Services indicates your acceptance of any changes. For any questions or concerns, you may contact The Health Tribe Support at support@healthtribe.co.in, Mumbai, Maharashtra, India.
''';

  static const MethodChannel _otpAutofillChannel = MethodChannel(
    'health_tribe_app/otp_autofill',
  );

  final TextEditingController _controller = TextEditingController();
  final FocusNode _phoneFocusNode = FocusNode();
  final SmartAuth _smartAuth = SmartAuth.instance;

  bool _isLoading = false;
  bool _hasAcceptedPrivacyPolicy = false;
  bool _hasPromptedPhoneHint = false;
  bool _isRequestingPhoneHint = false;
  bool _userDismissedPhoneHint = false;

  late final TapGestureRecognizer _termsRecognizer;
  late final TapGestureRecognizer _privacyRecognizer;
  late final TapGestureRecognizer _eulaRecognizer;
  late final TapGestureRecognizer _guidelinesRecognizer;

  @override
  void initState() {
    super.initState();
    _termsRecognizer = TapGestureRecognizer()..onTap = _openTerms;
    _privacyRecognizer = TapGestureRecognizer()..onTap = _openPrivacyPolicy;
    _eulaRecognizer = TapGestureRecognizer()..onTap = _openEula;
    _guidelinesRecognizer = TapGestureRecognizer()
      ..onTap = _openCommunityGuidelines;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.text.isEmpty && !_hasPromptedPhoneHint) {
        _requestPhoneNumberHint();
      }
    });
  }

  Future<void> _requestPhoneNumberHint() async {
    if (!Platform.isAndroid) return;
    if (_isRequestingPhoneHint ||
        _hasPromptedPhoneHint ||
        _userDismissedPhoneHint ||
        _controller.text.isNotEmpty) {
      return;
    }

    _hasPromptedPhoneHint = true;
    _isRequestingPhoneHint = true;

    try {
      final res = await _smartAuth.requestPhoneNumberHint();
      final phoneNumber = res.data;
      if (phoneNumber != null && phoneNumber.isNotEmpty && mounted) {
        String digits = phoneNumber.replaceAll(RegExp(r'\D'), '');
        if (digits.length > 10 && digits.startsWith('91')) {
          digits = digits.substring(2);
        } else if (digits.length == 11 && digits.startsWith('0')) {
          digits = digits.substring(1);
        }
        if (digits.length > 10) {
          digits = digits.substring(0, 10);
        }
        setState(() {
          _controller.text = digits;
          _controller.selection = TextSelection.collapsed(
            offset: digits.length,
          );
        });
      } else {
        // User dismissed the hint dialog or tapped Cancel / X
        _userDismissedPhoneHint = true;
        if (mounted && _controller.text.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_phoneFocusNode.hasFocus) {
              _phoneFocusNode.requestFocus();
            }
          });
        }
      }
    } catch (_) {
      _userDismissedPhoneHint = true;
      if (mounted && _controller.text.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_phoneFocusNode.hasFocus) {
            _phoneFocusNode.requestFocus();
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRequestingPhoneHint = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _termsRecognizer.dispose();
    _privacyRecognizer.dispose();
    _eulaRecognizer.dispose();
    _guidelinesRecognizer.dispose();
    _phoneFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  String get _normalizedMobile => '91${_controller.text.trim()}';
  bool get _isContinueEnabled => !_isLoading && _hasAcceptedPrivacyPolicy;

  Future<void> _openPolicySheet({
    required String title,
    required String description,
  }) async {
    bool hasAcceptedInsideSheet = _hasAcceptedPrivacyPolicy;

    final accepted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) {
        final bottomSafePadding = MediaQuery.of(context).viewPadding.bottom;
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              top: false,
              child: FractionallySizedBox(
                heightFactor: 0.88,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    14,
                    20,
                    bottomSafePadding + 20,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 48,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Text(
                            description,
                            style: const TextStyle(
                              fontSize: 14,
                              height: 1.6,
                              color: Colors.black87,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          setSheetState(() {
                            hasAcceptedInsideSheet = !hasAcceptedInsideSheet;
                          });
                        },
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Checkbox(
                              value: hasAcceptedInsideSheet,
                              activeColor: const Color(0xFF1E7A4B),
                              checkColor: Colors.white,
                              onChanged: (value) {
                                setSheetState(() {
                                  hasAcceptedInsideSheet = value ?? false;
                                });
                              },
                            ),
                            const Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: Text(
                                  'I have read and accept this policy.',
                                  style: TextStyle(fontSize: 14),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 54),
                            backgroundColor: const Color(0xFF1E7A4B),
                            disabledBackgroundColor: Colors.grey.shade300,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: hasAcceptedInsideSheet
                              ? () => Navigator.of(context).pop(true)
                              : null,
                          child: const Text(
                            'Accept & Continue',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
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
        );
      },
    );

    if (!mounted || accepted != true) return;

    setState(() {
      _hasAcceptedPrivacyPolicy = true;
    });
  }

  void _openPrivacyPolicy() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const PrivacyPolicyPage()),
    );
  }

  void _openTerms() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const TermsConditionsPage()),
    );
  }

  void _openCommunityGuidelines() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CommunityGuidelinesPage()));
  }

  void _openEula() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const LegalDocumentPage(
          title: 'End-User Licence Agreement',
          content: HealthTribeLegalDocuments.eula,
        ),
      ),
    );
  }

  Future<void> _sendOtp() async {
    if (_isLoading) return;
    TextInput.finishAutofillContext();
    FocusScope.of(context).unfocus();

    if (!_hasAcceptedPrivacyPolicy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please accept the privacy policy first.'),
        ),
      );
      return;
    }

    try {
      ref.read(termsAcceptedNotifierProvider.notifier).recordAcceptance();
    } catch (_) {}

    final rawPhone = _controller.text.trim();
    if (rawPhone.length != 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid 10-digit phone number.')),
      );
      return;
    }

    // Pre-start SMS Retriever before sending OTP request so arriving SMS is caught early
    if (Platform.isAndroid) {
      try {
        unawaited(_otpAutofillChannel.invokeMethod<bool>('startSmsRetriever'));
      } catch (_) {}
    }

    setState(() => _isLoading = true);

    try {
      final auth = ref.read(authProvider);
      final response = await auth.sendOtp(_normalizedMobile);

      debugPrint(
        'HealthTribe OTP Debug: sendOtp response success=${response.success}, statusCode=${response.statusCode}, error=${response.error}, data=${response.data}',
      );

      if (!mounted) return;

      if (response.success) {
        final message = response.data is Map
            ? (response.data as Map)['message']?.toString()
            : null;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message ?? 'OTP sent successfully.')),
        );
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => OtpPage(mobile: _normalizedMobile)),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(response.error ?? 'Failed to send OTP.')),
      );
    } catch (e, stackTrace) {
      debugPrint('HealthTribe OTP Debug: sendOtp caught exception: $e');
      debugPrint('$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to send OTP: $e')));
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _handleBack() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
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

  Widget _buildPhoneRow() {
    return AutofillGroup(
      child: Row(
        children: [
          Container(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.38),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: const Color(0xFF2A2A2A), width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '+91',
                  style: TextStyle(
                    color: Color(0xFF141414),
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 5),
                CountryFlag.fromCountryCode(
                  'IN',
                  theme: const ImageTheme(
                    width: 20,
                    height: 14,
                    shape: RoundedRectangle(2),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Color(0xFF141414),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.38),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: const Color(0xFF2A2A2A), width: 1.2),
              ),
              alignment: Alignment.centerLeft,
              child: TextField(
                controller: _controller,
                focusNode: _phoneFocusNode,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                autofillHints: const [
                  AutofillHints.telephoneNumber,
                  AutofillHints.telephoneNumberNational,
                  AutofillHints.telephoneNumberDevice,
                ],
                inputFormatters: const [IndianPhoneNumberAutofillFormatter()],
                onSubmitted: (_) {
                  TextInput.finishAutofillContext();
                  if (_isContinueEnabled) {
                    _sendOtp();
                  }
                },
                decoration: const InputDecoration(
                  hintText: 'Enter your phone number',
                  border: InputBorder.none,
                  isDense: true,
                ),
                style: const TextStyle(
                  color: Color(0xFF141414),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConsentRow() {
    const copyStyle = TextStyle(
      fontSize: 13.5,
      height: 1.45,
      color: Color(0xFF222222),
      fontWeight: FontWeight.w500,
    );
    const linkStyle = TextStyle(
      fontSize: 13.5,
      height: 1.45,
      color: Color(0xFF2B8A57),
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: Color(0xFF2B8A57),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () {
            setState(() {
              _hasAcceptedPrivacyPolicy = !_hasAcceptedPrivacyPolicy;
            });
          },
          child: Container(
            width: 22,
            height: 22,
            margin: const EdgeInsets.only(top: 2),
            decoration: BoxDecoration(
              color: _hasAcceptedPrivacyPolicy
                  ? const Color(0xFF14AE5C)
                  : Colors.white.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: const Color(0xFF414141), width: 1.2),
            ),
            child: _hasAcceptedPrivacyPolicy
                ? const Icon(Icons.check, size: 15, color: Colors.white)
                : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(
            TextSpan(
              style: copyStyle,
              children: [
                const TextSpan(text: "I agree to Health Tribe's "),
                TextSpan(
                  text: 'Terms & Conditions',
                  style: linkStyle,
                  recognizer: _termsRecognizer,
                ),
                const TextSpan(text: ', '),
                TextSpan(
                  text: 'Privacy Policy',
                  style: linkStyle,
                  recognizer: _privacyRecognizer,
                ),
                const TextSpan(text: ', '),
                TextSpan(
                  text: 'EULA',
                  style: linkStyle,
                  recognizer: _eulaRecognizer,
                ),
                const TextSpan(text: ', and '),
                TextSpan(
                  text: 'Community Guidelines',
                  style: linkStyle,
                  recognizer: _guidelinesRecognizer,
                ),
                const TextSpan(text: '.'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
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
                          const SizedBox(height: 18),
                          const Text(
                            'Welcome to Health Tribe',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              shadows: [
                                Shadow(
                                  color: Color(0x33000000),
                                  blurRadius: 14,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 58),
                          const Text(
                            'LOGIN',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF101010),
                              fontSize: 24,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 28),
                          _buildPhoneRow(),
                          const Spacer(),
                          _buildConsentRow(),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 56),
                                backgroundColor: _isContinueEnabled
                                    ? Color(0xFF14AE5C)
                                    : AppColors.primary400,
                                disabledBackgroundColor: const Color(
                                  0xFFD4D4D4,
                                ),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(28),
                                ),
                              ),
                              onPressed: _isContinueEnabled ? _sendOtp : null,
                              child: _isLoading
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text(
                                      'LOGIN',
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
