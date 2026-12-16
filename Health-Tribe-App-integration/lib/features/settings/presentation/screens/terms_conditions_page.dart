import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class TermsConditionsPage extends StatefulWidget {
  const TermsConditionsPage({super.key});

  @override
  State<TermsConditionsPage> createState() => _TermsConditionsPageState();
}

class _TermsConditionsPageState extends State<TermsConditionsPage> {
  Future<void> _launchEmail() async {
    final Uri uri = Uri.parse('mailto:support@healthtribe.co.in');
    try {
      final success = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open mail client.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    }
  }

  void _copyEmail() {
    Clipboard.setData(const ClipboardData(text: 'support@healthtribe.co.in'));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Email copied to clipboard!'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = const Color(0xFF2D6A4F);
    final secondaryColor = const Color(0xFF40916C);

    return Scaffold(
      backgroundColor: const Color(0xFFF6F5F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F5F2),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF252525),
            size: 22,
          ),
        ),
        title: const Text(
          'Terms & Conditions',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Card with Gradient
              Container(
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [primaryColor, secondaryColor],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: primaryColor.withOpacity(0.15),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.gavel_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Terms & Conditions',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Rules governing platform usage',
                                style: TextStyle(
                                  color: Color(0xFFC7E2D4),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'Last updated: February 2026',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Section Cards
              _buildSectionCard(
                sectionNumber: '1',
                title: 'Acceptance of Terms',
                child: const Text(
                  'By accessing and using The Health Tribe platform ("Service"), you agree to be bound by these Terms and Conditions. If you do not agree, please do not use the Service.',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF444444),
                    height: 1.45,
                  ),
                ),
              ),

              _buildSectionCard(
                sectionNumber: '2',
                title: 'Services',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'The Health Tribe provides:',
                      style: TextStyle(
                        fontSize: 14,
                        color: Color(0xFF444444),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildServiceBullet(
                      title: 'Wellness Programs',
                      description:
                          'Structured lifestyle medicine programs for chronic disease reversal.',
                    ),
                    _buildServiceBullet(
                      title: 'Expert Consultations',
                      description: 'Access to certified health professionals.',
                    ),
                    _buildServiceBullet(
                      title: 'Health Dashboard',
                      description:
                          'Tools for tracking vitals, lab reports, and wellness metrics.',
                    ),
                    _buildServiceBullet(
                      title: 'Educational Content',
                      description:
                          'Masterclasses and learning modules on health topics.',
                    ),
                  ],
                ),
              ),

              _buildSectionCard(
                sectionNumber: '3',
                title: 'User Accounts',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTextBullet(
                      'You must provide accurate and complete registration information.',
                    ),
                    _buildTextBullet(
                      'You are responsible for maintaining the confidentiality of your account credentials.',
                    ),
                    _buildTextBullet(
                      'You must be at least 18 years of age to use the Service.',
                    ),
                  ],
                ),
              ),

              // Medical Disclaimer styled as a highly visible warning block
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFECE0), // Soft warning background
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFFFFCCAC),
                    width: 1.2,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Color(0xFFD6682A),
                          size: 24,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '4. Health Disclaimer',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFFD6682A),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'The Health Tribe provides wellness and lifestyle guidance. Our services are not a substitute for professional medical advice, diagnosis, or treatment. Always consult your physician before making health decisions.',
                      style: TextStyle(
                        fontSize: 14,
                        color: Color(0xFF6B3A1C),
                        fontWeight: FontWeight.w600,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),

              _buildSectionCard(
                sectionNumber: '5',
                title: 'Payment & Refunds',
                child: const Text(
                  'Program fees are as displayed at the time of enrollment. Refund policies are governed by our Cancellation and Refund Policy. GST and applicable taxes are charged as per Indian tax regulations.',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF444444),
                    height: 1.45,
                  ),
                ),
              ),

              _buildSectionCard(
                sectionNumber: '6',
                title: 'Intellectual Property',
                child: const Text(
                  'All content, including masterclasses, modules, and materials, is the intellectual property of Earthed Soul Private Limited (The Health Tribe). Unauthorized reproduction is prohibited.',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF444444),
                    height: 1.45,
                  ),
                ),
              ),

              _buildSectionCard(
                sectionNumber: '7',
                title: 'Limitation of Liability',
                child: const Text(
                  'The Health Tribe shall not be liable for any indirect, incidental, or consequential damages arising from the use of our services.',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF444444),
                    height: 1.45,
                  ),
                ),
              ),

              _buildSectionCard(
                sectionNumber: '8',
                title: 'Governing Law',
                child: const Text(
                  'These terms are governed by the laws of India. Any disputes shall be subject to the jurisdiction of courts in Bhubaneswar, Odisha.',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xFF444444),
                    height: 1.45,
                  ),
                ),
              ),

              // Contact support block
              Container(
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '9. Contact Support',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF242424),
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'For questions about these terms, contact us at:',
                      style: TextStyle(
                        fontSize: 14,
                        color: Color(0xFF6C757D),
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: _launchEmail,
                      borderRadius: BorderRadius.circular(12),
                      child: Ink(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: primaryColor.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.mail_outline_rounded,
                              color: primaryColor,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            const Expanded(
                              child: Text(
                                'support@healthtribe.co.in',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF2D6A4F),
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.copy_all_rounded,
                                size: 18,
                                color: Color(0xFF8F8F8F),
                              ),
                              onPressed: _copyEmail,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: 'Copy email',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionCard({
    required String sectionNumber,
    required String title,
    required Widget child,
  }) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$sectionNumber. $title',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Color(0xFF242424),
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _buildServiceBullet({
    required String title,
    required String description,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.spa_outlined, color: Color(0xFF2D6A4F), size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: RichText(
              text: TextSpan(
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Color(0xFF444444),
                  height: 1.4,
                ),
                children: [
                  TextSpan(
                    text: '$title: ',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  TextSpan(text: description),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextBullet(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.circle, color: Color(0xFF2D6A4F), size: 6),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13.5,
                color: Color(0xFF444444),
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
