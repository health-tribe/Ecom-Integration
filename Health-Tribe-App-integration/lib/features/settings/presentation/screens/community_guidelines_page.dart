import 'package:flutter/material.dart';

class CommunityGuidelinesPage extends StatelessWidget {
  const CommunityGuidelinesPage({super.key});

  @override
  Widget build(BuildContext context) {
    const primaryGreen = Color(0xFF1E7A4B);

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
            color: Color(0xFF242424),
            size: 20,
          ),
        ),
        title: const Text(
          'Community Guidelines',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1E7A4B), Color(0xFF2D6A4F)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Row(
                          children: [
                            Icon(
                              Icons.verified_user_rounded,
                              color: Colors.white,
                              size: 28,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Zero-Tolerance Policy',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Health Tribe is dedicated to providing a safe, uplifting, and supportive wellness community. '
                          'We enforce a strict zero-tolerance policy against objectionable content, harassment, hate speech, and abusive behavior.',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  _buildGuidelineCard(
                    icon: Icons.shield_outlined,
                    iconColor: Colors.blueAccent,
                    title: '1. Respect and Civility',
                    description:
                        'Treat every tribe member with dignity. Bullying, harassment, personal attacks, discrimination, hate speech, or derogatory remarks regarding health, body type, race, gender, or religion are strictly forbidden.',
                  ),
                  const SizedBox(height: 16),
                  _buildGuidelineCard(
                    icon: Icons.block_rounded,
                    iconColor: Colors.redAccent,
                    title: '2. Objectionable Content Prohibited',
                    description:
                        'Do not share content that is sexually explicit, violent, abusive, fraudulent, or promotes self-harm or disordered eating. Any post or comment violating these standards will be removed immediately.',
                  ),
                  const SizedBox(height: 16),
                  _buildGuidelineCard(
                    icon: Icons.flag_outlined,
                    iconColor: Colors.orange,
                    title: '3. Immediate Reporting & Moderation',
                    description:
                        'If you encounter content or conduct that violates these rules, use the in-app "Report" button on the post, comment, or user profile. Our moderation team reviews all reports within 24 hours and takes decisive corrective action.',
                  ),
                  const SizedBox(height: 16),
                  _buildGuidelineCard(
                    icon: Icons.person_off_outlined,
                    iconColor: Colors.purple,
                    title: '4. User Blocking',
                    description:
                        'You can block any user at any time using the "Block User" option. Blocking instantly conceals their posts, comments, and profile from your experience and removes your content from their visibility.',
                  ),
                  const SizedBox(height: 16),
                  _buildGuidelineCard(
                    icon: Icons.gavel_rounded,
                    iconColor: Colors.teal,
                    title: '5. Enforcement & Account Termination',
                    description:
                        'Violating these community guidelines may result in content deletion, temporary suspension, or permanent termination of your Health Tribe account without warning.',
                  ),
                  const SizedBox(height: 32),
                  Center(
                    child: Text(
                      'Questions or urgent moderation reports: support@healthtribe.co.in',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGuidelineCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String description,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE8E8E8)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: iconColor.withOpacity(0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF222222),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: Color(0xFF555555),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
