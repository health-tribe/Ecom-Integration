import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/network/api_client.dart';
import 'package:health_tribe_app/core/network/account_deletion_signal.dart';
import 'package:health_tribe_app/core/network/dio_client.dart';
import 'package:health_tribe_app/core/services/engagement/engagement_coordinator.dart';
import '../domain/auth_controller.dart';

/// Fail closed: no app content until the backend confirms an active account.
final accountLifecycleRefreshProvider = StateProvider<int>((ref) => 0);

class AccountLifecycleGate extends ConsumerStatefulWidget {
  const AccountLifecycleGate({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<AccountLifecycleGate> createState() =>
      _AccountLifecycleGateState();
}

class _AccountLifecycleGateState extends ConsumerState<AccountLifecycleGate>
    with WidgetsBindingObserver {
  late Future<Map<String, dynamic>> _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  void _reload() {
    _status = ref
        .read(apiClientProvider)
        .get<Map<String, dynamic>>('/api/v1/account/status');
  }

  void _retry() => setState(_reload);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _retry();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _cancelDeletion() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore your account?'),
        content: const Text(
          'This will cancel your pending account deletion request.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep deletion'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel deletion'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      await ref
          .read(apiClientProvider)
          .post<Map<String, dynamic>>('/api/v1/account/cancel-delete');
      if (!mounted) return;
      _retry(); // Server status must independently confirm active before access.
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cancellation could not be confirmed. Please retry.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(accountLifecycleRefreshProvider, (previous, next) {
      if (mounted) _retry();
    });
    // Revalidate immediately when any protected API returns deletion pending.
    ref.listen<int>(accountDeletionSignalProvider, (previous, next) {
      if (mounted) _retry();
    });
    return FutureBuilder<Map<String, dynamic>>(
      future: _status,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final data = snapshot.data;
        final status = data?['status']?.toString();
        if (status != null) {
          unawaited(
            EngagementCoordinator.instance.onAccountLifecycleStatus(
              accountId: DioClient.instance.activeAccountId,
              status: status,
            ),
          );
        }
        if (snapshot.hasError || status == null) {
          return _restriction(
            'Account status unavailable',
            'We could not verify your account status.',
            retry: true,
          );
        }
        if (status == 'active') return widget.child;
        if (status == 'deletion_pending') {
          final deadline = data?['deletion_scheduled_at']?.toString();
          return _restriction(
            'Claim Your Account',
            'Your account is restricted while deletion is scheduled.'
                '\n${deadline == null ? '' : 'Scheduled deletion: $deadline'}',
            allowCancel: true,
          );
        }
        return _restriction(
          'Account unavailable',
          'Your account is currently $status.',
          retry: true,
        );
      },
    );
  }

  Widget _restriction(
    String title,
    String message, {
    bool allowCancel = false,
    bool retry = false,
  }) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 48),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: const Color(0xFF242424),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                if (allowCancel)
                  const Text(
                    'Account deletion pending',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (allowCancel)
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF2E7D32),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(240, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _cancelDeletion,
                    child: const Text('Cancel account deletion'),
                  ),
                if (retry)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF2E7D32),
                    ),
                    onPressed: _retry,
                    child: const Text('Retry'),
                  ),
                TextButton(
                  onPressed: () =>
                      ref.read(authControllerProvider.notifier).logout(),
                  child: const Text('Log out'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
