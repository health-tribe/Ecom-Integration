import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:health_tribe_app/core/theme/app_colors.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/community_guidelines_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/privacy_policy_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/terms_conditions_page.dart';
import 'phone_login_page.dart';

class TermsAcceptancePage extends ConsumerStatefulWidget {
  final VoidCallback? onAccepted;
  final bool navigateToLoginOnAccept;

  const TermsAcceptancePage({
    super.key,
    this.onAccepted,
    this.navigateToLoginOnAccept = true,
  });

  @override
  ConsumerState<TermsAcceptancePage> createState() =>
      _TermsAcceptancePageState();
}

class _TermsAcceptancePageState extends ConsumerState<TermsAcceptancePage> {
  // Checkbox starts UNCHECKED by default
  bool _isAccepted = false;
  bool _isLoading = false;
  String? _errorMessage;

  Future<void> _handleContinue() async {
    if (!_isAccepted || _isLoading) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final service = ref.read(termsAcceptanceServiceProvider);
      final result = await service.recordAcceptance(
        version: service.currentTermsVersion,
        source: 'terms_acceptance_gate',
      );

      if (!mounted) return;

      if (!result.success) {
        setState(() {
          _errorMessage =
              result.errorMessage ?? 'Failed to record terms acceptance.';
          _isLoading = false;
        });
        return;
      }

      if (widget.onAccepted != null) {
        widget.onAccepted!();
      } else if (widget.navigateToLoginOnAccept) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const PhoneLoginPage()),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'An unexpected error occurred: $e';
        _isLoading = false;
      });
    }
  }

  void _openTerms() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const TermsConditionsPage()));
  }

  void _openPrivacy() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyPage()));
  }

  void _openGuidelines() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CommunityGuidelinesPage()));
  }

  Widget _buildPolicyTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE5E5E5), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFF14AE5C).withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: const Color(0xFF1E7A4B), size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1A1A1A),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF6B6B6B),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 15,
              color: Color(0xFFB0B0B0),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F6F2),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight - 40,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 12),
                          Center(
                            child: SvgPicture.asset(
                              'assets/images/Logo.svg',
                              width: 80,
                              colorFilter: const ColorFilter.mode(
                                Color(0xFF1E7A4B),
                                BlendMode.srcIn,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Text(
                            'Welcome to Health Tribe',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF1A1A1A),
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Please review and accept our Terms of Use, Privacy Policy, and Community Guidelines before continuing.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF555555),
                              fontSize: 14,
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 24),

                          // Policy links
                          _buildPolicyTile(
                            icon: Icons.description_outlined,
                            title: 'Terms of Use (EULA)',
                            subtitle:
                                'Terms governing service usage and user content',
                            onTap: _openTerms,
                          ),
                          const SizedBox(height: 12),
                          _buildPolicyTile(
                            icon: Icons.privacy_tip_outlined,
                            title: 'Privacy Policy',
                            subtitle:
                                'How we collect, protect, and respect your data',
                            onTap: _openPrivacy,
                          ),
                          const SizedBox(height: 12),
                          _buildPolicyTile(
                            icon: Icons.group_outlined,
                            title: 'Community Guidelines',
                            subtitle:
                                'Zero tolerance for abusive or objectionable content',
                            onTap: _openGuidelines,
                          ),

                          const Spacer(),
                          const SizedBox(height: 20),

                          if (_errorMessage != null) ...[
                            Container(
                              key: const Key('terms_error_container'),
                              padding: const EdgeInsets.all(12),
                              margin: const EdgeInsets.only(bottom: 14),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFEBEE),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0xFFFFCDD2),
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.error_outline_rounded,
                                    color: Colors.redAccent,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      _errorMessage!,
                                      key: const Key('terms_error_text'),
                                      style: const TextStyle(
                                        color: Color(0xFFC62828),
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],

                          // Checkbox row (Starts UNCHECKED)
                          InkWell(
                            key: const Key('terms_checkbox_tap_target'),
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              setState(() {
                                _isAccepted = !_isAccepted;
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: Checkbox(
                                      key: const Key('terms_checkbox'),
                                      value: _isAccepted,
                                      activeColor: const Color(0xFF14AE5C),
                                      checkColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      onChanged: (val) {
                                        setState(() {
                                          _isAccepted = val ?? false;
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  const Expanded(
                                    child: Padding(
                                      padding: EdgeInsets.only(top: 4),
                                      child: Text(
                                        'I have read, understood, and accept Health Tribe\'s Terms of Use, Privacy Policy, and Community Guidelines.',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          height: 1.45,
                                          color: Color(0xFF222222),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Continue button (DISABLED until checkbox is checked)
                          SizedBox(
                            width: double.infinity,
                            height: 54,
                            child: ElevatedButton(
                              key: const Key('terms_continue_button'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _isAccepted
                                    ? const Color(0xFF14AE5C)
                                    : const Color(0xFFCCCCCC),
                                disabledBackgroundColor: const Color(
                                  0xFFD4D4D4,
                                ),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(27),
                                ),
                              ),
                              onPressed: _isAccepted && !_isLoading
                                  ? _handleContinue
                                  : null,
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
                                      'Agree & Continue',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
