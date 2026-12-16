import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/features/account_lifecycle/services/account_lifecycle_service.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';

class DeleteAccountPage extends ConsumerStatefulWidget {
  const DeleteAccountPage({super.key});

  @override
  ConsumerState<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends ConsumerState<DeleteAccountPage> {
  int _currentStep = 1; // 1: Warning, 2: OTP verification
  final TextEditingController _otpController = TextEditingController();
  bool _loading = false;
  String? _maskedMobile;
  String? _selectedReason = 'Taking a break from fitness';

  final List<String> _reasons = [
    'Taking a break from fitness',
    'Created a duplicate account',
    'Privacy concerns',
    'Switching to another app',
    'Other reason',
  ];

  @override
  void dispose() {
    _otpController.dispose();
    super.dispose();
  }

  Future<void> _requestDeleteOtp() async {
    setState(() => _loading = true);

    try {
      final lifecycle = AccountLifecycleService(ref.read(apiClientProvider));

      // Re-check server lifecycle state before sending another deletion OTP.
      final status = await lifecycle.getStatus();

      if (status.isDeletionPending) {
        if (!mounted) return;

        setState(() => _loading = false);

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Your account is already scheduled for deletion.'),
          ),
        );

        Navigator.of(context).pop();
        return;
      }

      if (status.isDeletionProcessing || status.isTerminal) {
        if (!mounted) return;

        setState(() => _loading = false);

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Your account deletion is already being processed.'),
          ),
        );

        Navigator.of(context).pop();
        return;
      }

      final result = await lifecycle.requestOtp(action: 'delete');

      if (mounted) {
        setState(() {
          _maskedMobile = result.maskedMobile;
          _currentStep = 2;
          _loading = false;
        });

        if (result.message != null && result.message!.isNotEmpty) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(result.message!)));
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to send verification code: $e')),
        );
      }
    }
  }

  Future<void> _confirmAccountDeletion() async {
    final otp = _otpController.text.trim();
    if (otp.isEmpty || otp.length < 4) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please enter a valid OTP')));
      return;
    }

    setState(() => _loading = true);
    try {
      final lifecycle = AccountLifecycleService(ref.read(apiClientProvider));
      await lifecycle.requestDeletion(otp: otp, reason: _selectedReason);

      // Log out locally
      await ref.read(authProvider).logout();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Account scheduled for deletion. You have 30 days to log in if you change your mind.',
          ),
          duration: Duration(seconds: 4),
          backgroundColor: Color(0xFFD32F2F),
        ),
      );

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const PhoneLoginPage()),
        (_) => false,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to delete account: $e')));
      }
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
          'Delete Account',
          style: TextStyle(
            color: Color(0xFFD32F2F),
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              physics: const BouncingScrollPhysics(),
              child: _currentStep == 1
                  ? _buildStep1Warning()
                  : _buildStep2Otp(),
            ),
    );
  }

  Widget _buildStep1Warning() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: const Color(0xFFFFEBEE),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.warning_rounded,
              color: Color(0xFFD32F2F),
              size: 38,
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Center(
          child: Text(
            'We are sorry to see you go',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: Color(0xFF242424),
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Center(
          child: Text(
            'Before proceeding, please review what will happen to your account and data:',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: Color(0xFF757575),
              height: 1.4,
            ),
          ),
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFEAEAEA)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildBulletPoint(
                'Personal Health History',
                'Your vitals, weight logs, workout sessions, and habit streaks will be deleted permanently.',
              ),
              const SizedBox(height: 14),
              _buildBulletPoint(
                'Community & Tribes',
                'You will be removed from all Tribes, leaderboards, and buddy challenges.',
              ),
              const SizedBox(height: 14),
              _buildBulletPoint(
                '30-Day Grace Period',
                'Your deletion request enters a 30-day grace period. You can sign back in during that grace period and cancel the request before destructive erasure begins.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        const Text(
          'Please let us know why you are leaving (Optional):',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: Color(0xFF242424),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFEAEAEA)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              isExpanded: true,
              value: _selectedReason,
              items: _reasons.map((r) {
                return DropdownMenuItem(value: r, child: Text(r));
              }).toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedReason = val);
              },
            ),
          ),
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: _requestDeleteOtp,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD32F2F),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: const Text(
              'Continue to Verification',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStep2Otp() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Verify it is really you',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Color(0xFF242424),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _maskedMobile != null && _maskedMobile!.isNotEmpty
              ? 'For your security, enter the OTP sent to your registered number $_maskedMobile:'
              : 'For your security, enter the OTP sent to your registered mobile number:',
          style: const TextStyle(
            fontSize: 14,
            color: Color(0xFF757575),
            height: 1.4,
          ),
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _otpController,
          keyboardType: TextInputType.number,
          maxLength: 6,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: 8,
          ),
          decoration: InputDecoration(
            counterText: '',
            hintText: '••••••',
            hintStyle: TextStyle(letterSpacing: 8, color: Colors.grey.shade400),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0xFFEAEAEA)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(
                color: Color(0xFFD32F2F),
                width: 1.5,
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: _confirmAccountDeletion,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD32F2F),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: const Text(
              'Request Account Deletion',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton(
            onPressed: () => setState(() => _currentStep = 1),
            child: const Text(
              'Back',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Color(0xFF757575),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBulletPoint(String title, String desc) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Icon(Icons.circle, size: 8, color: Color(0xFFD32F2F)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: Color(0xFF242424),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                desc,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF757575),
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
