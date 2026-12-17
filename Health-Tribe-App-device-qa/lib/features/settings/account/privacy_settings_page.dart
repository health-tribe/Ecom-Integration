import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/core/constants/api_endpoints.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/core/services/api_service.dart';

class PrivacySettingsPage extends ConsumerStatefulWidget {
  final bool initialPrivate;
  final bool initialHidden;

  const PrivacySettingsPage({
    super.key,
    required this.initialPrivate,
    required this.initialHidden,
  });

  @override
  ConsumerState<PrivacySettingsPage> createState() => _PrivacySettingsPageState();
}

class _PrivacySettingsPageState extends ConsumerState<PrivacySettingsPage> {
  late bool _isPrivate;
  late bool _isHiddenFromSearch;
  bool _saving = false;
  bool _hasChanged = false;

  @override
  void initState() {
    super.initState();
    _isPrivate = widget.initialPrivate;
    _isHiddenFromSearch = widget.initialHidden;
    _loadLocalSettings();
  }

  Future<void> _loadLocalSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final p = prefs.getBool('user_profile_is_private');
      final h = prefs.getBool('user_profile_is_hidden_from_search');
      if (mounted) {
        setState(() {
          if (p != null) _isPrivate = p;
          if (h != null) _isHiddenFromSearch = h;
        });
      }
    } catch (_) {}
  }

  Future<void> _updateSetting({bool? isPrivate, bool? isHidden}) async {
    setState(() => _saving = true);
    try {
      final body = <String, dynamic>{};
      if (isPrivate != null) body['is_private'] = isPrivate;
      if (isHidden != null) body['is_hidden_from_search'] = isHidden;

      // 1. Update backend API (server is the source of truth)
      bool serverUpdated = false;
      try {
        final api = ref.read(apiClientProvider);
        await api.patch('/v1/account/privacy', body: body);
        serverUpdated = true;
      } catch (dioErr) {
        debugPrint('[PrivacySettings] api_client error, falling back to ApiService: $dioErr');
        try {
          final res = await ApiService.authPatch(
            'api/v1/account/privacy',
            body: body,
            baseUrl: ApiConstants.tribeBaseUrl,
          );
          if (res.success) {
            serverUpdated = true;
          } else {
            final fallbackRes = await ApiService.authPut('api/users-v2/profile', body: body);
            serverUpdated = fallbackRes.success;
          }
        } catch (fallbackErr) {
          debugPrint('[PrivacySettings] All API fallbacks failed: $fallbackErr');
        }
      }

      if (!serverUpdated) {
        throw Exception('Server update failed — privacy settings were not saved.');
      }

      // 2. Persist to local cache only AFTER server confirms success
      try {
        final prefs = await SharedPreferences.getInstance();
        if (isPrivate != null) await prefs.setBool('user_profile_is_private', isPrivate);
        if (isHidden != null) await prefs.setBool('user_profile_is_hidden_from_search', isHidden);
      } catch (cacheErr) {
        debugPrint('[PrivacySettings] Local cache write error (non-fatal): $cacheErr');
      }

      // 3. Sync updated state to local authProvider profile
      try {
        ref.read(authProvider).refreshProfile();
      } catch (_) {}

      if (mounted) {
        setState(() {
          if (isPrivate != null) _isPrivate = isPrivate;
          if (isHidden != null) _isHiddenFromSearch = isHidden;
          _saving = false;
          _hasChanged = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Privacy settings updated'),
            duration: Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update privacy settings: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(_hasChanged);
      },
      child: Scaffold(

        backgroundColor: const Color(0xFFF6F5F2),
        appBar: AppBar(
          backgroundColor: const Color(0xFFF6F5F2),
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
          leading: IconButton(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: Color(0xFF252525),
              size: 22,
            ),
          ),
          title: const Text(
            'Profile Privacy',
            style: TextStyle(
              color: Color(0xFF242424),
              fontWeight: FontWeight.w700,
              fontSize: 20,
            ),
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: Color(0xFFEAEAEA)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      SwitchListTile(
                        activeColor: const Color(0xFF242424),
                        title: const Text(
                          'Private Account',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                        ),
                        subtitle: const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'When your account is private, only people you approve can see your profile, workout logs, health streaks, and Tribe memberships.',
                            style: TextStyle(fontSize: 13, color: Color(0xFF757575), height: 1.3),
                          ),
                        ),
                        value: _isPrivate,
                        onChanged: _saving ? null : (val) => _updateSetting(isPrivate: val),
                      ),
                      const Divider(height: 24, indent: 16, endIndent: 16),
                      SwitchListTile(
                        activeColor: const Color(0xFF242424),
                        title: const Text(
                          'Hide from Search & Discovery',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                        ),
                        subtitle: const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'Prevent other members from finding your profile through global search and member recommendations.',
                            style: TextStyle(fontSize: 13, color: Color(0xFF757575), height: 1.3),
                          ),
                        ),
                        value: _isHiddenFromSearch,
                        onChanged: _saving ? null : (val) => _updateSetting(isHidden: val),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFF8F8F8F)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Existing followers will not be affected when you switch to Private. Your personal health vitals and medical data are always strictly private and encrypted.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
                          height: 1.4,
                        ),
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
  }
}
