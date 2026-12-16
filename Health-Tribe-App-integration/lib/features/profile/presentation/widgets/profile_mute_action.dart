import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/moderation_refresh_provider.dart';
import 'package:health_tribe_app/core/services/compliance/compliance_providers.dart';
import 'package:health_tribe_app/core/services/compliance/muted_users_provider.dart';

/// Shared profile-menu action; account changes dispose the old action state.
class ProfileMuteAction extends ConsumerWidget {
  const ProfileMuteAction({
    super.key,
    required this.userId,
    required this.userName,
    this.avatarUrl,
  });
  final String userId;
  final String userName;
  final String? avatarUrl;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(moderationAccountProvider);
    if (account == null ||
        canonicalModerationId(userId) == null ||
        account == canonicalModerationId(userId)) {
      return const SizedBox.shrink();
    }
    return _MuteAction(
      key: ValueKey(account),
      userId: userId,
      userName: userName,
      avatarUrl: avatarUrl,
    );
  }
}

class _MuteAction extends ConsumerStatefulWidget {
  const _MuteAction({
    super.key,
    required this.userId,
    required this.userName,
    this.avatarUrl,
  });
  final String userId;
  final String userName;
  final String? avatarUrl;
  @override
  ConsumerState<_MuteAction> createState() => _MuteActionState();
}

class _MuteActionState extends ConsumerState<_MuteAction> {
  String? _error;
  @override
  void initState() {
    super.initState();
    scheduleMicrotask(_load);
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _error = null);
    try {
      await ref.read(mutedUsersNotifierProvider.notifier).load();
    } catch (_) {
      /* Provider exposes the retry state. */
    }
  }

  Future<void> _toggle() async {
    final data = ref.read(mutedUsersNotifierProvider);
    if (data.busy.contains(widget.userId) || data.loading || !data.loaded)
      return;
    final refresh = ref.read(moderationFeedRefreshProvider);
    final notifier = ref.read(mutedUsersNotifierProvider.notifier);
    setState(() => _error = null);
    try {
      await notifier.setMuted(
        widget.userId,
        !data.contains(widget.userId),
        displayName: widget.userName,
        avatarUrl: widget.avatarUrl,
      );
      await refresh();
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Unable to change mute. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(mutedUsersNotifierProvider);
    final busy = data.busy.contains(canonicalModerationId(widget.userId));
    final unavailable = !data.loaded || data.error != null;
    return ListTile(
      key: const Key('profile_mute_action'),
      leading: data.loading || busy
          ? const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              data.contains(widget.userId)
                  ? Icons.volume_up_outlined
                  : Icons.volume_off_outlined,
            ),
      title: Text(
        data.loading
            ? 'Loading mute status…'
            : unavailable
            ? 'Retry mute status'
            : data.contains(widget.userId)
            ? 'Unmute User'
            : 'Mute User',
      ),
      subtitle: (_error ?? data.error) == null
          ? null
          : Text(_error ?? data.error!),
      enabled: !data.loading && !busy,
      onTap: unavailable ? _load : _toggle,
    );
  }
}
