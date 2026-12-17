import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/account_lifecycle/services/account_lifecycle_service.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/customer_support/presentation/support_navigation.dart';
import 'privacy_settings_page.dart';
import 'delete_account_page.dart';
import 'blocked_accounts_page.dart';
import 'muted_accounts_page.dart';

class AccountManagementPage extends ConsumerStatefulWidget {
  const AccountManagementPage({super.key});

  @override
  ConsumerState<AccountManagementPage> createState() =>
      _AccountManagementPageState();
}

class _AccountManagementPageState extends ConsumerState<AccountManagementPage> {
  bool _loading = true;
  bool _isPrivate = false;
  bool _isHiddenFromSearch = false;
  bool _isDeletionPending = false;
  bool _isDeletionProcessing = false;
  bool _isTerminal = false;
  int? _daysUntilPurge;

  @override
  void initState() {
    super.initState();
    _fetchAccountStatus();
  }

  Future<void> _fetchAccountStatus() async {
    // 1. Load locally cached state as initial preview (keeps _loading=true)
    try {
      final prefs = await SharedPreferences.getInstance();
      final localIsPrivate = prefs.getBool('user_profile_is_private');
      final localIsHidden = prefs.getBool('user_profile_is_hidden_from_search');
      final authProfile = ref.read(authProvider).profile;

      if (mounted) {
        setState(() {
          if (localIsPrivate != null) {
            _isPrivate = localIsPrivate;
          } else if (authProfile != null &&
              authProfile.containsKey('is_private')) {
            _isPrivate = authProfile['is_private'] == true;
          }
          if (localIsHidden != null) {
            _isHiddenFromSearch = localIsHidden;
          }
          // NOTE: _loading stays true — local values are a preview, not authoritative
        });
      }
    } catch (e) {
      debugPrint('[AccountManagement] Local cache read error: $e');
    }

    // 2. Fetch remote lifecycle status (authoritative source).
    // The lifecycle parser supports both the new canonical account_status
    // contract and legacy compatibility fields while migration is completing.
    try {
      final lifecycle = AccountLifecycleService(ref.read(apiClientProvider));
      final status = await lifecycle.getStatus();

      if (mounted) {
        setState(() {
          _isPrivate = status.isPrivate;
          _isHiddenFromSearch = status.isHiddenFromSearch;
          _isDeletionPending = status.isDeletionPending;
          _isDeletionProcessing = status.isDeletionProcessing;
          _isTerminal = status.isTerminal;
          _daysUntilPurge = status.daysUntilPurge;
          _loading = false;
        });

        // Sync remote truth back to local cache.
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('user_profile_is_private', _isPrivate);
          await prefs.setBool(
            'user_profile_is_hidden_from_search',
            _isHiddenFromSearch,
          );
        } catch (cacheErr) {
          debugPrint(
            '[AccountManagement] Cache sync error (non-fatal): $cacheErr',
          );
        }
      }
    } catch (e) {
      debugPrint('[AccountManagement] Primary API error, trying fallback: $e');
      try {
        final res = await ApiService.authGet('api/users-v2/profile');
        if (res.success && res.data is Map) {
          final p = Map<String, dynamic>.from(res.data as Map);
          if (mounted && p.containsKey('is_private')) {
            final priv = p['is_private'] == true;
            setState(() {
              _isPrivate = priv;
              _loading = false;
            });
            try {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('user_profile_is_private', priv);
            } catch (_) {}
          }
        }
      } catch (fallbackErr) {
        debugPrint(
          '[AccountManagement] Fallback API also failed: $fallbackErr',
        );
      }

      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _cancelDeletion() async {
    try {
      final lifecycle = AccountLifecycleService(ref.read(apiClientProvider));
      await lifecycle.cancelDeletion();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Account deletion cancelled! Your account is active.'),
          backgroundColor: Color(0xFF2E7D32),
        ),
      );
      _fetchAccountStatus();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to cancel deletion: $e')));
    }
  }

  void _showDeactivateBottomSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Row(
              children: [
                Icon(
                  Icons.pause_circle_outline_rounded,
                  size: 28,
                  color: Color(0xFFE65100),
                ),
                SizedBox(width: 12),
                Text(
                  'Deactivate Account?',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF242424),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Taking a break? Deactivating your account is temporary:\n\n'
              '• Your profile, health logs, and streak will be hidden from other members.\n'
              '• Your data is completely safe and preserved.\n'
              '• Simply log in with your phone number anytime to reactivate.',
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: Color(0xFF555555),
              ),
            ),
            const SizedBox(height: 28),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(color: Color(0xFFCCCCCC)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF555555),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await _executeDeactivation();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE65100),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      'Deactivate',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _executeDeactivation() async {
    try {
      final lifecycle = AccountLifecycleService(ref.read(apiClientProvider));
      await lifecycle.deactivate();

      // Log out locally
      await ref.read(authProvider).logout();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Account deactivated. Log in anytime to reactivate.'),
          duration: Duration(seconds: 3),
        ),
      );

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const PhoneLoginPage()),
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to deactivate: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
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
          'Account Management',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Account support',
            onPressed: () {
              final auth = ref.read(authProvider);
              final accountId =
                  auth.user?['id']?.toString() ??
                  auth.profile?['id']?.toString() ??
                  '';
              CustomerSupportNavigator.openFromProfile(
                context,
                ref,
                accountId: accountId,
              );
            },
            icon: const Icon(
              Icons.help_outline_rounded,
              color: Color(0xFF242424),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Deletion Pending Warning Banner if active
                  if (_isDeletionPending) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3CD),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFFFEEBA)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                color: Color(0xFF856404),
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Account Scheduled for Deletion',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF856404),
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Your account is scheduled for deletion ${_daysUntilPurge != null ? "in $_daysUntilPurge days" : "after the grace period"}. You can cancel the request while the 30-day grace period is still active.',
                            style: const TextStyle(
                              color: Color(0xFF856404),
                              fontSize: 13,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: _cancelDeletion,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2E7D32),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: const Text(
                                'Keep My Account',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Privacy & Visibility Section
                  const Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 8),
                    child: Text(
                      'PRIVACY & VISIBILITY',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF8F8F8F),
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: const BorderSide(color: Color(0xFFEAEAEA)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 6,
                      ),
                      leading: const Icon(
                        Icons.lock_outline_rounded,
                        color: Color(0xFF242424),
                      ),
                      title: const Text(
                        'Profile Privacy',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      subtitle: Text(
                        _isPrivate
                            ? 'Private (Followers only)'
                            : 'Public (Everyone)',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF8F8F8F),
                        ),
                      ),
                      trailing: const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 16,
                        color: Color(0xFFCCCCCC),
                      ),
                      onTap: () async {
                        final updated = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => PrivacySettingsPage(
                              initialPrivate: _isPrivate,
                              initialHidden: _isHiddenFromSearch,
                            ),
                          ),
                        );
                        if (updated == true) {
                          _fetchAccountStatus();
                        }
                      },
                    ),
                  ),

                  if (!_isDeletionPending &&
                      !_isDeletionProcessing &&
                      !_isTerminal) ...[
                    const SizedBox(height: 12),
                    Material(
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        key: const Key('account_blocked_accounts'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 6,
                        ),
                        leading: const Icon(
                          Icons.person_off_outlined,
                          color: Color(0xFF242424),
                        ),
                        title: const Text(
                          'Blocked Accounts',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                        ),
                        subtitle: const Text(
                          'Manage accounts you have blocked',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF8F8F8F),
                          ),
                        ),
                        trailing: const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 16,
                          color: Color(0xFFCCCCCC),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const BlockedAccountsPage(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    Material(
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: const BorderSide(color: Color(0xFFEAEAEA)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        key: const Key('account_muted_accounts'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 6,
                        ),
                        leading: const Icon(
                          Icons.volume_off_outlined,
                          color: Color(0xFF242424),
                        ),
                        title: const Text(
                          'Muted Accounts',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                          ),
                        ),
                        subtitle: const Text(
                          'Manage accounts you have muted',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF8F8F8F),
                          ),
                        ),
                        trailing: const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 16,
                          color: Color(0xFFCCCCCC),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const MutedAccountsPage(),
                            ),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),

                  // Account Control Section
                  const Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 8),
                    child: Text(
                      'ACCOUNT CONTROLS',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF8F8F8F),
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: const BorderSide(color: Color(0xFFEAEAEA)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 6,
                      ),
                      leading: const Icon(
                        Icons.pause_circle_outline_rounded,
                        color: Color(0xFFE65100),
                      ),
                      title: const Text(
                        'Deactivate Account',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                        ),
                      ),
                      subtitle: const Text(
                        'Temporarily hide your profile and activity',
                        style: TextStyle(
                          fontSize: 13,
                          color: Color(0xFF8F8F8F),
                        ),
                      ),
                      trailing: const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 16,
                        color: Color(0xFFCCCCCC),
                      ),
                      onTap: _showDeactivateBottomSheet,
                    ),
                  ),

                  const SizedBox(height: 24),

                  if (!_isDeletionPending &&
                      !_isDeletionProcessing &&
                      !_isTerminal) ...[
                    // Danger Zone Section (Delete Account)
                    const Padding(
                      padding: EdgeInsets.only(left: 8, bottom: 8),
                      child: Text(
                        'DANGER ZONE',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFD32F2F),
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    Material(
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                        side: const BorderSide(color: Color(0xFFFFCDD2)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 6,
                        ),
                        leading: const Icon(
                          Icons.delete_forever_rounded,
                          color: Color(0xFFD32F2F),
                        ),
                        title: const Text(
                          'Delete Account',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                            color: Color(0xFFD32F2F),
                          ),
                        ),
                        subtitle: const Text(
                          'Permanently erase your account and health data',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF8F8F8F),
                          ),
                        ),
                        trailing: const Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 16,
                          color: Color(0xFFCCCCCC),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const DeleteAccountPage(),
                            ),
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 32),
                ],
              ),
            ),
    );
  }
}
