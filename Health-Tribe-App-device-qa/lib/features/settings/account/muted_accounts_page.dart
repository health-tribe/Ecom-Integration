import 'package:health_tribe_app/core/services/compliance/muted_users_provider.dart';
import 'package:health_tribe_app/core/providers/moderation_refresh_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/moderation/api_user_mute_service.dart';

/// Manage viewer-only mutes. Unmuting never follows/unfollows or unblocks.
class MutedAccountsPage extends ConsumerWidget {
  const MutedAccountsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(moderationAccountProvider);
    if (account == null)
      return const Scaffold(
        body: Center(child: Text('Sign in to manage accounts.')),
      );
    return _MutedAccountsContent(key: ValueKey(account));
  }
}

class _MutedAccountsContent extends ConsumerStatefulWidget {
  const _MutedAccountsContent({super.key});

  @override
  ConsumerState<_MutedAccountsContent> createState() =>
      _MutedAccountsPageState();
}

class _MutedAccountsPageState extends ConsumerState<_MutedAccountsContent> {
  final Set<String> _busy = <String>{};

  @override
  void initState() {
    super.initState();
    Future.microtask(_reload);
  }

  Future<void> _reload() async {
    if (!mounted) return;
    try {
      await ref.read(mutedUsersNotifierProvider.notifier).load();
    } catch (_) {
      /* Shared state exposes a retryable error. */
    }
  }

  Future<void> _unmute(MutedUser user) async {
    if (_busy.contains(user.userId)) return;
    setState(() => _busy.add(user.userId));
    final mutes = ref.read(mutedUsersNotifierProvider.notifier);
    final refresh = ref.read(moderationFeedRefreshProvider);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Unmute account?'),
          content: Text(
            'Show posts from ${user.displayName} in your feeds again?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Unmute'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      try {
        await mutes.setMuted(user.userId, false);
        await refresh();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Account unmuted')));
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to unmute. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(user.userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(mutedUsersNotifierProvider);
    final users = data.users;
    final loading = data.loading || (!data.loaded && data.error == null);
    final error = data.error;
    return Scaffold(
      appBar: AppBar(title: const Text('Muted Accounts')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error),
                  TextButton(onPressed: _reload, child: const Text('Retry')),
                ],
              ),
            )
          : users.isEmpty
          ? const Center(child: Text('No muted accounts'))
          : RefreshIndicator(
              onRefresh: _reload,
              child: ListView.separated(
                itemCount: users.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, index) {
                  final user = users[index];
                  return ListTile(
                    key: Key('muted_user_${user.userId}'),
                    leading: CircleAvatar(
                      child: Text(
                        user.displayName.isNotEmpty
                            ? user.displayName[0].toUpperCase()
                            : 'U',
                      ),
                    ),
                    title: Text(user.displayName),
                    subtitle: const Text('Posts hidden from your feed'),
                    trailing: OutlinedButton(
                      key: Key('unmute_button_${user.userId}'),
                      onPressed:
                          (_busy.contains(user.userId) ||
                              data.busy.contains(user.userId))
                          ? null
                          : () => _unmute(user),
                      child: const Text('Unmute'),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
