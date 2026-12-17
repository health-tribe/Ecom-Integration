import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/auth/presentation/biometric_service.dart';
import 'package:health_tribe_app/core/storage/token_vault.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_management_page.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/editprofilepage.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/contact_support_page.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/terms_conditions_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/privacy_policy_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/language_page.dart';
import 'package:health_tribe_app/features/settings/account/account_management_page.dart';
import 'package:health_tribe_app/features/settings/account/blocked_accounts_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/community_guidelines_page.dart';
import 'package:health_tribe_app/features/settings/presentation/screens/issue_reporting_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/nutrition/presentation/screens/meal_reminder_settings_page.dart';
import 'package:health_tribe_app/features/profile/domain/membership_state.dart';
import 'package:health_tribe_app/features/profile/presentation/screens/health_tribe_club_perks_page.dart';
import 'package:health_tribe_app/features/profile/presentation/widgets/silver_activation_sheet.dart';
import 'package:health_tribe_app/features/profile/providers/membership_provider.dart';
import 'package:health_tribe_app/features/commerce/presentation/commerce_routes.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  static const bool _showTierTesting = false;
  static const bool _showHealthTribeClub = false;

  bool _loggingOut = false;
  bool _biometricEnabled = false;
  String _selectedLanguageName = 'English (US)';

  @override
  void initState() {
    super.initState();
    _loadBiometricState();
    _loadSelectedLanguage();
  }

  Future<void> _loadSelectedLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString('selected_language_code') ?? 'en';
    const languages = {
      'en': 'English (US)',
      'en_GB': 'English (UK)',
      'es': 'Español',
      'fr': 'Français',
      'de': 'Deutsch',
      'hi': 'हिन्दी',
      'ar': 'العربية',
      'zh': '中文',
      'ja': '日本語',
    };
    if (mounted) {
      setState(() {
        _selectedLanguageName = languages[code] ?? 'English (US)';
      });
    }
  }

  Future<void> _loadBiometricState() async {
    final secureStore = ref.read(tokenVaultProvider);
    final enabled = await secureStore.biometricEnabled;
    if (mounted) {
      setState(() => _biometricEnabled = enabled);
    }
  }

  Future<void> _toggleBiometric(bool value) async {
    if (value) {
      final bioService = ref.read(biometricServiceProvider);
      final kind = await bioService.availableKind();
      if (kind == BiometricKind.none) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Face ID / Touch ID is not available or not enrolled on this device.',
            ),
          ),
        );
        return;
      }
      final result = await bioService.authenticate(
        reason: 'Confirm Face ID / Touch ID to enable biometric lock',
      );
      if (result != BiometricResult.success) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Biometric authentication failed or cancelled.'),
          ),
        );
        return;
      }
    }

    final secureStore = ref.read(tokenVaultProvider);
    await secureStore.setBiometricEnabled(value);
    if (mounted) {
      setState(() => _biometricEnabled = value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'Face ID / Touch ID enabled.'
                : 'Face ID / Touch ID disabled.',
          ),
        ),
      );
    }
  }

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      await ref.read(authProvider).logout();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const PhoneLoginPage()),
        (_) => false,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _loggingOut = false);
      }
      rethrow;
    }
  }

  void _showComingSoon(String option) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$option settings will be available soon.'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openEditProfile() async {
    final auth = ref.read(authProvider);
    final profile = auth.profile ?? const <String, dynamic>{};

    final bio =
        profile['bio']?.toString() ?? profile['caption']?.toString() ?? '';

    final updated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EditProfilePage(
          initialEmail: auth.email,
          initialPhone: auth.phoneNumber,
          initialName:
              profile['full_name']?.toString() ??
              profile['name']?.toString() ??
              auth.displayName,
          initialAvatarUrl: profile['avatar_url']?.toString() ?? '',
          initialBio: bio,
        ),
      ),
    );

    if (updated == true) {
      ref.read(authProvider).refreshProfile(notify: true);
    }
  }

  void _openAccountManagement() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AccountManagementPage()));
  }

  Future<void> _openGoalsOnboarding() async {
    final updated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const GoalsManagementPage()),
    );
    if (updated == true && mounted) {
      ref.read(authProvider).refreshProfile(notify: true);
    }
  }

  void _openMealReminders() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const MealReminderSettingsPage()));
  }

  void _openContactSupport() {
    CustomerSupportNavigator.openFromSettings(context, ref);
  }

  // Preserved static reference helper if explicitly requested in isolated tests.
  // ignore: unused_element
  void _openStaticContactInfo() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ContactSupportPage()));
  }

  void _openTermsConditions() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const TermsConditionsPage()));
  }

  void _openPrivacyPolicy() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const PrivacyPolicyPage()));
  }

  void _openBlockedAccounts() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const BlockedAccountsPage()));
  }

  void _openCommunityGuidelines() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const CommunityGuidelinesPage()));
  }

  void _openReportBug() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const IssueReportingPage()));
  }

  Future<void> _openLanguage() async {
    final updated = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LanguagePage()));
    if (updated == true) {
      _loadSelectedLanguage();
    }
  }

  Future<void> _switchTierForTesting(ProfileMembershipTier tier) async {
    await ref.read(profileMembershipProvider.notifier).setTierForTesting(tier);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openSilverActivationPopup() async {
    await showSilverActivationSuccess(context);
  }

  void _openHealthTribeClub() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const HealthTribeClubPerksPage()),
    );
  }

  void _openOrders() {
    openCommerceOrders(context, ref);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: _loggingOut ? null : () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF242424),
            size: 20,
          ),
        ),
        title: const Text(
          'Settings',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    children: [
                      if (_showTierTesting && kDebugMode) ...[
                        _buildSectionHeader('Tier Testing'),
                        _buildSettingsTile(
                          'Default Profile',
                          subtitle: 'Switch live profile to Default',
                          onTap: () => _switchTierForTesting(
                            ProfileMembershipTier.standard,
                          ),
                        ),
                        _buildDivider(),
                        _buildSettingsTile(
                          'Silver Tier (Basic Membership)',
                          subtitle: 'Switch live profile to Silver',
                          onTap: () => _switchTierForTesting(
                            ProfileMembershipTier.silver,
                          ),
                        ),
                        _buildDivider(),
                        _buildSettingsTile(
                          'Gold Tier (Earned)',
                          subtitle: 'Switch live profile to Gold',
                          onTap: () =>
                              _switchTierForTesting(ProfileMembershipTier.gold),
                        ),
                        _buildDivider(),
                        _buildSettingsTile(
                          'Silver Activation Popup',
                          subtitle: 'Preview the gift celebration sheet',
                          onTap: _openSilverActivationPopup,
                        ),
                        _buildDivider(),
                      ],
                      const SizedBox(height: 8),
                      _buildSettingsTile('Profile', onTap: _openEditProfile),
                      _buildDivider(),
                      if (_showHealthTribeClub) ...[
                        _buildSettingsTile(
                          'Health Tribe Club',
                          subtitle: 'Club tiers & 2x perks',
                          onTap: _openHealthTribeClub,
                        ),
                        _buildDivider(),
                      ],
                      _buildSettingsTile(
                        'Orders',
                        subtitle: 'Order history & tracking',
                        onTap: _openOrders,
                      ),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Account & Privacy',
                        onTap: _openAccountManagement,
                      ),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Blocked Accounts',
                        onTap: _openBlockedAccounts,
                      ),
                      _buildDivider(),
                      _buildSettingsTile('Goals', onTap: _openGoalsOnboarding),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Meal Reminders',
                        onTap: _openMealReminders,
                      ),
                      _buildDivider(),
                      _buildBiometricSwitchTile(),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Language',
                        subtitle: _selectedLanguageName,
                        onTap: _openLanguage,
                      ),
                      _buildDivider(),
                      _buildSettingsTile('Support', onTap: _openContactSupport),
                      _buildDivider(),
                      _buildSettingsTile('Report a Bug', onTap: _openReportBug),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Community Guidelines',
                        onTap: _openCommunityGuidelines,
                      ),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Terms & Conditions',
                        onTap: _openTermsConditions,
                      ),
                      _buildDivider(),
                      _buildSettingsTile(
                        'Privacy Policy',
                        onTap: _openPrivacyPolicy,
                      ),
                      _buildDivider(),
                      const Spacer(),
                      // Bottom Section: Log out, Version
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: double.infinity,
                              height: 52,
                              child: ElevatedButton(
                                onPressed: _loggingOut ? null : _logout,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFD60C18),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shadowColor: Colors.transparent,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(26),
                                  ),
                                ),
                                child: _loggingOut
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Text(
                                        'Log out',
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Version 1.0.14',
                              style: TextStyle(
                                fontSize: 13,
                                color: Color(0xFF8F8F8F),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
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
    );
  }

  Widget _buildSettingsTile(
    String title, {
    String? subtitle,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: _loggingOut ? null : onTap ?? () => _showComingSoon(title),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF242424),
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF8F8F8F),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Color(0xFF5B5B5B),
              size: 24,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBiometricSwitchTile() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Row(
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Face ID / Touch ID Lock',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF242424),
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Require biometrics to open Health Tribe',
                  style: TextStyle(fontSize: 12, color: Color(0xFF757575)),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: _biometricEnabled,
            onChanged: _loggingOut ? null : _toggleBiometric,
          ),
        ],
      ),
    );
  }

  Widget _buildDivider() {
    return const Divider(
      height: 1,
      thickness: 0.5,
      indent: 24,
      endIndent: 24,
      color: Color(0xFFEFEFEF),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 4),
        child: Text(
          title.toUpperCase(),
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
            color: Color(0xFF8F8F8F),
          ),
        ),
      ),
    );
  }
}
